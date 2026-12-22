import 'package:get/get.dart';

import '../../services/ads_service.dart';
import '../../services/incoming_files_service.dart';

class ShellController extends GetxController {
  final index = 0.obs;
  void go(int i) => index.value = i;

  @override
  void onInit() {
    super.onInit();
    // Each tab has its own banner switch.
    ever<int>(index, (i) => AdsService.maybe?.shellTab.value = i);
    // After the current build: the banner host listens to it.
    Future.microtask(() => AdsService.maybe?.shellTab.value = index.value);
  }

  @override
  void onReady() {
    super.onReady();
    // Files from "Open with" / "Share to DocuAI" open once Home is shown.
    IncomingFilesService.maybe?.homeReady();
  }
}
