// v1.0.15: document notes persist in their own file and come back after an
// app restart, a rename, a lost library index and a damaged notes file.
import 'dart:convert';
import 'dart:io';

import 'package:docu_ai/app/data/models/doc_note.dart';
import 'package:docu_ai/app/data/repositories/notes_repository.dart';
import 'package:docu_ai/app/services/pdf_reader_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late File notesFile;
  late File docFile;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('notes_test');
    notesFile = File('${dir.path}/DocuAI/notes.json');
    docFile = File('${dir.path}/report.pdf')
      ..writeAsBytesSync(utf8.encode('%PDF-1.7\n${'x' * 200000}\n%%EOF'));
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  /// A fresh store reading the same file: what the app sees after a restart.
  Future<NotesStore> restart() => NotesStore(notesFile).load();

  test('a note survives an app restart and keeps page and text', () async {
    final s = await restart();
    final fp = await NotesStore.fingerprintOf(docFile.path);
    await s.add(
      docId: 'd1',
      docName: 'report.pdf',
      text: ' Check totals ',
      page: 3,
      fingerprint: fp,
    );
    await s.add(
      docId: 'd1',
      docName: 'report.pdf',
      text: 'Intro',
      page: 1,
      fingerprint: fp,
    );
    await s.add(docId: 'd2', docName: 'other.pdf', text: 'Elsewhere', page: 1);
    expect(notesFile.existsSync(), isTrue);

    final again = await restart();
    final notes = again.forDoc('d1');
    expect(notes.map((n) => n.text), ['Intro', 'Check totals']); // by page
    expect(notes.last.page, 3);
    expect(notes.last.docName, 'report.pdf');
    expect(again.forDoc('d2').single.text, 'Elsewhere');
  });

  test('edit and delete are saved too', () async {
    final s = await restart();
    final a = await s.add(docId: 'd1', docName: 'a.pdf', text: 'one', page: 1);
    final b = await s.add(docId: 'd1', docName: 'a.pdf', text: 'two', page: 2);
    expect(await s.edit(a.id, 'one (edited)'), isTrue);
    expect(await s.remove(b.id), isTrue);
    expect(await s.remove('missing'), isFalse);

    final again = await restart();
    expect(again.forDoc('d1').single.text, 'one (edited)');
    expect(
      again
              .forDoc('d1')
              .single
              .updatedAt
              .isAfter(again.forDoc('d1').single.createdAt) ||
          again.forDoc('d1').single.updatedAt ==
              again.forDoc('d1').single.createdAt,
      isTrue,
    );
  });

  test('a rename keeps the notes (same id) and records the new name', () async {
    final s = await restart();
    await s.add(docId: 'd1', docName: 'report.pdf', text: 'n', page: 1);
    final fp = await NotesStore.fingerprintOf(docFile.path);
    expect(await s.attach('d1', 'Q3 report.pdf', fingerprint: fp), isTrue);
    final again = await restart();
    expect(again.forDoc('d1').single.docName, 'Q3 report.pdf');
    expect(again.forDoc('d1').single.fingerprint, fp);
  });

  test('a document back under a new id gets its notes by content', () async {
    final s = await restart();
    final fp = await NotesStore.fingerprintOf(docFile.path);
    await s.add(
      docId: 'old',
      docName: 'report.pdf',
      text: 'keep me',
      page: 2,
      fingerprint: fp,
    );
    // Library index rebuilt: same file, new id, and renamed too.
    final again = await restart();
    await again.attach(
      'new',
      'renamed.pdf',
      fingerprint: fp,
      isLive: (id) => id == 'new',
    );
    expect(again.forDoc('old'), isEmpty);
    expect(again.forDoc('new').single.text, 'keep me');
    expect((await restart()).forDoc('new').single.page, 2);
  });

  test(
    'orphaned notes are found by file name; a live document keeps its own',
    () async {
      final s = await restart();
      await s.add(
        docId: 'gone',
        docName: 'Notes.PDF',
        text: 'orphan',
        page: 1,
        fingerprint: 'x',
      );
      await s.add(
        docId: 'live',
        docName: 'notes.pdf',
        text: 'mine',
        page: 1,
        fingerprint: 'y',
      );
      await s.attach(
        'fresh',
        'notes.pdf',
        fingerprint: 'z',
        isLive: (id) => id == 'live' || id == 'fresh',
      );
      expect(s.forDoc('fresh').single.text, 'orphan');
      expect(s.forDoc('live').single.text, 'mine');
    },
  );

  test(
    'a different file with the same content id but live owner is not taken',
    () async {
      final s = await restart();
      await s.add(docId: 'a', docName: 'a.pdf', text: 'A', fingerprint: 'same');
      await s.attach('b', 'b.pdf', fingerprint: 'same', isLive: (_) => true);
      expect(s.forDoc('a').single.text, 'A');
      expect(s.forDoc('b'), isEmpty);
    },
  );

  test('a damaged notes file falls back to the backup copy', () async {
    final s = await restart();
    await s.add(docId: 'd1', docName: 'a.pdf', text: 'safe', page: 1);
    notesFile.writeAsStringSync('{ not json');
    final again = await restart();
    expect(again.forDoc('d1').single.text, 'safe');
  });

  test('no file and garbage entries load as empty without throwing', () async {
    expect((await restart()).all, isEmpty);
    notesFile.parent.createSync(recursive: true);
    notesFile.writeAsStringSync(
      jsonEncode({
        'notes': [
          {'id': 1},
          'x',
          {
            'id': 'ok',
            'docId': 'd',
            'text': 't',
            'page': 4,
            'createdAt': '2026-01-02T03:04:05',
          },
        ],
      }),
    );
    final s = await restart();
    expect(s.all.single.page, 4);
    expect(s.all.single.createdAt, DateTime(2026, 1, 2, 3, 4, 5));
  });

  test('writes are serialised: the last change wins', () async {
    final s = await restart();
    final futures = [
      for (var i = 0; i < 25; i++)
        s.add(docId: 'd', docName: 'd.pdf', text: 'note $i', page: i + 1),
    ];
    await Future.wait(futures);
    final again = await restart();
    expect(again.forDoc('d').length, 25);
    expect(File('${notesFile.path}.tmp').existsSync(), isFalse);
  });

  test('fingerprint follows content, not the name', () async {
    final a = await NotesStore.fingerprintOf(docFile.path);
    final copy = docFile.copySync('${dir.path}/copy with new name.pdf');
    expect(await NotesStore.fingerprintOf(copy.path), a);
    copy.writeAsStringSync('changed', mode: FileMode.append);
    expect(await NotesStore.fingerprintOf(copy.path), isNot(a));
    expect(await NotesStore.fingerprintOf('${dir.path}/nope.pdf'), isNull);
  });

  test('DocNote json round trip', () {
    final n = DocNote(
      id: 'i',
      docId: 'd',
      docName: 'x.pdf',
      text: 'hi',
      page: null,
      fingerprint: 'f',
    );
    final back = DocNote.fromJson(jsonDecode(jsonEncode(n.toJson())))!;
    expect(back.page, isNull);
    expect(back.fingerprint, 'f');
    expect(back.text, 'hi');
    expect(DocNote.fromJson(null), isNull);
  });

  test('a save never writes an empty or non-PDF result over a document', () {
    expect(PdfReaderService.looksLikePdf(const []), isFalse);
    expect(
      PdfReaderService.looksLikePdf(utf8.encode('<html>not a pdf</html>')),
      isFalse,
    );
    expect(
      PdfReaderService.looksLikePdf(utf8.encode('%PDF-1.4\n1 0 obj')),
      isTrue,
    );
    expect(
      PdfReaderService.looksLikePdf(
        utf8.encode('junk\n%PDF-1.7\n1 0 obj <<>>'),
      ),
      isTrue,
    );
  });
}
