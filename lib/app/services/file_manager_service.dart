import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/ui_helpers.dart';
import '../data/models/document_model.dart';
import '../data/repositories/document_repository.dart';
import 'storage_service.dart';
import 'office/format_sniffer.dart';
import 'ads_service.dart';
import '../core/config/ads_config.dart';

class FileManagerService extends GetxService {
  final _s = Get.find<StorageService>();
  final _repo = Get.find<DocumentRepository>();
  static const _uuid = Uuid();

  /// Names the last [importFiles] call skipped as unsupported.
  List<String> lastSkipped = const [];

  /// One message for an import: what was added and what was skipped (two
  /// separate toasts used to replace each other).
  String? importSummary(int added) {
    final parts = <String>[
      if (added > 1) 'Imported $added files',
      if (added == 1 && lastSkipped.isNotEmpty) 'Imported 1 file',
      if (lastSkipped.isNotEmpty) 'Not supported: ${lastSkipped.join(', ')}',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Picks files with the system picker and copies them into the app library.
  /// The user's original files are never modified.
  Future<List<DocumentModel>> importFiles() async {
    // FileType.any is the most reliable picker on every Android vendor;
    // unsupported formats are filtered here instead of in the picker.
    // The picker leaves the app for a moment: no app-open ad on return.
    final res = await AdsService.external(
      () => FilePicker.pickFiles(type: FileType.any),
    );
    final out = <DocumentModel>[];
    final skipped = <String>[];
    // Several files: show how far the copy is.
    if (res.length > 1) {
      await Ui.withProgress('Importing…', (report) async {
        for (var i = 0; i < res.length; i++) {
          report(i, res.length, 'Importing ${i + 1} of ${res.length}…');
          await _importOne(res[i], out, skipped);
        }
        report(res.length, res.length);
      });
    } else {
      for (final f in res) {
        await _importOne(f, out, skipped);
      }
    }
    lastSkipped = skipped;
    // Importing several files counts as an action for full-screen ads; a
    // single file opens right away and counts as opening a document.
    if (out.length > 1) {
      AdsService.maybe?.interstitialAfter(AdPlacement.interstitialImport);
    }
    return out;
  }

  Future<void> _importOne(
    PlatformFile f,
    List<DocumentModel> out,
    List<String> skipped,
  ) async {
    {
      var name = f.name;
      final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
      if (!AppConstants.allExt.contains(ext)) {
        // No or unknown extension (Drive/WhatsApp names like "document"
        // or "IMG-1234"): look at the bytes.
        final real = await _sniff(f);
        if (real == null) {
          skipped.add(f.name);
          return;
        }
        name = '$name.$real';
      }
      if (f.path != null && await File(f.path!).exists()) {
        out.add(await addFile(File(f.path!), name: name));
        return;
      }
      // Android may hand back only a content:// URI: stream the bytes
      // straight into the permanent library (never via cache/temp).
      final dest = File(await _libraryPath(name));
      final sink = dest.openWrite();
      try {
        await sink.addStream(f.readAsByteStream());
        await sink.flush();
      } finally {
        await sink.close();
      }
      out.add(await _register(dest));
    }
  }

  /// Format of a picked file without a known extension, from its bytes.
  Future<String?> _sniff(PlatformFile f) async {
    try {
      final Uint8List bytes;
      if (f.path != null && await File(f.path!).exists()) {
        bytes = await File(f.path!).readAsBytes();
      } else {
        final b = BytesBuilder(copy: false);
        await for (final chunk in f.readAsByteStream()) {
          b.add(chunk);
        }
        bytes = b.takeBytes();
      }
      final real = FormatSniffer.detect(bytes);
      return real != null && AppConstants.allExt.contains(real) ? real : null;
    } catch (_) {
      return null;
    }
  }

  /// A file another app handed over ("Open with" / "Share to DocuAI"),
  /// already copied to the cache by the Android side. Names without a
  /// known extension get one from the bytes or the MIME type. The same
  /// file opened again is not added twice. Null when DocuAI can't read it.
  Future<DocumentModel?> importIncoming(
    String path,
    String name, {
    String? mime,
  }) async {
    final src = File(path);
    try {
      final bytes = await src.readAsBytes();
      var ext = p.extension(name).replaceFirst('.', '').toLowerCase();
      if (!AppConstants.allExt.contains(ext)) {
        final real = FormatSniffer.detect(bytes, mime: mime);
        if (real == null || !AppConstants.allExt.contains(real)) return null;
        name = '$name.$real';
        ext = real;
      }
      final same = await _sameInLibrary(safeName(name), bytes);
      if (same != null) return same;
      return await addBytes(bytes, name);
    } finally {
      try {
        await src.parent.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<DocumentModel?> _sameInLibrary(String name, Uint8List bytes) async {
    final base = p.basenameWithoutExtension(name);
    final ext = p.extension(name).toLowerCase();
    for (final d in _repo.docs) {
      if (d.sizeBytes != bytes.length) continue;
      final n = p.basenameWithoutExtension(d.name);
      if (p.extension(d.name).toLowerCase() != ext) continue;
      if (n != base &&
          !RegExp('^${RegExp.escape(base)} \\(\\d+\\)\$').hasMatch(n)) {
        continue;
      }
      final f = File(d.path);
      if (!await f.exists()) continue;
      final other = await f.readAsBytes();
      var equal = other.length == bytes.length;
      for (var i = 0; equal && i < other.length; i++) {
        if (other[i] != bytes[i]) equal = false;
      }
      if (equal) return d;
    }
    return null;
  }

  /// Copies [src] into the library and registers it. The source is left
  /// untouched (it may be the user's own file or a picker cache copy).
  Future<DocumentModel> addFile(
    File src, {
    String? name,
    String folder = '',
  }) async {
    final dest = await src.copy(
      await _libraryPath(name ?? p.basename(src.path)),
    );
    return _register(dest, folder: folder);
  }

  /// Characters Android/iOS file systems reject, plus path separators.
  static String safeName(String name) {
    final s = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
    return s.isEmpty ? 'Untitled' : s;
  }

  /// Saves generated output (scans, tool results, exports) directly into
  /// the permanent library folder and registers it in the document index.
  Future<DocumentModel> addBytes(
    List<int> bytes,
    String name, {
    String folder = '',
  }) async {
    final dest = File(await _libraryPath(name));
    await dest.writeAsBytes(bytes, flush: true);
    return _register(dest, folder: folder);
  }

  /// A free path for [name] inside the library.
  Future<String> _libraryPath(String name) =>
      _uniquePath(_s.library.path, safeName(name));

  Future<DocumentModel> _register(File file, {String folder = ''}) async {
    final stat = await file.stat();
    final doc = DocumentModel(
      id: _uuid.v4(),
      name: p.basename(file.path),
      path: file.path,
      ext: p.extension(file.path).replaceFirst('.', '').toLowerCase(),
      sizeBytes: stat.size,
      addedAt: DateTime.now(),
      modifiedAt: stat.modified,
      folder: folder,
    );
    await _repo.add(doc);
    return doc;
  }

  Future<String> _uniquePath(String dir, String name) async {
    final base = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    var candidate = p.join(dir, name);
    var i = 1;
    while (await File(candidate).exists()) {
      candidate = p.join(dir, '$base ($i)$ext');
      i++;
    }
    return candidate;
  }

  Future<void> rename(DocumentModel d, String newName) async {
    final ext = '.${d.ext}';
    newName = safeName(newName);
    final clean =
        newName.toLowerCase().endsWith(ext) ? newName : '$newName$ext';
    final dest = await _uniquePath(p.dirname(d.path), clean);
    await File(d.path).rename(dest);
    d
      ..path = dest
      ..name = p.basename(dest)
      ..modifiedAt = DateTime.now();
    await _repo.update(d);
  }

  Future<DocumentModel> duplicate(DocumentModel d, {String? folder}) =>
      addFile(File(d.path), name: d.name, folder: folder ?? d.folder);

  Future<void> move(DocumentModel d, String folder) async {
    d.folder = folder;
    await _repo.update(d);
  }

  Future<void> delete(DocumentModel d) async {
    final f = File(d.path);
    if (await f.exists()) await f.delete();
    for (final dir in [_s.textCache, _s.chats]) {
      await _s.deleteJson(dir, d.id);
    }
    // Thumbnails ("<id>_<page>.png") and AI results ("sum_<id>_…") are keyed
    // by prefix, so remove those too instead of leaving orphans behind.
    for (final dir in [_s.thumbCache, _s.aiCache]) {
      if (!await dir.exists()) continue;
      await for (final e in dir.list()) {
        final n = p.basename(e.path);
        if (n.startsWith('${d.id}_') || n.startsWith('sum_${d.id}_')) {
          await e.delete();
        }
      }
    }
    await _repo.remove(d.id);
  }

  Future<void> toggleFavorite(DocumentModel d) async {
    d.isFavorite = !d.isFavorite;
    await _repo.update(d);
  }

  Future<void> markOpened(DocumentModel d) async {
    if (!_s.keepHistory) return;
    d.lastOpenedAt = DateTime.now();
    await _repo.update(d);
  }

  /// Re-reads size/date after an in-place save (annotations, signature).
  Future<void> refreshStat(DocumentModel d) async {
    final st = await File(d.path).stat();
    d
      ..sizeBytes = st.size
      ..modifiedAt = st.modified;
    await _s.deleteJson(_s.textCache, d.id);
    await _repo.update(d);
  }

  Future<void> share(List<DocumentModel> docs) =>
      _share(ShareParams(files: docs.map((d) => XFile(d.path)).toList()));

  Future<void> shareFile(String path) =>
      _share(ShareParams(files: [XFile(path)]));

  Future<void> shareText(String text, {String? subject}) =>
      _share(ShareParams(text: text, subject: subject));

  /// Share sheet: maybe a full-screen ad first, and no app-open ad when the
  /// user comes back from the app they shared to.
  Future<void> _share(ShareParams params) async {
    final ads = AdsService.maybe;
    Future<void> run() =>
        AdsService.external(() => SharePlus.instance.share(params));
    if (ads == null) return run();
    await ads.maybeShowInterstitial(AdPlacement.interstitialShare, then: run);
  }

  /// False when no app can open the file (or the intent failed).
  Future<bool> openExternal(String path) async {
    try {
      final r = await AdsService.external(() => OpenFilex.open(path));
      return r.type == ResultType.done;
    } catch (_) {
      return false;
    }
  }

  Future<String> exportPath(String name) => _uniquePath(_s.exports.path, name);

  /// Overwrites a library document's file with [bytes] (e.g. a bill sheet
  /// edited again) and refreshes its size and date.
  Future<void> replaceBytes(DocumentModel d, List<int> bytes) async {
    await File(d.path).writeAsBytes(bytes, flush: true);
    await refreshStat(d);
  }

  static const _mimes = {
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx':
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'csv': 'text/csv',
    'txt': 'text/plain',
    'md': 'text/markdown',
    'html': 'text/html',
    'json': 'application/json',
    'xml': 'application/xml',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
    'zip': 'application/zip',
    'epub': 'application/epub+zip',
    'rtf': 'application/rtf',
  };

  static String mimeFor(String name) =>
      _mimes[p.extension(name).replaceFirst('.', '').toLowerCase()] ??
      'application/octet-stream';

  /// "Save to device": the system's save dialog (Downloads or any folder the
  /// user picks; no storage permission needed). The library copy stays.
  /// Returns false when the user cancelled.
  Future<bool> saveToDevice(String path, {String? name}) async {
    final fileName = name ?? p.basename(path);
    final bytes = await File(path).readAsBytes();
    final uri = await AdsService.external(
      () => FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeFor(fileName),
        dialogTitle: 'Save $fileName',
      ),
    );
    return uri != null;
  }
}
