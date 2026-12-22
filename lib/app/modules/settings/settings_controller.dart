import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/config/env.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/language.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/document_repository.dart';
import '../../data/repositories/translation_history_repository.dart';
import '../../services/ai_service.dart';
import '../../services/storage_service.dart';
import '../assistant/assistant_controller.dart';
import '../home/home_controller.dart';

class SettingsController extends GetxController {
  final s = Get.find<StorageService>();
  final _aiService = Get.find<AiService>();

  final theme = ThemeMode.system.obs;
  final name = ''.obs;
  final target = Language.all.first.obs;
  final askAi = true.obs;
  final keepHistory = true.obs;
  final ocrScript = 'latin'.obs;
  final model = ''.obs;
  final testing = false.obs;

  bool get configured => _aiService.isConfigured;
  String get connection =>
      Env.aiApiKey.isNotEmpty
          ? 'Direct (build-time key)'
          : (s.userApiKey.isNotEmpty
              ? 'Direct (your key)'
              : 'Not configured: add your API key');
  final keySet = false.obs;
  String get keyLabel =>
      Env.aiApiKey.isNotEmpty
          ? 'Set at build time'
          : (s.userApiKey.isEmpty
              ? 'Tap to add your key from console.groq.com/keys'
              : 'Saved (ending ${s.userApiKey.length > 4 ? s.userApiKey.substring(s.userApiKey.length - 4) : '****'})');

  Future<void> editApiKey() async {
    final k = await Ui.prompt(
      'Groq API key',
      hint: 'Paste key (leave empty to remove)',
      obscure: true,
    );
    if (k == null) return;
    s.userApiKey = k;
    keySet.toggle();
    _aiService.configChanged();
    if (k.isNotEmpty) await testAi();
  }

  @override
  void onInit() {
    theme.value = s.themeMode;
    name.value = s.userName;
    target.value = Language.byCode(s.targetLang);
    askAi.value = s.askBeforeAi;
    keepHistory.value = s.keepHistory;
    ocrScript.value = s.ocrScript == 'latin' ? 'latin' : 'all';
    model.value = _aiService.model;
    super.onInit();
  }

  void setTheme(ThemeMode m) {
    theme.value = m;
    s.themeMode = m;
    Get.changeThemeMode(m);
  }

  Future<void> editName() async {
    final n = await Ui.prompt(
      'Your name',
      initial: name.value,
      hint: 'Used for the greeting on Home',
      ok: 'Save',
    );
    if (n == null) return;
    name.value = n;
    s.userName = n;
    Get.find<HomeController>().userName.value = n;
  }

  void setTarget(Language l) {
    target.value = l;
    s.targetLang = l.code;
  }

  void setAskAi(bool v) {
    askAi.value = v;
    s.askBeforeAi = v;
  }

  void setKeepHistory(bool v) {
    keepHistory.value = v;
    s.keepHistory = v;
  }

  void setOcr(String v) {
    ocrScript.value = v;
    s.ocrScript = v;
  }

  Future<void> editModel() async {
    final m = await Ui.prompt(
      'AI model',
      initial: model.value,
      hint: 'e.g. ${Env.aiModel}',
    );
    if (m == null) return;
    s.modelOverride = m;
    model.value = _aiService.model;
    _aiService.configChanged();
  }

  Future<void> testAi() async {
    if (testing.value) return;
    testing.value = true;
    try {
      await _aiService.generate(
        contents: [AiTurn('user', 'Reply with the single word: OK')],
        // Reasoning models think before answering; that counts toward the
        // limit, so a tiny limit gives an empty answer.
        maxOutputTokens: 512,
      );
      Ui.toast('AI is working (${_aiService.model})', success: true);
    } on AiException catch (e) {
      Ui.toast(e.message, error: true);
    } catch (e) {
      Ui.toast('AI test failed: $e', error: true);
    } finally {
      testing.value = false;
    }
  }

  Future<void> clearAiHistory() async {
    if (!await Ui.confirm(
      'Delete chats and translations?',
      'Every document chat and saved translation on this device is deleted. '
          'This can\'t be undone.',
      ok: 'Delete history',
      destructive: true,
    )) {
      return;
    }
    await Get.find<ChatRepository>().clearAll();
    await Get.find<TranslationHistoryRepository>().clear();
    Get.find<AssistantController>().refreshConversations();
    Ui.toast('Chats and translation history deleted', success: true);
  }

  Future<void> clearAiCache() async {
    if (!await Ui.confirm(
      'Clear saved AI results?',
      'Saved summaries are removed. They are created again (using AI) '
          'the next time you ask for them.',
      ok: 'Clear results',
    )) {
      return;
    }
    await s.clearDir(s.aiCache);
    Get.find<HomeController>().refreshStorage();
    Ui.toast('Saved AI results cleared', success: true);
  }

  Future<void> clearReadingHistory() async {
    if (!await Ui.confirm(
      'Clear reading history?',
      'The Recently opened list is emptied. Your documents are not '
          'deleted.',
      ok: 'Clear history',
    )) {
      return;
    }
    await Get.find<DocumentRepository>().clearHistory();
    Ui.toast('Reading history cleared', success: true);
  }

  Future<void> clearCaches() async {
    await s.clearDir(s.textCache);
    await s.clearDir(s.thumbCache);
    Get.find<HomeController>().refreshStorage();
    Ui.toast('Text and thumbnail cache cleared', success: true);
  }
}
