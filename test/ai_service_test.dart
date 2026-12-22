// Request/response handling of the Groq (OpenAI-compatible) client against
// the streaming chat-completions response shape.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docu_ai/app/services/ai_service.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'support/harness.dart';

void main() {
  late List<http.Request> sent;
  late List<http.Response> queue;
  late AiService g;

  Future<void> setUpService(WidgetTester t) async {
    PathProviderPlatform.instance = FakePP(
      Directory.systemTemp.createTempSync('ai').path,
    );
    sent = [];
    queue = [];
    await t.runAsync(() async {
      final s = await StorageService().init();
      Get.put(s);
      s.userApiKey = 'k';
      s.modelOverride = '';
    });
    g = AiService(
      client: MockClient((r) async {
        sent.add(r);
        return queue.isEmpty ? http.Response('{}', 500) : queue.removeAt(0);
      }),
    )..sleep = (_) async {};
  }

  Future<Object?> run(
    WidgetTester t,
    List<http.Response> q, {
    bool json = false,
  }) async {
    queue = q;
    Object? out;
    await t.runAsync(() async {
      try {
        out = await g.generate(
          system: 'sys',
          json: json,
          schema: json ? {'type': 'OBJECT'} : null,
          contents: [AiTurn('user', 'hi'), AiTurn('model', 'yo')],
        );
      } catch (e) {
        out = e;
      }
    });
    return out;
  }

  http.Response err(int code, String msg, {Map<String, String>? headers}) =>
      http.Response(
        jsonEncode({
          'error': {'message': msg},
        }),
        code,
        headers: headers ?? const {},
      );

  testWidgets('request shape matches the chat completions API', (t) async {
    await setUpService(t);
    final r = await run(t, [
      sseResponse(['Hel', 'lo']),
    ], json: true);
    expect(r, 'Hello');
    final req = sent.single;
    expect('${req.url}', 'https://api.groq.com/openai/v1/chat/completions');
    expect(req.headers['Authorization'], 'Bearer k');
    final b = jsonDecode(req.body);
    expect(b['model'], 'openai/gpt-oss-120b');
    expect(b['stream'], true);
    expect(b['response_format'], {'type': 'json_object'});
    expect(b['reasoning_effort'], 'low');
    expect(b['messages'][0]['role'], 'system');
    expect(b['messages'][0]['content'], startsWith('sys'));
    expect(b['messages'][0]['content'], contains('JSON Schema'));
    expect(b['messages'][1], {'role': 'user', 'content': 'hi'});
    expect(b['messages'][2], {'role': 'assistant', 'content': 'yo'});
    Get.reset();
  });

  testWidgets('reasoning deltas are skipped; length explained', (t) async {
    await setUpService(t);
    final withReasoning = http.Response(
      [
        sseEvent({
          'choices': [
            {
              'delta': {'reasoning': 'thinking...'},
            },
          ],
        }),
        sseEvent({
          'choices': [
            {
              'delta': {'content': 'Answer'},
              'finish_reason': 'stop',
            },
          ],
        }),
        'data: [DONE]\n\n',
      ].join(),
      200,
    );
    expect(await run(t, [withReasoning]), 'Answer');
    final e = await run(t, [
      sseResponse([''], finish: 'length'),
    ]);
    expect('$e', contains('ran out of space'));
    Get.reset();
  });

  testWidgets('429 moves to the next model, which answers', (t) async {
    await setUpService(t);
    final r = await run(t, [
      err(429, 'Rate limit reached', headers: {'retry-after': '3'}),
      sseResponse(['ok']),
    ]);
    expect(r, 'ok');
    expect(sent.map((s) => jsonDecode(s.body)['model']).toList(), [
      'openai/gpt-oss-120b',
      'qwen/qwen3.8-27b',
    ]);
    expect(jsonDecode(sent.last.body)['reasoning_effort'], 'none');
    Get.reset();
  });

  testWidgets('long rate-limit wait fails fast as a quota error', (t) async {
    await setUpService(t);
    final e = await run(t, [
      for (var i = 0; i < 3; i++)
        err(429, 'Rate limit reached', headers: {'retry-after': '600'}),
    ]);
    expect(sent.length, 3);
    expect(e, isA<AiException>().having((x) => x.quota, 'quota', true));
    Get.reset();
  });

  testWidgets('bad key, too large, stream error, non-JSON body', (t) async {
    await setUpService(t);
    expect(
      '${await run(t, [err(401, 'Invalid API Key')])}',
      contains('rejected'),
    );
    expect(
      '${await run(t, [err(413, 'Request too large')])}',
      contains('too long'),
    );
    expect(
      '${await run(t, [
        http.Response(sseEvent({
          'error': {'message': 'boom'},
        }), 200),
      ])}',
      contains('boom'),
    );
    expect(
      '${await run(t, [http.Response('<html>', 200)])}',
      contains('unreadable'),
    );
    expect(g.parseJson('```json\n{"a":1}\n```'), {'a': 1});
    expect(g.parseJson('Here you go: {"a":2}'), {'a': 2});
    Get.reset();
  });

  testWidgets('a model that rejects the reasoning setting is retried', (
    t,
  ) async {
    await setUpService(t);
    final r = await run(t, [
      err(400, '`reasoning_effort` is not supported with this model'),
      sseResponse(['fine']),
    ]);
    expect(r, 'fine');
    expect(sent.length, 2);
    expect(jsonDecode(sent.last.body).containsKey('reasoning_effort'), isFalse);
    Get.reset();
  });

  testWidgets('image text is read with the vision model', (t) async {
    await setUpService(t);
    queue = [
      sseResponse(['سلام ', 'دنیا']),
    ];
    String? out;
    await t.runAsync(() async {
      out = await g.readImageText(Uint8List.fromList([1, 2, 3]));
    });
    expect(out, 'سلام دنیا');
    final b = jsonDecode(sent.single.body);
    expect(b['model'], 'qwen/qwen3.8-27b');
    final parts = b['messages'][0]['content'] as List;
    expect(parts[1]['image_url']['url'], startsWith('data:image/jpeg;base64,'));
    Get.reset();
  });

  testWidgets('answer arrives in pieces; slow model falls back', (t) async {
    await setUpService(t);
    final pieces = <String>[];
    final models = <String>[];
    g = AiService(
      client: MockClient((r) async {
        final m = '${jsonDecode(r.body)['model']}';
        models.add(m);
        if (m == 'openai/gpt-oss-120b') {
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
        return sseResponse(['Hel', 'lo ', 'world']);
      }),
    )..firstChunkTimeout = const Duration(milliseconds: 100);
    await t.runAsync(() async {
      await g.stream(contents: [AiTurn('user', 'hi')]).forEach(pieces.add);
    });
    expect(pieces, ['Hel', 'lo ', 'world']);
    expect(models, ['openai/gpt-oss-120b', 'qwen/qwen3.8-27b']);
    Get.reset();
  });
}
