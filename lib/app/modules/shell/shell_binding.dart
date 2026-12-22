import 'package:get/get.dart';

import '../assistant/assistant_controller.dart';
import '../documents/documents_controller.dart';
import '../home/home_controller.dart';
import '../scanner/scan_controller.dart';
import '../settings/settings_controller.dart';
import 'shell_controller.dart';

class ShellBinding extends Bindings {
  @override
  void dependencies() {
    Get.put(ShellController());
    Get.put(HomeController());
    Get.put(DocumentsController());
    Get.put(ScanController());
    Get.put(AssistantController());
    Get.put(SettingsController());
  }
}
