import 'package:get/get.dart';

import '../../services/storage_service.dart';
import '../models/chat_message.dart';

/// One conversation per document, stored as a JSON file on device.
class ChatRepository extends GetxService {
  final _s = Get.find<StorageService>();

  /// Bumped whenever a conversation is saved or removed, so lists built
  /// from [conversations] know to reload.
  final revision = 0.obs;

  Future<List<ChatMessage>> load(String docId) async {
    final j = await _s.readJson(_s.chats, docId);
    return (j?['messages'] as List? ?? [])
        .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> save(String docId, List<ChatMessage> msgs) async {
    if (!_s.keepHistory) return;
    await _s.writeJson(_s.chats, docId, {
      'updatedAt': DateTime.now().toIso8601String(),
      'messages': msgs.where((m) => !m.isError).map((m) => m.toJson()).toList(),
    });
    revision.value++;
  }

  Future<void> clear(String docId) async {
    await _s.deleteJson(_s.chats, docId);
    revision.value++;
  }

  /// Doc ids that have a saved conversation, newest first.
  Future<List<MapEntry<String, DateTime>>> conversations() async {
    final out = <MapEntry<String, DateTime>>[];
    if (!await _s.chats.exists()) return out;
    await for (final f in _s.chats.list()) {
      final name = f.uri.pathSegments.last;
      if (!name.endsWith('.json')) continue;
      final id = name.replaceAll('.json', '');
      final j = await _s.readJson(_s.chats, id);
      final at = DateTime.tryParse('${j?['updatedAt']}') ?? DateTime(2000);
      out.add(MapEntry(id, at));
    }
    out.sort((a, b) => b.value.compareTo(a.value));
    return out;
  }

  Future<void> clearAll() async {
    await _s.clearDir(_s.chats);
    revision.value++;
  }
}
