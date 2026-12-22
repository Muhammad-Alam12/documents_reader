import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import 'constants/app_constants.dart';
import '../data/repositories/chat_repository.dart';
import '../data/repositories/document_repository.dart';
import '../data/repositories/notes_repository.dart';
import '../data/repositories/translation_history_repository.dart';
import '../services/ads_service.dart';
import '../services/ai_consent_service.dart';
import '../services/document_chat_service.dart';
import '../services/document_parser_service.dart';
import '../services/document_scanner_service.dart';
import '../services/export_service.dart';
import '../services/file_manager_service.dart';
import '../services/doc_ai_service.dart';
import '../services/ai_service.dart';
import '../services/ocr_service.dart';
import '../services/pdf_reader_service.dart';
import '../services/pdf_tools_service.dart';
import '../services/permission_service.dart';
import '../services/storage_service.dart';
import '../services/translation_service.dart';
import '../services/incoming_files_service.dart';
import '../services/bill_scan_service.dart';
import '../services/converter_service.dart';

/// Registers app-wide services in dependency order.
class InitialBinding {
  /// [storageBox] names the preferences container; tests give each run its
  /// own so runs in one process never share state.
  static Future<void> init({
    http.Client? httpClient,
    String storageBox = AppConstants.storageBox,
  }) async {
    await Get.putAsync(
      () => StorageService(boxName: storageBox).init(),
      permanent: true,
    );
    // People updating from an older version already know the app: the
    // onboarding is for new installs only (their library index exists).
    final storage = Get.find<StorageService>();
    if (storage.read<bool>('onboardingDone') == null &&
        await storage.libraryIndex.exists()) {
      storage.onboardingDone = true;
    }
    Get.put(AdsService(client: httpClient).init(), permanent: true);
    Get.put(PermissionService(), permanent: true);
    Get.put(await DocumentRepository().init(), permanent: true);
    Get.put(ChatRepository(), permanent: true);
    // Document notes (v1.0.15): their own durable file; init never throws.
    Get.put(await NotesRepository().init(), permanent: true);
    Get.put(await TranslationHistoryRepository().init(), permanent: true);
    Get.put(FileManagerService(), permanent: true);
    Get.put(PdfReaderService(), permanent: true);
    Get.put(PdfToolsService(), permanent: true);
    Get.put(OcrService(), permanent: true);
    Get.put(DocumentParserService(), permanent: true);
    Get.put(DocumentScannerService(), permanent: true);
    Get.put(AiService(client: httpClient), permanent: true);
    Get.put(AiConsentService(), permanent: true);
    Get.put(TranslationService(client: httpClient), permanent: true);
    Get.put(DocAiService(), permanent: true);
    Get.put(DocumentChatService(), permanent: true);
    Get.put(ExportService(), permanent: true);
    Get.put(BillScanService(), permanent: true);
    Get.put(ConverterService(), permanent: true);
    Get.put(IncomingFilesService().init(), permanent: true);
    AdsService.to.introDone = storage.onboardingDone;
  }
}
