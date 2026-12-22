import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/doc_opener.dart';
import '../core/utils/ui_helpers.dart';
import '../data/models/document_model.dart';
import 'ads_service.dart';
import 'file_manager_service.dart';

/// Files other apps hand to DocuAI: "Open with DocuAI" (ACTION_VIEW) and
/// "Share to DocuAI" (ACTION_SEND / SEND_MULTIPLE), from a file manager,
/// WhatsApp, Gmail, Drive… The Android side (MainActivity.kt) copies each
/// one to the cache; this service imports it into the library and opens it
/// once Home is on screen (after the splash and, on a first launch, the
/// onboarding). No app-open ad is shown for these launches.
class IncomingFilesService extends GetxService {
  static const _channel = MethodChannel('docuai/incoming');

  static IncomingFilesService? get maybe =>
      Get.isRegistered<IncomingFilesService>()
          ? Get.find<IncomingFilesService>()
          : null;

  bool _homeReady = false;
  bool _receiving = false;
  bool _draining = false;
  final _waiting = <Map<String, dynamic>>[];

  /// True while a received file is being copied, imported or waits for
  /// Home (the splash then skips its app-open ad).
  bool get busy => _receiving || _waiting.isNotEmpty || _draining;

  /// Asks the Android side for files received so far.
  Future<void> refresh() => _take();

  IncomingFilesService init() {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return this;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'filesReceived') {
        // The user is on their way to a document: no app-open ad now.
        AdsService.maybe?.suppressAppOpen(const Duration(seconds: 6));
        await _take();
      }
      return null;
    });
    unawaited(_take());
    return this;
  }

  /// When this process started: copies in cache/incoming older than this
  /// were made by an earlier run that ended before importing them.
  final DateTime _startedAt = DateTime.now();
  bool _recovered = false;
  bool _recovering = false;

  /// Copies handed over by MainActivity in this run (never "leftovers").
  final _seen = <String>{};

  /// Called by the shell once Home is on screen.
  void homeReady() {
    _homeReady = true;
    unawaited(_drain().then((_) => recoverLeftovers()));
  }

  /// Files another app handed over are copied to cache/incoming by
  /// MainActivity and imported only once Home is shown. When the app was
  /// closed or killed before that (during the splash, an app-open ad or the
  /// onboarding), the copy stayed in the cache and the file never reached
  /// the library: it "vanished". Such leftovers are imported on the next
  /// start (each copy is deleted once it is in the library).
  Future<int> recoverLeftovers() async {
    if (_recovered || _recovering || !_homeReady) return 0;
    _recovering = true;
    try {
      // Let MainActivity hand over what it has first; while a copy is still
      // being written, wait for the next hand-over instead.
      await _take();
      if (_receiving || _draining || _waiting.isNotEmpty) return 0;
      _recovered = true;
      final dir = Directory(
        p.join((await getTemporaryDirectory()).path, 'incoming'),
      );
      final found =
          (await leftoversIn(
            dir,
            before: _startedAt,
          )).where((f) => !_seen.contains(p.normalize(f.path))).toList();
      if (found.isEmpty) return 0;
      final files = Get.find<FileManagerService>();
      var added = 0;
      for (final f in found) {
        try {
          final d = await files.importIncoming(f.path, p.basename(f.path));
          if (d != null) added++;
        } catch (e) {
          debugPrint('Recovering ${p.basename(f.path)}: $e');
        }
      }
      if (added > 0) {
        Ui.toast(
          added == 1
              ? 'Added 1 file shared to DocuAI earlier'
              : 'Added $added files shared to DocuAI earlier',
        );
      }
      return added;
    } catch (e) {
      debugPrint('Incoming leftovers: $e');
      return 0;
    } finally {
      _recovering = false;
    }
  }

  /// Files under `[dir]/<copy>/` last written before [before] (copies from an
  /// earlier run; a copy being written right now is newer and left alone).
  static Future<List<File>> leftoversIn(
    Directory dir, {
    required DateTime before,
  }) async {
    if (!await dir.exists()) return const [];
    final out = <File>[];
    await for (final sub in dir.list()) {
      if (sub is! Directory) continue;
      await for (final e in sub.list()) {
        if (e is! File) continue;
        final st = await e.stat();
        if (st.size > 0 && st.modified.isBefore(before)) out.add(e);
      }
    }
    out.sort((a, b) => a.path.compareTo(b.path));
    return out;
  }

  Future<void> _take() async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('takePending');
      _receiving = r?['receiving'] == true;
      final list = (r?['files'] as List?)?.whereType<Map>().toList() ?? [];
      for (final m in list) {
        if (m['path'] is String) _seen.add(p.normalize(m['path'] as String));
      }
      if (list.isEmpty) return;
      AdsService.maybe?.suppressAppOpen(const Duration(seconds: 6));
      _waiting.addAll(list.map((m) => Map<String, dynamic>.from(m)));
      await _drain();
    } on MissingPluginException {
      // Not on Android (tests, iOS).
    } catch (e) {
      debugPrint('Incoming files: $e');
    }
  }

  Future<void> _drain() async {
    if (!_homeReady || _draining || _waiting.isEmpty) return;
    _draining = true;
    try {
      final batch = List.of(_waiting);
      _waiting.clear();
      final files = Get.find<FileManagerService>();
      final added = <DocumentModel>[];
      final failed = <String>[];
      for (final m in batch) {
        final name = '${m['name'] ?? 'Document'}';
        final path = m['path'] as String?;
        if (path == null) {
          failed.add(name);
          continue;
        }
        try {
          final d = await files.importIncoming(
            path,
            name,
            mime: m['mime'] as String?,
          );
          d == null ? failed.add(name) : added.add(d);
        } catch (e) {
          debugPrint('Incoming $name: $e');
          failed.add(name);
        }
      }
      if (failed.isNotEmpty) {
        Ui.toast(
          failed.length == 1
              ? 'Couldn\'t open ${failed.first}: this file type isn\'t supported'
              : 'Couldn\'t open ${failed.length} files (not supported)',
          error: true,
        );
      }
      if (added.length == 1) {
        await DocOpener.open(added.first, fromOutside: true);
      } else if (added.length > 1) {
        Ui.toast('Added ${added.length} files to Documents');
      }
    } finally {
      _draining = false;
      if (_waiting.isNotEmpty) {
        unawaited(_drain());
      } else if (!_recovered) {
        unawaited(recoverLeftovers());
      }
    }
  }
}
