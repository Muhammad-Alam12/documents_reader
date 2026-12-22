// Regression: imported documents must survive an app restart (device bug
// report v1.0.3: "imported files don't persist after closing the app").
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docu_ai/app/data/repositories/document_repository.dart';
import 'package:docu_ai/app/services/export_service.dart';
import 'package:docu_ai/app/services/file_manager_service.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'support/harness.dart';

void main() {
  testWidgets('imports and generated files persist across restarts', (t) async {
    final h = Harness(t, 'persist');
    await h.boot(size: const Size(360, 800));

    // A picker that returns a cache path (file_picker on most devices) and
    // one that only returns a content:// URI.
    final cached =
        File(p.join(h.dir, 'cache', 'file_picker', 'Guide.pdf'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(makePdf(pages: 2));
    h.fp.next =
        () => [
          PathFile(cached),
          ContentFile('notes.txt', Uint8List.fromList('Hello'.codeUnits)),
        ];
    await h.tapText('Import', rounds: 6);
    final repo = Get.find<DocumentRepository>();
    await h.waitFor(() => repo.docs.length == 2, what: 'two imports');
    await h.closeOverlays();

    final s = Get.find<StorageService>();
    expect(
      repo.docs.map((d) => d.name),
      containsAll(['Guide.pdf', 'notes.txt']),
    );
    for (final d in repo.docs) {
      // Stored in the permanent app documents folder, not cache/temp.
      expect(d.path, startsWith(s.library.path));
      expect(p.isWithin(p.join(h.dir, 'docs'), d.path), isTrue);
      expect(File(d.path).existsSync(), isTrue);
    }
    // The durable index is on disk as soon as import returns.
    expect(s.libraryIndex.existsSync(), isTrue);
    final guide = repo.docs.firstWhere((d) => d.name == 'Guide.pdf');
    guide.isFavorite = true;
    guide.bookmarks.add(2);
    // Saved through the same serialised writer the UI uses; settle lets the
    // file I/O finish inside the test's fake-async zone.
    unawaited(repo.update(guide));
    await h.settle();

    // Generated files go through the same calls the scanner (Save PDF), the
    // translator/text result (Save as) and the PDF tools (Make a copy) use.
    final files = Get.find<FileManagerService>();
    unawaited(files.addBytes(makePdf(pages: 1), 'Scan 2026-11-26 00.10.pdf'));
    unawaited(
      Get.find<ExportService>().exportText(
        'Bonjour',
        'notes - French',
        ExportFormat.txt,
      ),
    );
    unawaited(files.duplicate(guide));
    await h.waitFor(() => repo.docs.length == 5, what: 'generated files');
    await h.settle();
    for (final d in repo.docs) {
      expect(d.path, startsWith(s.library.path));
    }
    const all = [
      'Guide.pdf',
      'notes.txt',
      'Scan 2026-11-26 00.10.pdf',
      'notes - French.txt',
      'Guide (1).pdf',
    ];

    // The picker's cache copy may be wiped by the OS at any time.
    cached.deleteSync();

    // ---- restart 1: plain cold start.
    await h.restart();
    var r = Get.find<DocumentRepository>();
    expect(r.docs.map((d) => d.name), containsAll(all));
    final g = r.docs.firstWhere((d) => d.name == 'Guide.pdf');
    expect(g.isFavorite, isTrue);
    expect(g.bookmarks, [2]);
    await h.tab('Documents');
    expect(find.text('Guide.pdf'), findsWidgets);

    // ---- restart 2: GetStorage mirror lost (the v1.0.3 failure mode).
    await t.runAsync(() async {
      await Get.find<StorageService>().box.remove('docs');
    });
    await h.restart();
    r = Get.find<DocumentRepository>();
    expect(r.docs.length, all.length);

    // ---- restart 3: index file lost too -> Library folder is rescanned.
    await t.runAsync(() async {
      final st = Get.find<StorageService>();
      await st.box.remove('docs');
      await st.libraryIndex.delete();
    });
    await h.restart();
    r = Get.find<DocumentRepository>();
    expect(r.docs.map((d) => d.name), containsAll(all));
    expect(Get.find<StorageService>().libraryIndex.existsSync(), isTrue);

    // ---- a file removed behind the app's back is flagged, not dropped.
    final notes = r.docs.firstWhere((d) => d.name == 'notes.txt');
    await t.runAsync(() => File(notes.path).delete());
    await h.restart();
    r = Get.find<DocumentRepository>();
    final n2 = r.docs.firstWhere((d) => d.name == 'notes.txt');
    expect(r.isMissing(n2), isTrue);

    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  // v1.0.12: a file shared to DocuAI ("Open with" / "Share") is copied to
  // cache/incoming by MainActivity and imported once Home shows. When the
  // app was closed before that, the copy was orphaned and the file never
  // appeared. It is now recovered on the next start, and stays after more
  // restarts.
  testWidgets('a shared file left in cache/incoming is recovered', (t) async {
    final dir = Directory.systemTemp.createTempSync('docuai_incoming').path;
    final left =
        File(p.join(dir, 'tmp', 'incoming', '123456', 'Shared.pdf'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(makePdf(pages: 1));
    left.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
    final h = Harness(t, 'incoming', dir: dir);
    await h.boot(size: const Size(360, 800));
    var repo = Get.find<DocumentRepository>();
    await h.waitFor(
      () => repo.docs.any((d) => d.name == 'Shared.pdf'),
      what: 'recovered shared file',
    );
    await h.settle();
    final s = Get.find<StorageService>();
    final d = repo.docs.firstWhere((d) => d.name == 'Shared.pdf');
    expect(d.path, startsWith(s.library.path));
    expect(left.parent.existsSync(), isFalse); // cache copy removed

    // The index record carries path, name, type/ext and the import date.
    final j = jsonDecode(s.libraryIndex.readAsStringSync()) as Map;
    final rec = (j['docs'] as List).cast<Map>().firstWhere(
      (e) => e['name'] == 'Shared.pdf',
    );
    expect(rec['path'], d.path);
    expect(rec['ext'], 'pdf');
    expect(rec['type'], 'pdf');
    expect(DateTime.tryParse('${rec['addedAt']}'), isNotNull);

    // Shown on Home under Recent files without being opened.
    await t.dragUntilVisible(
      find.text('Recent files'),
      find.byType(ListView).first,
      const Offset(0, -200),
    );
    await h.settle();
    expect(find.text('Recent files'), findsOneWidget);
    expect(find.text('Shared.pdf'), findsWidgets);

    await h.restart();
    repo = Get.find<DocumentRepository>();
    expect(repo.docs.where((d) => d.name == 'Shared.pdf').length, 1);
    expect(h.errors, isEmpty);
    await h.tearDown();
  });
}
