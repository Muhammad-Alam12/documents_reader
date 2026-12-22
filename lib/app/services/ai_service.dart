import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../core/config/env.dart';
import 'storage_service.dart';

class AiException implements Exception {
  final String message;
  final bool retryable;
  final bool quota;
  AiException(this.message, {this.retryable = true, this.quota = false});
  @override
  String toString() => message;
}

/// One turn of a conversation. [role] is 'user' or 'model'.
class AiTurn {
  final String role;
  final String text;
  AiTurn(this.role, this.text);
  Map<String, dynamic> toJson() => {
    'role': role == 'model' ? 'assistant' : 'user',
    'content': text,
  };
}

/// Client for Groq's OpenAI-compatible chat completions API.
/// - Every request streams (server-sent events), so screens show text as it
///   arrives and a slow model is detected by the time to its first chunk.
/// - Reasoning is kept to the minimum each model allows, and reasoning text
///   is never shown.
/// - Groq's free tier limits tokens per minute *per model*. A rate-limited,
///   retired or overloaded model hands the request to the next model in the
///   chain; when every model is limited, the request waits for the reset
///   Groq reports (up to a minute) and tries once more.
/// - Key comes from the build config (--dart-define-from-file), never from
///   source. Request and response text is never logged.
class AiService extends GetxService {
  AiService({http.Client? client}) : _client = client ?? http.Client();
  final _s = Get.find<StorageService>();
  final http.Client _client;

  /// Bumped whenever the key or model changes so screens that show the
  /// "not configured" state can react.
  final configVersion = 0.obs;
  void configChanged() => configVersion.value++;

  /// Waits between retries. Tests may shorten it.
  Future<void> Function(Duration) sleep = Future.delayed;

  Duration firstChunkTimeout = const Duration(seconds: 25);
  Duration idleTimeout = const Duration(seconds: 30);

  /// Models that answered 400 to a reasoning setting (this session).
  final _noReasoningConfig = <String>{};

  @override
  void onClose() {
    _client.close();
    super.onClose();
  }

  /// Build-time key wins; otherwise the key saved in Settings.
  String get apiKey => Env.aiApiKey.isNotEmpty ? Env.aiApiKey : _s.userApiKey;
  bool get isConfigured => apiKey.isNotEmpty;
  String get model =>
      _s.modelOverride.isNotEmpty ? _s.modelOverride : Env.aiModel;

  /// Tried in order after the chosen model. Each has its own rate limit.
  static const fallbackModels = [
    'openai/gpt-oss-120b',
    'qwen/qwen3.8-27b',
    'openai/gpt-oss-20b',
  ];

  List<String> get modelChain => [
    model,
    ...fallbackModels.where((m) => m != model),
  ];

  /// Lowest reasoning setting per model family.
  static Map<String, dynamic> reasoningFor(String model) {
    if (model.startsWith('openai/gpt-oss')) {
      return {'reasoning_effort': 'low', 'include_reasoning': false};
    }
    if (model.startsWith('qwen/')) return {'reasoning_effort': 'none'};
    return const {};
  }

  Map<String, dynamic> _body(
    String m, {
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required bool json,
    required int maxOutputTokens,
  }) => {
    'model': m,
    'messages': messages,
    'stream': true,
    'temperature': temperature,
    'max_tokens': maxOutputTokens,
    if (json) 'response_format': {'type': 'json_object'},
    if (!_noReasoningConfig.contains(m)) ...reasoningFor(m),
  };

  List<Map<String, dynamic>> _messages(
    List<AiTurn> contents,
    String? system,
    bool json,
    Map<String, dynamic>? schema,
  ) {
    var sys = system ?? '';
    if (json) {
      sys +=
          '\n\nReply with one JSON object only, no other text.'
          '${schema != null ? ' It must match this JSON Schema:\n${jsonEncode(schema)}' : ''}';
    }
    return [
      if (sys.trim().isNotEmpty) {'role': 'system', 'content': sys.trim()},
      ...contents.map((c) => c.toJson()),
    ];
  }

  /// The whole answer as one string.
  Future<String> generate({
    required List<AiTurn> contents,
    String? system,
    double temperature = 0.2,
    bool json = false,
    Map<String, dynamic>? schema,
    int maxOutputTokens = 4096,
    int rotate = 0,
  }) =>
      stream(
        contents: contents,
        system: system,
        temperature: temperature,
        json: json,
        schema: schema,
        maxOutputTokens: maxOutputTokens,
        rotate: rotate,
      ).join();

  /// The answer as text pieces, in order. Cancelling the subscription closes
  /// the connection. [rotate] starts further along the model chain, so
  /// parallel requests spread over models (each has its own rate limit).
  Stream<String> stream({
    required List<AiTurn> contents,
    String? system,
    double temperature = 0.2,
    bool json = false,
    Map<String, dynamic>? schema,
    int maxOutputTokens = 4096,
    int rotate = 0,
  }) async* {
    _requireKey();
    final messages = _messages(contents, system, json, schema);
    final chain = modelChain;
    final r = rotate % chain.length;
    final res = await _open(
      [...chain.sublist(r), ...chain.sublist(0, r)],
      (m) => _body(
        m,
        messages: messages,
        temperature: temperature,
        json: json,
        maxOutputTokens: maxOutputTokens,
      ),
    );
    yield* _readEvents(res);
  }

  /// Reads all text in an image (any language or script) with the vision
  /// model. [image] is JPEG or PNG bytes.
  Future<String> readImageText(Uint8List image, {String mime = 'image/jpeg'}) {
    _requireKey();
    final messages = [
      {
        'role': 'user',
        'content': [
          {
            'type': 'text',
            'text':
                'Transcribe all text in this image exactly as written, in its '
                'original language and script. Do not translate. Keep the '
                'reading order, line breaks and paragraphs. Reply with the '
                'text only. If there is no text, reply with nothing.',
          },
          {
            'type': 'image_url',
            'image_url': {'url': 'data:$mime;base64,${base64Encode(image)}'},
          },
        ],
      },
    ];
    final m = Env.aiVisionModel;
    return () async* {
      final res = await _open(
        [m],
        (m) => _body(
          m,
          messages: messages,
          temperature: 0,
          json: false,
          maxOutputTokens: 4096,
        ),
      );
      yield* _readEvents(res, allowEmpty: true);
    }().join();
  }

  void _requireKey() {
    if (!isConfigured) {
      throw AiException(
        'AI is not set up in this build. Please contact the app developer.',
        retryable: false,
      );
    }
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $apiKey',
  };

  /// Sends the request down [chain] until one model starts answering
  /// (HTTP 200), applying the fallback and retry rules.
  Future<http.StreamedResponse> _open(
    List<String> chain,
    Map<String, dynamic> Function(String model) bodyFor,
  ) async {
    const maxAttempts = 3;
    var mi = 0;
    var attempt = 0;
    var rateRounds = 0;
    Duration? shortestWait;
    while (true) {
      attempt++;
      final m = chain[mi];
      final hasNext = mi < chain.length - 1;
      final req =
          http.Request('POST', Uri.parse(Env.aiBaseUrl))
            ..headers.addAll(_headers)
            ..body = jsonEncode(bodyFor(m));
      final http.StreamedResponse res;
      try {
        res = await _client.send(req).timeout(firstChunkTimeout);
      } on TimeoutException {
        if (hasNext) {
          mi++;
          attempt = 0;
          continue;
        }
        throw AiException('The AI took too long to respond. Please retry.');
      } on SocketException {
        throw AiException(
          'No internet connection. Check your network and retry.',
        );
      } on HandshakeException {
        throw AiException('Secure connection to the AI failed. Please retry.');
      } on http.ClientException {
        throw AiException('Network error talking to the AI. Please retry.');
      }
      if (res.statusCode == 200) return res;

      final body = await _readBody(res);
      final status = res.statusCode;
      final lower = body.toLowerCase();
      if (status == 400 &&
          lower.contains('reasoning') &&
          _noReasoningConfig.add(m)) {
        attempt--; // same model, without the setting it rejected
        continue;
      }
      final modelGone =
          status == 404 ||
          (status == 400 &&
              (lower.contains('model_not_found') ||
                  lower.contains('decommissioned') ||
                  lower.contains('does not exist')));
      if ((modelGone || status == 503 || status == 498) && hasNext) {
        mi++;
        attempt = 0;
        continue;
      }
      if (status == 429) {
        final wait = _retryAfter(res.headers);
        if (wait != null && (shortestWait == null || wait < shortestWait)) {
          shortestWait = wait;
        }
        if (hasNext) {
          mi++;
          attempt = 0;
          continue;
        }
        // Every model is limited right now: wait for the earliest reset.
        final w = shortestWait ?? const Duration(seconds: 20);
        if (rateRounds < 2 && w <= const Duration(seconds: 65)) {
          rateRounds++;
          shortestWait = null;
          await sleep(w + const Duration(milliseconds: 500));
          mi = 0;
          attempt = 0;
          continue;
        }
      } else if (status >= 500 && attempt < maxAttempts) {
        await sleep(Duration(seconds: 2 << attempt));
        continue;
      }
      throw _error(status, body, m);
    }
  }

  Future<String> _readBody(http.StreamedResponse res) async {
    try {
      final bytes = await res.stream.toBytes().timeout(idleTimeout);
      return utf8.decode(bytes, allowMalformed: true);
    } on Exception {
      return '';
    }
  }

  /// Parses the server-sent events of a streamed answer. Each `data:` line
  /// is one chat.completion.chunk; reasoning deltas are skipped.
  Stream<String> _readEvents(
    http.StreamedResponse res, {
    bool allowEmpty = false,
  }) async* {
    var produced = false;
    var events = 0;
    String? finish;
    final lines = res.stream
        .timeout(idleTimeout)
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    try {
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        final Map<String, dynamic> j;
        try {
          j = jsonDecode(data) as Map<String, dynamic>;
        } on FormatException {
          continue;
        }
        events++;
        final err = j['error'];
        if (err != null) {
          final msg = err is Map ? '${err['message'] ?? ''}' : '$err';
          throw AiException(
            msg.isEmpty
                ? 'The AI stopped with an error. Please retry.'
                : 'The AI stopped with an error: $msg',
          );
        }
        final choices = j['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final c = choices.first as Map<String, dynamic>;
        finish = (c['finish_reason'] as String?) ?? finish;
        final text = (c['delta'] as Map?)?['content'];
        if (text is String && text.isNotEmpty) {
          produced = true;
          yield text;
        }
      }
    } on TimeoutException {
      throw AiException('The AI stopped responding. Please retry.');
    } on SocketException {
      throw AiException('Connection lost while the AI was answering. Retry.');
    } on http.ClientException {
      throw AiException('Connection lost while the AI was answering. Retry.');
    }
    if (produced) return;
    if (events == 0) {
      throw AiException('The AI returned an unreadable response. Retry.');
    }
    if (allowEmpty && finish == 'stop') return;
    throw AiException(switch (finish) {
      'content_filter' => 'The AI declined this request.',
      'length' =>
        'The AI ran out of space before answering. Please retry with less text.',
      _ => 'The AI returned an empty response. Please retry.',
    });
  }

  /// Groq sends `retry-after` in seconds on 429.
  static Duration? _retryAfter(Map<String, String> headers) {
    final v = headers['retry-after'];
    final s = v == null ? null : double.tryParse(v.trim());
    return s == null ? null : Duration(milliseconds: (s * 1000).round());
  }

  static String _errorMessage(String body) {
    try {
      return '${jsonDecode(body)['error']?['message'] ?? ''}';
    } on Object {
      return ''; // not a JSON error body
    }
  }

  AiException _error(int status, String body, String usedModel) {
    final msg = _errorMessage(body);
    return switch (status) {
      429 => AiException(
        'The AI is busy (free-tier limit reached). Wait a minute and retry.',
        quota: true,
      ),
      413 => AiException(
        'This text is too long for the AI in one request. Try a shorter '
        'selection or fewer pages.',
        retryable: false,
      ),
      401 || 403 => AiException(
        'The AI key in this build was rejected. Please contact the app '
        'developer.',
        retryable: false,
      ),
      404 => AiException(
        'AI model "$usedModel" is not available.',
        retryable: false,
      ),
      400 => AiException('The AI rejected the request: $msg', retryable: false),
      >= 500 => AiException(
        'The AI service is having problems (error $status). Please retry in '
        'a moment.',
      ),
      _ => AiException('AI error $status. Please retry.'),
    };
  }

  /// Parses a JSON response that might be wrapped in ``` fences.
  Map<String, dynamic> parseJson(String raw) {
    var s = raw.trim();
    if (s.startsWith('```')) {
      s =
          s
              .replaceFirst(RegExp(r'^```(json)?'), '')
              .replaceFirst(RegExp(r'```$'), '')
              .trim();
    }
    final start = s.indexOf('{');
    final end = s.lastIndexOf('}');
    if (start > 0 && end > start) s = s.substring(start, end + 1);
    try {
      return jsonDecode(s) as Map<String, dynamic>;
    } on FormatException {
      throw AiException('The AI returned an unreadable answer. Please retry.');
    } on TypeError {
      throw AiException('The AI returned an unreadable answer. Please retry.');
    }
  }
}
