import 'package:get/get.dart';

import '../../services/storage_service.dart';
import '../models/translation_record.dart';

/// Recent translations, newest first, stored as one JSON file on device.
/// Respects Settings → "Keep history".
class TranslationHistoryRepository extends GetxService {
  final _s = Get.find<StorageService>();
  static const _file = 'translations';
  static const maxEntries = 50;

  /// Texts longer than this are stored shortened (the full text can always
  /// be translated again from the document).
  static const maxStoredChars = 20000;

  final items = <TranslationRecord>[].obs;

  Future<TranslationHistoryRepository> init() async {
    final j = await _s.readJson(_s.history, _file);
    items.assignAll(
      (j?['items'] as List? ?? []).map(
        (e) => TranslationRecord.fromJson(Map<String, dynamic>.from(e)),
      ),
    );
    return this;
  }

  Future<void> add(TranslationRecord r) async {
    if (!_s.keepHistory) return;
    items
      ..removeWhere((x) => x.sourceText == r.sourceText && x.toCode == r.toCode)
      ..insert(0, r);
    if (items.length > maxEntries) items.removeRange(maxEntries, items.length);
    await _save();
  }

  Future<void> remove(String id) async {
    items.removeWhere((x) => x.id == id);
    await _save();
  }

  Future<void> clear() async {
    items.clear();
    await _s.deleteJson(_s.history, _file);
  }

  static String clip(String s) =>
      s.length <= maxStoredChars ? s : '${s.substring(0, maxStoredChars)}…';

  Future<void> _save() => _s.writeJson(_s.history, _file, {
    'items': items.map((x) => x.toJson()).toList(),
  });
}
