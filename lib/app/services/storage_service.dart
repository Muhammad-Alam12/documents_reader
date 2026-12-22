import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/constants/app_constants.dart';

/// Key-value prefs + app directories. Everything stays on device.
class StorageService extends GetxService {
  StorageService({this.boxName = AppConstants.storageBox});

  /// GetStorage container (file `<documents>/<boxName>.gs`).
  final String boxName;
  late final GetStorage box;
  late final Directory root;
  late final Directory library; // imported copies (originals are never touched)
  late final Directory textCache;
  late final Directory thumbCache;
  late final Directory chats;
  late final Directory aiCache;
  late final Directory history; // translation history
  late final Directory exports;

  /// Durable document index (atomic JSON file next to the library). The
  /// GetStorage box only mirrors it: GetStorage's `write` returns before the
  /// data reaches disk, so a quick app close could lose fresh imports.
  late final File libraryIndex;

  Future<StorageService> init() async {
    await GetStorage.init(boxName);
    box = GetStorage(boxName);
    root = await getApplicationDocumentsDirectory();
    final support = await getApplicationSupportDirectory();
    library = await _dir(p.join(root.path, 'DocuAI', 'Library'));
    exports = await _dir(p.join(root.path, 'DocuAI', 'Exports'));
    libraryIndex = File(p.join(root.path, 'DocuAI', 'library.json'));
    textCache = await _dir(p.join(support.path, 'text'));
    thumbCache = await _dir(p.join(support.path, 'thumbs'));
    chats = await _dir(p.join(support.path, 'chats'));
    aiCache = await _dir(p.join(support.path, 'ai'));
    history = await _dir(p.join(support.path, 'history'));
    return this;
  }

  Future<Directory> _dir(String path) async =>
      Directory(path).create(recursive: true);

  // ---- prefs
  T? read<T>(String k) => box.read<T>(k);
  Future<void> write(String k, dynamic v) => box.write(k, v);

  ThemeMode get themeMode =>
      ThemeMode.values.byName(read<String>('theme') ?? 'system');
  set themeMode(ThemeMode m) => write('theme', m.name);
  String get userName => read<String>('userName') ?? '';
  set userName(String v) => write('userName', v);
  String get targetLang => read<String>('targetLang') ?? 'ur';
  set targetLang(String v) => write('targetLang', v);
  bool get askBeforeAi => read<bool>('askBeforeAi') ?? true;
  set askBeforeAi(bool v) => write('askBeforeAi', v);
  bool get keepHistory => read<bool>('keepHistory') ?? true;
  set keepHistory(bool v) => write('keepHistory', v);

  /// AI key the user typed in Settings (app-private storage, never logged).
  String get userApiKey => read<String>('groqApiKey') ?? '';
  set userApiKey(String v) => write('groqApiKey', v);
  String get modelOverride => read<String>('aiModel') ?? '';
  set modelOverride(String v) => write('aiModel', v);
  String get ocrScript => read<String>('ocrScript') ?? 'latin';
  set ocrScript(String v) => write('ocrScript', v);

  /// Set when the user finishes or skips the first-run onboarding.
  bool get onboardingDone => read<bool>('onboardingDone') ?? false;
  set onboardingDone(bool v) => write('onboardingDone', v);
  bool get gridView => read<bool>('grid') ?? false;
  set gridView(bool v) => write('grid', v);

  // ---- json files
  Future<Map<String, dynamic>?> readJson(Directory dir, String name) async {
    final f = File(p.join(dir.path, '$name.json'));
    if (!await f.exists()) return null;
    try {
      return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Atomic write: a crash mid-write leaves the previous file intact.
  Future<void> writeJson(
    Directory dir,
    String name,
    Map<String, dynamic> data,
  ) async {
    final f = File(p.join(dir.path, '$name.json'));
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(f.path);
  }

  Future<void> deleteJson(Directory dir, String name) async {
    final f = File(p.join(dir.path, '$name.json'));
    if (await f.exists()) await f.delete();
  }

  Future<void> clearDir(Directory d) async {
    if (await d.exists()) {
      await for (final e in d.list()) {
        await e.delete(recursive: true);
      }
    }
  }

  Future<int> dirSize(Directory d) async {
    var total = 0;
    if (!await d.exists()) return 0;
    await for (final e in d.list(recursive: true)) {
      if (e is File) total += await e.length();
    }
    return total;
  }
}
