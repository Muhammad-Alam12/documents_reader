import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/utils/ui_helpers.dart';
import '../../routes/app_routes.dart';
import '../../services/document_scanner_service.dart';
import '../../services/ads_service.dart';
import '../../core/config/ads_config.dart';

class ScanController extends GetxController {
  final scanner = Get.find<DocumentScannerService>();

  /// True while the scanner / photo picker is open (ignores repeated taps).
  final busy = false.obs;

  Future<void> scan() => _run(scanner.scan);
  Future<void> gallery() => _run(scanner.pickFromGallery);

  Future<void> _run(Future<List<String>> Function() pick) async {
    if (busy.value) return;
    busy.value = true;
    try {
      final pages = await pick();
      if (pages.isNotEmpty) {
        await AdsService.to.maybeShowInterstitial(
          AdPlacement.interstitialScan,
          then: () => Get.toNamed(Routes.scanEditor, arguments: pages),
        );
      }
    } on PlatformException catch (e) {
      Ui.toast(e.message ?? 'Scanner unavailable on this device', error: true);
    } catch (e) {
      Ui.toast('Scanner error: $e', error: true);
    } finally {
      busy.value = false;
    }
  }
}
