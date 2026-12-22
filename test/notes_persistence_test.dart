// v1.0.15 regression: "notes are not saved, after closing and reopening the
// app they disappear". Notes now live in DocuAI/notes.json and come back
// after cold restarts, a rename and a rebuilt library index (new id).
import 'dart:io';
import 'dart:typed_data';

import 'package:docu_ai/app/data/repositories/document_repository.dart';
import 'package:docu_ai/app/data/repositories/notes_repository.dart';
import 'package:docu_ai/app/routes/app_routes.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'support/harness.dart';

void main() {
  testWidgets('document notes persist across restarts and show again', (
    t,
  ) async {
    final h = Harness(t, 'notes');
    await h.boot(size: const Size(360, 800));
    // Two files, so the import does not open the first one by itself.
    h.fp.next =
        () => [
          ContentFile('Plan.txt', Uint8List.fromList('Hello notes'.codeUnits)),
          ContentFile('Other.txt', Uint8List.fromList('Other file'.codeUnits)),
        ];
    await h.tapText('Import', rounds: 6);
    var repo = Get.find<DocumentRepository>();
    await h.waitFor(() => repo.docs.length == 2, what: 'import');
    await h.closeOverlays();
    final doc = repo.docs.firstWhere((d) => d.name == 'Plan.txt');

    await t.runAsync(() async {
      await Get.find<NotesRepository>().add(doc, 'Call the client', page: 1);
      await Get.find<NotesRepository>().add(doc, 'Whole-file note');
    });
    final file = File(
      p.join(Get.find<StorageService>().root.path, 'DocuAI', 'notes.json'),
    );
    expect(file.existsSync(), isTrue);

    // ---- restart 1: cold start, same id.
    await h.restart();
    var notes = Get.find<NotesRepository>();
    expect(notes.forDoc(doc.id).map((n) => n.text).toSet(), {
      'Call the client',
      'Whole-file note',
    });

    // The viewer shows them straight away.
    Get.toNamed(Routes.viewer, arguments: {'id': doc.id});
    await h.settle();
    expect(find.byTooltip('Notes (2)'), findsOneWidget);
    Get.back();
    await h.settle();

    // ---- restart 2: library index lost; the file is re-registered under a
    // new id and its notes follow it by content.
    await t.runAsync(() async {
      final st = Get.find<StorageService>();
      await st.box.remove('docs');
      await st.libraryIndex.delete();
    });
    await h.restart();
    repo = Get.find<DocumentRepository>();
    notes = Get.find<NotesRepository>();
    final again = repo.docs.firstWhere((d) => d.name == 'Plan.txt');
    await t.runAsync(
      () => notes.attach(again, isLive: (id) => repo.byId(id) != null),
    );
    expect(notes.forDoc(again.id).length, 2);

    expect(h.errors, isEmpty);
    await h.tearDown();
  });
}
