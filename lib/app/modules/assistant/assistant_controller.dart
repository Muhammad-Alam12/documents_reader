import 'package:get/get.dart';

import '../../data/models/document_model.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/document_repository.dart';
import '../../services/document_parser_service.dart';
import '../../services/ai_service.dart';
import '../shell/shell_controller.dart';

class AssistantController extends GetxController {
  final docsRepo = Get.find<DocumentRepository>();
  final _chats = Get.find<ChatRepository>();
  final _parser = Get.find<DocumentParserService>();
  final _aiService = Get.find<AiService>();

  /// Reactive: re-evaluated when the key/model changes in Settings.
  bool get configured {
    _aiService.configVersion.value;
    return _aiService.isConfigured;
  }

  final conversations = <MapEntry<DocumentModel, DateTime>>[].obs;

  final _workers = <Worker>[];

  @override
  void onReady() {
    refreshConversations();
    // Keep "Previous conversations" current when the tab is opened again or
    // documents are deleted/renamed elsewhere.
    _workers
      ..add(
        ever<int>(Get.find<ShellController>().index, (i) {
          if (i == 3) refreshConversations();
        }),
      )
      ..add(
        debounce(
          docsRepo.docs,
          (_) => refreshConversations(),
          time: const Duration(milliseconds: 300),
        ),
      );
    super.onReady();
  }

  @override
  void onClose() {
    for (final w in _workers) {
      w.dispose();
    }
    super.onClose();
  }

  Future<void> refreshConversations() async {
    final list = await _chats.conversations();
    conversations.assignAll(
      list
          .map((e) => MapEntry(docsRepo.byId(e.key), e.value))
          .where((e) => e.key != null)
          .map((e) => MapEntry(e.key!, e.value)),
    );
  }

  List<DocumentModel> get chatable =>
      docsRepo.docs.where(_parser.canExtract).toList();
}
