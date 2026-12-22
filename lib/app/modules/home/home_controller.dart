import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/activity_item.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/document_repository.dart';
import '../../data/repositories/translation_history_repository.dart';
import '../../routes/app_routes.dart';
import '../../services/file_manager_service.dart';
import '../../services/ocr_service.dart';
import '../../services/storage_service.dart';
import '../shell/shell_controller.dart';
import '../../services/ads_service.dart';
import '../../core/config/ads_config.dart';

class HomeController extends GetxController {
  final repo = Get.find<DocumentRepository>();
  final _files = Get.find<FileManagerService>();
  final _s = Get.find<StorageService>();
  final _ocr = Get.find<OcrService>();
  final _chats = Get.find<ChatRepository>();
  final _translations = Get.find<TranslationHistoryRepository>();

  final query = ''.obs;
  final libraryBytes = 0.obs;
  final cacheBytes = 0.obs;
  final userName = ''.obs;
  final activity = <ActivityItem>[].obs;

  @override
  void onInit() {
    userName.value = _s.userName;
    // Debounced: a multi-file import or delete changes the list many times
    // and each refresh walks the cache folders on disk.
    _workers = [
      debounce(repo.docs, (_) {
        refreshStorage();
        refreshActivity();
      }, time: const Duration(milliseconds: 400)),
      ever(_translations.items, (_) => refreshActivity()),
      ever(_chats.revision, (_) => refreshActivity()),
    ];
    refreshStorage();
    refreshActivity();
    super.onInit();
  }

  /// Listeners on app-wide repositories, which outlive this controller.
  List<Worker> _workers = const [];

  @override
  void onClose() {
    for (final w in _workers) {
      w.dispose();
    }
    super.onClose();
  }

  /// Rebuilds the "Recent activity" feed from stored documents, chats and
  /// translations.
  Future<void> refreshActivity() async {
    final chats = await _chats.conversations();
    if (isClosed) return;
    activity.assignAll(
      ActivityItem.compose(
        docs: repo.docs,
        translations: _translations.items,
        chats: chats,
      ),
    );
  }

  void openActivity(ActivityItem a) {
    if (a.translationId != null) {
      Get.toNamed(Routes.translate, arguments: {'historyId': a.translationId});
      return;
    }
    final d = repo.byId(a.docId!);
    if (d == null) return;
    if (a.kind == ActivityKind.chatted) {
      Get.toNamed(Routes.chat, arguments: {'id': d.id});
    } else {
      DocOpener.open(d);
    }
  }

  Future<void> refreshStorage() async {
    if (isClosed) return;
    libraryBytes.value = repo.docs.fold(0, (a, d) => a + d.sizeBytes);
    var c = 0;
    for (final d in [_s.textCache, _s.thumbCache, _s.chats, _s.aiCache]) {
      c += await _s.dirSize(d);
    }
    if (!isClosed) cacheBytes.value = c;
  }

  bool _importing = false;
  Future<void> import() async {
    if (_importing) return; // the picker is already open
    _importing = true;
    try {
      final added = await _files.importFiles();
      final msg = _files.importSummary(added.length);
      if (msg != null) Ui.toast(msg, error: added.isEmpty);
      if (added.length == 1) DocOpener.open(added.first);
    } catch (e) {
      Ui.toast('Import failed: $e', error: true);
    } finally {
      _importing = false;
    }
  }

  void goScan() => Get.find<ShellController>().go(2);
  void goAssistant() => Get.find<ShellController>().go(3);
  void goDocs() => Get.find<ShellController>().go(1);

  bool _picking = false;
  Future<void> ocrImage() async {
    if (_picking) return;
    _picking = true;
    final List<XFile> imgs;
    try {
      imgs = await AdsService.external(() => ImagePicker().pickMultiImage());
    } catch (e) {
      Ui.toast('Could not open photos: $e', error: true);
      return;
    } finally {
      _picking = false;
    }
    if (imgs.isEmpty) return;
    if (!await _ocr.ready()) return;
    final text = await AdsService.to.maybeShowInterstitial(
      AdPlacement.interstitialOcr,
      then:
          () => Ui.busy(() async {
            final parts = <String>[];
            for (final i in imgs) {
              parts.add(await _ocr.recognizeFile(i.path));
            }
            return parts.join('\n\n');
          }, label: _ocr.busyLabel),
    );
    if (text == null) return; // the error was already shown
    if (text.trim().isEmpty) {
      Ui.toast('No text found in the image', error: true);
      return;
    }
    Get.toNamed(
      Routes.textResult,
      arguments: {'title': 'Extracted text', 'text': text, 'source': 'OCR'},
    );
  }
}
