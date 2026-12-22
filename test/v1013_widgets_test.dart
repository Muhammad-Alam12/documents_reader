// v1.0.13 screens: translation through Google (no AI consent needed),
// Google down -> AI fallback after consent, a document that cannot be read
// shows an error with Retry, failed jobs offer Retry, and PDF -> Word
// from the converter with the "Keep exact look" option.
import 'dart:io';

import 'package:docu_ai/app/core/utils/ui_helpers.dart';
import 'package:docu_ai/app/data/repositories/document_repository.dart';
import 'package:docu_ai/app/routes/app_routes.dart';
import 'package:docu_ai/app/services/file_manager_service.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:archive/archive.dart';

import 'support/harness.dart';

void main() {
  testWidgets('translate: Google first, no AI consent, no AI call', (t) async {
    final h = Harness(t, 'tr_google');
    await h.boot(size: const Size(412, 915));
    googleMode = 'ok';
    Get.toNamed(Routes.translate);
    await h.settle();
    await h.type('Hello world. This is a test.');
    await h.settle();
    await h.tap(
      find.widgetWithText(FilledButton, 'Translate'),
      what: 'translate',
      rounds: 10,
    );
    await h.waitFor(() => h.hasTextContaining('Bonjour'), what: 'translation');
    expect(h.hasText('Send text to the AI?'), isFalse);
    expect(googleCalls, greaterThan(0));
    expect(aiCalls, 0);
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('translate: Google down -> AI after consent', (t) async {
    final h = Harness(t, 'tr_fallback');
    await h.boot(size: const Size(412, 915));
    googleMode = 'down';
    Get.find<StorageService>().userApiKey = 'test-key';
    Get.toNamed(Routes.translate);
    await h.settle();
    await h.type('Hello world. This is a test.');
    await h.settle();
    await h.tap(
      find.widgetWithText(FilledButton, 'Translate'),
      what: 'translate',
      rounds: 10,
    );
    await h.waitFor(
      () => h.hasText('Send text to the AI?'),
      what: 'AI consent',
    );
    await h.tapText('Send to AI');
    await h.waitFor(() => h.hasTextContaining('Bonjour'), what: 'translation');
    expect(aiCalls, greaterThan(0));
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('translate: unreadable document shows error with Retry', (
    t,
  ) async {
    final h = Harness(t, 'tr_bad_doc');
    await h.boot(size: const Size(412, 915));
    final d = await t.runAsync(
      () => Get.find<FileManagerService>().addBytes(
        // A ".docx" that is not a Word file at all.
        List<int>.filled(64, 7),
        'Broken.docx',
      ),
    );
    await h.settle();
    Get.toNamed(Routes.translate, arguments: {'id': d!.id});
    await h.waitFor(
      () => h.hasTextContaining('may be empty or damaged'),
      what: 'read error',
    );
    expect(h.hasText('Retry'), isTrue);
    // Fix the file, then Retry reads it again.
    await t.runAsync(() async {
      final a = Archive();
      const xml =
          '<?xml version="1.0"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
          '<w:body><w:p><w:r><w:t>Fixed text</w:t></w:r></w:p></w:body></w:document>';
      a.addFile(ArchiveFile('word/document.xml', xml.length, xml.codeUnits));
      await File(d.path).writeAsBytes(ZipEncoder().encode(a));
    });
    await h.tapText('Retry', rounds: 10);
    await h.waitFor(
      () => h.hasTextContaining('Fixed text'),
      what: 'text after retry',
    );
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('a failed job offers Retry and runs again', (t) async {
    final h = Harness(t, 'busy_retry');
    await h.boot(size: const Size(412, 915));
    final logged = <Object>[];
    Ui.onLog = (e, s) => logged.add(e);
    var runs = 0;
    Ui.busy(() async {
      runs++;
      if (runs == 1) throw const FileSystemException('Disk full');
      return 1;
    }, label: 'Saving…');
    await h.settle(6);
    expect(logged, hasLength(1));
    expect(h.hasTextContaining('Saving failed'), isTrue);
    await t.tap(find.text('Retry'));
    await h.settle(6);
    expect(runs, 2);
    Ui.onLog = null;
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('converter: PDF to Word with Keep exact look', (t) async {
    final h = Harness(t, 'pdf_word');
    await h.boot(size: const Size(412, 915));
    await t.runAsync(
      () => Get.find<FileManagerService>().addBytes(
        makePdf(pages: 2),
        'Scan.pdf',
      ),
    );
    await h.settle();
    Get.toNamed(Routes.converter, arguments: {'from': 'pdf', 'to': 'docx'});
    await h.settle();
    await h.tapText('Choose from Documents');
    await h.tapText('Scan.pdf');
    await h.waitFor(() => h.hasText('Keep exact look'), what: 'option');
    await h.tap(find.byType(Switch), what: 'exact look switch');
    await h.tapText('Convert to Word');
    final repo = Get.find<DocumentRepository>();
    await h.waitFor(
      () => repo.docs.any((d) => d.name == 'Scan.docx'),
      what: 'converted',
      seconds: 60,
    );
    await h.settle(6);
    expect(await h.seeText('Save to device'), isTrue);
    final out = repo.docs.firstWhere((d) => d.name == 'Scan.docx');
    final arc = ZipDecoder().decodeBytes(File(out.path).readAsBytesSync());
    expect(arc.findFile('word/media/image1.jpeg'), isNotNull);
    expect(arc.findFile('word/media/image2.jpeg'), isNotNull);
    expect(h.errors, isEmpty);
    await h.tearDown();
  });
}
