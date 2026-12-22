import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import '../../core/constants/app_constants.dart';

import '../../services/storage_service.dart';
import '../models/document_model.dart';

class DocumentRepository extends GetxService {
  final _s = Get.find<StorageService>();
  final docs = <DocumentModel>[].obs;
  final folders = <String>[].obs;

  /// Ids of documents whose file is not on disk (shown as "missing"; the
  /// entry is kept so the user decides, nothing is deleted automatically).
  final missing = <String>{}.obs;

  /// Loads the index from the durable JSON file (falling back to the
  /// GetStorage mirror for installs from before v1.0.4), then reconciles it
  /// with the Library folder:
  /// * a stored absolute path that no longer exists but whose file is in the
  ///   Library (the app container path can change) is re-pointed;
  /// * a file in the Library that no index entry knows (index lost) is
  ///   registered again, so imports are never orphaned;
  /// * an entry whose file is gone is flagged in [missing].
  Future<DocumentRepository> init() async {
    var raw = <dynamic>[];
    var rawFolders = <dynamic>[];
    var fromFile = false;
    try {
      if (await _s.libraryIndex.exists()) {
        final j = jsonDecode(await _s.libraryIndex.readAsString()) as Map;
        raw = (j['docs'] as List?) ?? [];
        rawFolders = (j['folders'] as List?) ?? [];
        fromFile = true;
      }
    } catch (e) {
      debugPrint('Library index unreadable, using backup: $e');
    }
    if (!fromFile) {
      raw = _s.read<List>('docs') ?? [];
      rawFolders = _s.read<List>('folders') ?? [];
    }
    final loaded = <DocumentModel>[];
    for (final e in raw) {
      try {
        loaded.add(DocumentModel.fromJson(Map<String, dynamic>.from(e)));
      } catch (err) {
        debugPrint('Skipping unreadable index entry: $err');
      }
    }
    docs.assignAll(loaded);
    folders.assignAll(rawFolders.whereType<String>());
    final changed = await _reconcile();
    if (changed || !fromFile) await _persist();
    return this;
  }

  Future<bool> _reconcile() async {
    var changed = false;
    final lib = _s.library.path;
    missing.clear();
    for (final d in docs) {
      if (await File(d.path).exists()) continue;
      final moved = p.join(lib, p.basename(d.path));
      if (await File(moved).exists()) {
        d.path = moved;
        changed = true;
      } else {
        missing.add(d.id);
      }
    }
    final known = docs.map((d) => p.normalize(d.path)).toSet();
    if (await _s.library.exists()) {
      await for (final e in _s.library.list()) {
        if (e is! File || known.contains(p.normalize(e.path))) continue;
        final name = p.basename(e.path);
        final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
        if (name.startsWith('.') || !AppConstants.allExt.contains(ext)) {
          continue;
        }
        final st = await e.stat();
        docs.add(
          DocumentModel(
            id: 'rec_${st.modified.microsecondsSinceEpoch}_${name.hashCode}',
            name: name,
            path: e.path,
            ext: ext,
            sizeBytes: st.size,
            addedAt: st.modified,
            modifiedAt: st.modified,
          ),
        );
        changed = true;
      }
    }
    if (changed) docs.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return changed;
  }

  bool isMissing(DocumentModel d) => missing.contains(d.id);

  Future<void> _pending = Future.value();

  /// Serialised, awaited, atomic write (temp file + rename) of the index.
  Future<void> _persist() {
    final data = {
      'version': 1,
      'docs': docs.map((d) => d.toJson()).toList(),
      'folders': folders.toList(),
    };
    final next = _pending.then((_) async {
      final f = _s.libraryIndex;
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename(f.path);
      // Mirror for older builds / quick reads; not relied on.
      await _s.write('docs', data['docs']);
      await _s.write('folders', data['folders']);
    });
    _pending = next.catchError((Object e) {
      debugPrint('Saving library index failed: $e');
    });
    return next;
  }

  DocumentModel? byId(String id) => docs.firstWhereOrNull((d) => d.id == id);

  Future<void> add(DocumentModel d) async {
    docs.insert(0, d);
    await _persist();
  }

  Future<void> update(DocumentModel d) async {
    final i = docs.indexWhere((x) => x.id == d.id);
    if (i >= 0) docs[i] = d;
    docs.refresh();
    await _persist();
  }

  Future<void> remove(String id) async {
    docs.removeWhere((d) => d.id == id);
    missing.remove(id);
    await _persist();
  }

  Future<void> addFolder(String name) async {
    if (name.isEmpty || folders.contains(name)) return;
    folders.add(name);
    await _persist();
  }

  Future<void> removeFolder(String name) async {
    folders.remove(name);
    for (final d in docs.where((d) => d.folder == name)) {
      d.folder = '';
    }
    docs.refresh();
    await _persist();
  }

  Future<void> renameFolder(String from, String to) async {
    final i = folders.indexOf(from);
    if (i < 0 || to.isEmpty) return;
    folders[i] = to;
    for (final d in docs.where((d) => d.folder == from)) {
      d.folder = to;
    }
    docs.refresh();
    await _persist();
  }

  List<DocumentModel> get recent {
    final l =
        docs.where((d) => d.lastOpenedAt != null).toList()
          ..sort((a, b) => b.lastOpenedAt!.compareTo(a.lastOpenedAt!));
    return l;
  }

  /// Newest additions first (imports, scans, converted files, bills),
  /// whether or not they were opened.
  List<DocumentModel> get recentlyAdded =>
      docs.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));

  List<DocumentModel> get favorites => docs.where((d) => d.isFavorite).toList();

  Future<void> clearHistory() async {
    for (final d in docs) {
      d.lastOpenedAt = null;
    }
    docs.refresh();
    await _persist();
  }
}
