import 'package:get/get.dart';

import '../modules/bill/bill_controller.dart';
import '../modules/bill/bill_view.dart';
import '../modules/chat/chat_view.dart';
import '../modules/converter/converter_controller.dart';
import '../modules/converter/converter_view.dart';
import '../modules/legal/legal_view.dart';
import '../modules/chat/chat_controller.dart';
import '../modules/documents/folder_view.dart';
import '../modules/reader/reader_controller.dart';
import '../modules/reader/reader_view.dart';
import '../modules/onboarding/onboarding_view.dart';
import '../modules/scanner/scan_editor_controller.dart';
import '../modules/scanner/scan_editor_view.dart';
import '../modules/shell/shell_binding.dart';
import '../modules/settings/ads_settings_view.dart';
import '../modules/shell/shell_view.dart';
import '../modules/splash/splash_view.dart';
import '../modules/summary/summary_controller.dart';
import '../modules/summary/summary_view.dart';
import '../modules/text_result/text_result_view.dart';
import '../modules/tools/tools_controller.dart';
import '../modules/tools/tools_view.dart';
import '../modules/translate/translate_controller.dart';
import '../modules/translate/translate_view.dart';
import '../modules/viewer/viewer_controller.dart';
import '../modules/viewer/viewer_view.dart';
import 'app_routes.dart';
import 'scoped_page.dart';

class AppPages {
  AppPages._();
  static final pages = [
    GetPage(
      name: Routes.splash,
      page: () => const SplashView(),
      transition: Transition.fadeIn,
    ),
    GetPage(
      name: Routes.onboarding,
      page: () => const OnboardingView(),
      transition: Transition.fadeIn,
    ),
    GetPage(
      name: Routes.shell,
      page: () => const ShellView(),
      binding: ShellBinding(),
    ),
    GetPage(
      name: Routes.reader,
      page:
          () => const ScopedPage<ReaderController>(
            create: ReaderController.new,
            view: ReaderView.new,
          ),
    ),
    GetPage(
      name: Routes.viewer,
      page:
          () => const ScopedPage<ViewerController>(
            create: ViewerController.new,
            view: ViewerView.new,
          ),
    ),
    GetPage(
      name: Routes.scanEditor,
      page:
          () => const ScopedPage<ScanEditorController>(
            create: ScanEditorController.new,
            view: ScanEditorView.new,
          ),
    ),
    GetPage(name: Routes.textResult, page: () => const TextResultView()),
    GetPage(
      name: Routes.translate,
      page:
          () => const ScopedPage<TranslateController>(
            create: TranslateController.new,
            view: TranslateView.new,
          ),
    ),
    GetPage(
      name: Routes.summary,
      page:
          () => const ScopedPage<SummaryController>(
            create: SummaryController.new,
            view: SummaryView.new,
          ),
    ),
    GetPage(
      name: Routes.chat,
      page:
          () => const ScopedPage<ChatController>(
            create: ChatController.new,
            view: ChatView.new,
          ),
    ),
    GetPage(
      name: Routes.tools,
      page:
          () => const ScopedPage<ToolsController>(
            create: ToolsController.new,
            view: ToolsView.new,
          ),
    ),
    GetPage(name: Routes.folder, page: () => const FolderView()),
    GetPage(name: Routes.adsSettings, page: () => const AdsSettingsView()),
    GetPage(
      name: Routes.billScan,
      page:
          () => const ScopedPage<BillController>(
            create: BillController.new,
            view: BillView.new,
          ),
    ),
    GetPage(
      name: Routes.converter,
      page:
          () => const ScopedPage<ConverterController>(
            create: ConverterController.new,
            view: ConverterView.new,
          ),
    ),
    GetPage(name: Routes.legal, page: () => const LegalView()),
  ];
}
