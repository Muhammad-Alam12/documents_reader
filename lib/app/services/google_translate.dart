import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Google Translate failed (network, rate limit, unexpected answer).
class GoogleTranslateException implements Exception {
  final String message;
  const GoogleTranslateException(this.message);
  @override
  String toString() => message;
}

/// One piece of a long text plus the whitespace that followed it in the
/// original, so the translated pieces can be joined back with the same
/// line breaks.
class TextPiece {
  final String text;
  final String separator;
  const TextPiece(this.text, this.separator);
}

/// Translation by Google's free public web endpoint
/// (`translate.googleapis.com/translate_a/single?client=gtx`): no API key,
/// no account, no cost. Long texts are sent in pieces of about 4,500
/// characters, cut on paragraph, line or sentence boundaries, and joined
/// back with the original line breaks.
class GoogleTranslator {
  GoogleTranslator({
    http.Client? client,
    this.timeout = const Duration(seconds: 25),
    this.maxAttempts = 3,
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;
  final int maxAttempts;

  /// Waits between retries; tests replace it to run instantly.
  Future<void> Function(Duration) sleep = Future.delayed;

  static const endpoint = 'https://translate.googleapis.com/translate_a/single';
  static const chunkSize = 4500;

  /// The app's language codes as Google Translate knows them.
  static String googleCode(String code) => switch (code) {
    'auto' || '' => 'auto',
    'zh' || 'zh-Hans' || 'zh-CN' => 'zh-CN',
    'zh-Hant' || 'zh-TW' => 'zh-TW',
    'he' || 'iw' => 'iw',
    'fil' || 'tl' => 'tl',
    'jv' || 'jw' => 'jw',
    'nb' || 'nn' || 'no' => 'no',
    _ => code,
  };

  /// Google's codes back to the app's (for the detected language).
  static String appCode(String google) => switch (google) {
    'zh-CN' || 'zh' => 'zh',
    'zh-TW' => 'zh-TW',
    'iw' || 'he' => 'he',
    'tl' || 'fil' => 'fil',
    'jw' => 'jv',
    _ => google,
  };

  /// Splits [text] into pieces of at most [size] characters, preferring
  /// (in order) a blank line, a line break, the end of a sentence, a space.
  /// Joining every piece's text and separator gives back [text] (except
  /// leading whitespace, which is returned as the first piece's
  /// separator-free prefix by [leadingWhitespace]).
  static List<TextPiece> chunk(String text, {int size = chunkSize}) {
    final out = <TextPiece>[];
    var pos = 0;
    // Leading whitespace is kept by the caller; skip it here.
    while (pos < text.length && _isSpace(text.codeUnitAt(pos))) {
      pos++;
    }
    while (pos < text.length) {
      var end = text.length;
      if (end - pos > size) {
        end = _cut(text, pos, pos + size);
      }
      var sepEnd = end;
      while (sepEnd < text.length && _isSpace(text.codeUnitAt(sepEnd))) {
        sepEnd++;
      }
      // Trailing whitespace of the piece itself belongs to the separator.
      var textEnd = end;
      while (textEnd > pos && _isSpace(text.codeUnitAt(textEnd - 1))) {
        textEnd--;
      }
      out.add(
        TextPiece(
          text.substring(pos, textEnd),
          text.substring(textEnd, sepEnd),
        ),
      );
      pos = sepEnd;
    }
    return out;
  }

  static String leadingWhitespace(String text) {
    var i = 0;
    while (i < text.length && _isSpace(text.codeUnitAt(i))) {
      i++;
    }
    return text.substring(0, i);
  }

  static bool _isSpace(int c) =>
      c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0xA0;

  static final _sentenceEnd = RegExp(r'[.!?;:。！？۔؟।]+["”’)\]]*\s');

  static int _cut(String text, int start, int limit) {
    final window = text.substring(start, limit);
    final min = (window.length * 0.3).floor();
    for (final sep in ['\n\n', '\n']) {
      final i = window.lastIndexOf(sep);
      if (i > min) return start + i + sep.length;
    }
    int? last;
    for (final m in _sentenceEnd.allMatches(window)) {
      if (m.end > min) last = m.end;
    }
    if (last != null) return start + last;
    final sp = window.lastIndexOf(' ');
    if (sp > min) return start + sp + 1;
    // No boundary at all: do not split a surrogate pair.
    var cut = limit;
    final c = text.codeUnitAt(cut - 1);
    if (c >= 0xD800 && c <= 0xDBFF) cut--;
    return cut;
  }

  /// Parses the endpoint's nested JSON array:
  /// `[[["Bonjour","Hello",…],…],null,"en",…]`. Returns the translation
  /// (segments joined) and the detected source language (Google code).
  static (String, String?) parse(String body) {
    final Object? j;
    try {
      j = jsonDecode(body);
    } on FormatException {
      throw const GoogleTranslateException(
        'Google Translate sent an unexpected answer',
      );
    }
    if (j is! List || j.isEmpty) {
      throw const GoogleTranslateException(
        'Google Translate sent an unexpected answer',
      );
    }
    final b = StringBuffer();
    final segs = j[0];
    if (segs is List) {
      for (final s in segs) {
        if (s is List && s.isNotEmpty && s[0] is String) b.write(s[0]);
      }
    }
    final detected = j.length > 2 && j[2] is String ? j[2] as String : null;
    return (b.toString(), detected);
  }

  /// Translates one piece (≤ [chunkSize] chars), retrying network errors,
  /// rate limits and server errors with backoff.
  Future<(String, String?)> translatePiece(
    String text, {
    required String target,
    String source = 'auto',
  }) async {
    final uri = Uri.parse(endpoint).replace(
      queryParameters: {
        'client': 'gtx',
        'sl': googleCode(source),
        'tl': googleCode(target),
        'dt': 't',
        'ie': 'UTF-8',
        'oe': 'UTF-8',
      },
    );
    Object? last;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (attempt > 0) {
        await sleep(Duration(milliseconds: 800 * (1 << (attempt - 1))));
      }
      try {
        // POST: long texts do not fit in a URL.
        final res = await _client
            .post(
              uri,
              headers: {
                'Content-Type':
                    'application/x-www-form-urlencoded; charset=UTF-8',
              },
              body: 'q=${Uri.encodeQueryComponent(text)}',
            )
            .timeout(timeout);
        if (res.statusCode == 200) {
          final body = utf8.decode(res.bodyBytes, allowMalformed: true);
          final r = parse(body);
          if (r.$1.trim().isEmpty && text.trim().isNotEmpty) {
            throw const GoogleTranslateException(
              'Google Translate returned no translation',
            );
          }
          return r;
        }
        last = GoogleTranslateException(
          res.statusCode == 429
              ? 'Google Translate is busy right now (too many requests)'
              : 'Google Translate is not available (HTTP ${res.statusCode})',
        );
        // A 4xx other than 429 will not get better by retrying.
        if (res.statusCode >= 400 &&
            res.statusCode < 500 &&
            res.statusCode != 429) {
          break;
        }
      } on TimeoutException {
        last = const GoogleTranslateException(
          'Google Translate did not answer in time',
        );
      } on SocketException {
        last = const GoogleTranslateException('No internet connection');
      } on http.ClientException catch (e) {
        last = GoogleTranslateException('Network error: ${e.message}');
      } on GoogleTranslateException catch (e) {
        last = e;
      } catch (e) {
        // Anything else (a proxy's odd answer, a client bug) is a failure
        // of this engine, never a crash: the caller falls back.
        last = GoogleTranslateException('Google Translate failed: $e');
        break;
      }
    }
    throw last is GoogleTranslateException
        ? last
        : const GoogleTranslateException('Google Translate failed');
  }

  /// Translates any length of text. [onProgress] gets (piece, pieces);
  /// [onText] the translation so far. Returns the translation and the
  /// detected source language as an app language code (or null).
  Future<(String, String?)> translate(
    String text, {
    required String target,
    String source = 'auto',
    void Function(int, int)? onProgress,
    void Function(String)? onText,
    bool Function()? cancelled,
  }) async {
    final pieces = chunk(text);
    final out = StringBuffer(leadingWhitespace(text));
    String? detected;
    for (var i = 0; i < pieces.length; i++) {
      if (cancelled?.call() ?? false) throw const GoogleCancelled();
      final p = pieces[i];
      final String translated;
      if (!RegExp(r'[^\s\d\p{P}\p{S}]', unicode: true).hasMatch(p.text)) {
        translated = p.text; // numbers / punctuation only
      } else {
        final r = await translatePiece(p.text, target: target, source: source);
        translated = r.$1.trimRight();
        detected ??= r.$2;
      }
      out
        ..write(translated)
        ..write(p.separator);
      onText?.call(out.toString());
      onProgress?.call(i + 1, pieces.length);
    }
    return (
      out.toString().trimRight(),
      detected == null ? null : appCode(detected),
    );
  }
}

/// Thrown when the caller cancels mid-translation.
class GoogleCancelled implements Exception {
  const GoogleCancelled();
}
