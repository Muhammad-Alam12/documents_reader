// AI model fallback, driven through the journey harness.
// The widget journeys themselves live in test/journeys/.
import 'package:docu_ai/app/services/ai_service.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'support/harness.dart';

void main() {
  testWidgets('ai: 503 falls back to next model; 429 tries every model', (
    t,
  ) async {
    final h = Harness(t, 'fallback');
    await h.boot(size: const Size(412, 915));
    Get.find<StorageService>().userApiKey = 'k';
    final g = Get.find<AiService>();
    Future<Object?> call() async {
      Object? err;
      await t.runAsync(() async {
        try {
          await g.generate(contents: [AiTurn('user', 'hi')]);
        } catch (e) {
          err = e;
        }
      });
      return err;
    }

    aiModels.clear();
    aiMode = '503';
    expect('${await call()}', contains('having problems'));
    expect(aiModels, [
      'openai/gpt-oss-120b',
      'qwen/qwen3.8-27b',
      'openai/gpt-oss-20b',
      'openai/gpt-oss-20b',
      'openai/gpt-oss-20b',
    ]);

    // Rate limits are per model: each model is tried, then the whole chain
    // again after the reported reset, twice, before giving up.
    aiModels.clear();
    aiMode = '429';
    final e = await call();
    expect(e, isA<AiException>().having((x) => x.quota, 'quota', true));
    expect(aiModels.length, 9);
    aiMode = 'ok';
    await h.tearDown();
  });
}
