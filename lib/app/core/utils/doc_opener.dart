import 'dart:io';

import 'package:get/get.dart';

import '../../data/repositories/document_repository.dart';
import 'ui_helpers.dart';

import '../../data/models/document_model.dart';
import '../../routes/app_routes.dart';
import '../../services/file_manager_service.dart';
import '../../services/ads_service.dart';
import '../../core/config/ads_config.dart';

/// Single place that decides which screen opens a document.
class DocOpener {
  DocOpener._();

  /// [fromOutside]: the file came from another app ("Open with" / share);
  /// it opens straight away, with no full-screen ad first.
  static Future<void> open(
    DocumentModel d, {
    int? page,
    bool fromOutside = false,
  }) async {
    if (!await File(d.path).exists()) {
      final repo = Get.find<DocumentRepository>();
      repo.missing.add(d.id);
      repo.docs.refresh(); // lists show the "missing" state
      final remove = await Ui.confirm(
        'File not found',
        '"${d.name}" is no longer on this device, so it can\'t be opened. '
            'Remove it from your library? Its chats and bookmarks are '
            'removed too.',
        ok: 'Remove from library',
        cancel: 'Keep',
        destructive: true,
      );
      if (remove) await repo.remove(d.id);
      return;
    }
    await Get.find<FileManagerService>().markOpened(d);
    // A full-screen ad may show first (by the frequency rules); the
    // document opens right after it, or at once when none is due.
    final ads = AdsService.maybe;
    Future<void> go() async {
      if (d.kind == DocKind.pdf) {
        await Get.toNamed(Routes.reader, arguments: {'id': d.id, 'page': page});
      } else {
        await Get.toNamed(Routes.viewer, arguments: {'id': d.id});
      }
    }

    if (ads == null || fromOutside) return go();
    await ads.maybeShowInterstitial(
      AdPlacement.interstitialOpenDocument,
      then: go,
    );
  }
}
