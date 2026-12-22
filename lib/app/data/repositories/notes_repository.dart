import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../services/storage_service.dart';
import '../models/doc_note.dart';
import '../models/document_model.dart';

/// Durable store of the user's document notes: one JSON file
/// (`DocuAI/notes.json`, next to the library index), written atomically
/// (temp file + rename) and one write at a time, with a backup copy that is
/// read if the main file is ever damaged. Pure Dart, so it is unit tested
/// without Flutter bindings.
///
/// Notes are keyed by the document's library id. A document that comes
/// back under a new id (library index rebuilt, file re-imported) gets its
/// notes back through the file's content fingerprint, or, for documents
/// that are no longer in the library, through the file name.
class NotesStore {
  NotesStore(this.file);

  final File file;
  File get _backup => File('${file.path}.bak');
  File get _temp => File('${file.path}.tmp');

  final List<DocNote> _notes = [];
  List<DocNote> get all => List.unmodifiable(_notes);

  Future<void> _queue = Future.value();

  /// Reads the notes file (falls back to the backup, then nothing). Never
  /// throws: a damaged file must not stop the app from starting.
  Future<NotesStore> load() async {
    _notes.clear();
    for (final f in [file, _backup, _temp]) {
      final list = await _read(f);
      if (list != null) {
        _notes.addAll(list);
        break;
      }
    }
    return this;
  }

  static Future<List<DocNote>?> _read(File f) async {
    try {
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      final raw = j is Map ? j['notes'] : null;
      if (raw is! List) return null;
      return raw.map(DocNote.fromJson).whereType<DocNote>().toList();
    } catch (e) {
      debugPrint('Notes file ${f.path} unreadable: $e');
      return null;
    }
  }

  /// Notes of one document, by page then time.
  List<DocNote> forDoc(String docId) =>
      _notes.where((n) => n.docId == docId).toList()..sort(_order);

  static int _order(DocNote a, DocNote b) {
    final pa = a.page ?? 0, pb = b.page ?? 0;
    if (pa != pb) return pa.compareTo(pb);
    return a.createdAt.compareTo(b.createdAt);
  }

  /// Links the notes of a document that was just opened to it: notes with
  /// its id get its current fingerprint and name; notes saved under another
  /// id are adopted when their fingerprint matches, or (only for notes
  /// whose document is no longer in the library, see [isLive]) when their
  /// file name matches. Returns true when anything changed (and was saved).
  Future<bool> attach(
    String docId,
    String name, {
    String? fingerprint,
    bool Function(String docId)? isLive,
  }) async {
    var changed = false;
    for (final n in _notes) {
      if (n.docId == docId) {
        if ((fingerprint != null && n.fingerprint != fingerprint) ||
            n.docName != name) {
          n
            ..fingerprint = fingerprint ?? n.fingerprint
            ..docName = name;
          changed = true;
        }
        continue;
      }
      final orphan = isLive == null || !isLive(n.docId);
      final sameFile = fingerprint != null && n.fingerprint == fingerprint;
      final sameName =
          orphan &&
          name.isNotEmpty &&
          n.docName.toLowerCase() == name.toLowerCase();
      if ((sameFile && orphan) || sameName) {
        n
          ..docId = docId
          ..docName = name
          ..fingerprint = fingerprint ?? n.fingerprint;
        changed = true;
      }
    }
    if (changed) await save();
    return changed;
  }

  Future<DocNote> add({
    required String docId,
    required String docName,
    required String text,
    int? page,
    String? fingerprint,
  }) async {
    final n = DocNote(
      id: const Uuid().v4(),
      docId: docId,
      docName: docName,
      text: text.trim(),
      page: page,
      fingerprint: fingerprint,
    );
    _notes.add(n);
    await save();
    return n;
  }

  Future<bool> edit(String id, String text) async {
    final n = _notes.firstWhereOrNull((x) => x.id == id);
    if (n == null) return false;
    n
      ..text = text.trim()
      ..updatedAt = DateTime.now();
    await save();
    return true;
  }

  Future<bool> remove(String id) async {
    final before = _notes.length;
    _notes.removeWhere((x) => x.id == id);
    if (_notes.length == before) return false;
    await save();
    return true;
  }

  /// Writes the whole file; calls are serialised so an older snapshot can
  /// never overwrite a newer one.
  Future<void> save() {
    final data = jsonEncode({
      'version': 1,
      'notes': _notes.map((n) => n.toJson()).toList(),
    });
    final next = _queue.then((_) => _write(data));
    // Keep the queue alive after a failed write; the caller still sees it.
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _write(String data) async {
    await file.parent.create(recursive: true);
    await _temp.writeAsString(data, flush: true);
    await _temp.rename(file.path);
    try {
      await _backup.writeAsString(data, flush: true);
    } catch (e) {
      debugPrint('Notes backup not written: $e');
    }
  }

  /// Content fingerprint of a file: its size and a SHA-1 of the first and
  /// last 64 KB. Cheap for large files; null when the file can't be read.
  static Future<String?> fingerprintOf(String path) async {
    RandomAccessFile? raf;
    try {
      final f = File(path);
      raf = await f.open();
      final len = await raf.length();
      const chunk = 64 * 1024;
      final head = await raf.read(chunk);
      Uint8List tail = Uint8List(0);
      if (len > chunk) {
        await raf.setPosition(len > 2 * chunk ? len - chunk : chunk);
        tail = await raf.read(chunk);
      }
      final digest = sha1.convert([...utf8.encode('$len:'), ...head, ...tail]);
      return '$len-$digest';
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }
}

/// App-wide notes (registered in `InitialBinding`). Reactive: [revision]
/// changes after every add / edit / delete so open screens update at once.
class NotesRepository extends GetxService {
  NotesRepository({NotesStore? store}) : _store = store;

  NotesStore? _store;
  final revision = 0.obs;

  NotesStore get store => _store!;

  Future<NotesRepository> init() async {
    try {
      _store ??= NotesStore(
        File(
          p.join(Get.find<StorageService>().root.path, 'DocuAI', 'notes.json'),
        ),
      );
      await _store!.load();
    } catch (e) {
      // Never block start-up; an empty in-memory store still works and
      // the next write recreates the file.
      debugPrint('Notes could not be loaded: $e');
      _store ??= NotesStore(
        File(p.join(Directory.systemTemp.path, 'notes.json')),
      );
    }
    return this;
  }

  List<DocNote> forDoc(String docId) => store.forDoc(docId);

  /// Called when a document is opened: re-links its notes (see
  /// [NotesStore.attach]). Failures only log.
  Future<void> attach(
    DocumentModel doc, {
    bool Function(String docId)? isLive,
  }) async {
    try {
      final fp = await NotesStore.fingerprintOf(doc.path);
      if (await store.attach(
        doc.id,
        doc.name,
        fingerprint: fp,
        isLive: isLive,
      )) {
        revision.value++;
      }
    } catch (e) {
      debugPrint('Notes attach failed: $e');
    }
  }

  Future<DocNote> add(DocumentModel doc, String text, {int? page}) async {
    final n = await store.add(
      docId: doc.id,
      docName: doc.name,
      text: text,
      page: page,
      fingerprint: await NotesStore.fingerprintOf(doc.path),
    );
    revision.value++;
    return n;
  }

  Future<void> edit(String id, String text) async {
    if (await store.edit(id, text)) revision.value++;
  }

  Future<void> remove(String id) async {
    if (await store.remove(id)) revision.value++;
  }
}
