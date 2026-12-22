import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/utils/ui_helpers.dart';

/// Asks only when a feature needs it. File access uses the system picker
/// (Storage Access Framework), so no broad storage permission is requested.
class PermissionService extends GetxService {
  Future<bool> camera() =>
      _ask(Permission.camera, 'Camera access is needed to scan documents.');

  Future<bool> _ask(Permission perm, String why) async {
    var s = await perm.status;
    if (s.isGranted || s.isLimited) return true;
    s = await perm.request();
    if (s.isGranted || s.isLimited) return true;
    if (s.isPermanentlyDenied) {
      final go = await Ui.confirm(
        'Permission needed',
        '$why It was turned off for DocuAI. You can allow it in the system '
            'settings.',
        ok: 'Open settings',
      );
      if (go) await openAppSettings();
    } else {
      Ui.toast(why, error: true);
    }
    return false;
  }
}
