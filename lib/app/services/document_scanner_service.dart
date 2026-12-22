import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../core/utils/error_reporter.dart';
import 'permission_service.dart';
import 'ads_service.dart';

enum ScanFilter { original, enhance, grayscale, blackWhite }

/// Android: Google ML Kit Document Scanner (edge detection, perspective
/// correction, crop, rotate, cleanup) — runs on device via Play services.
/// iOS / fallback: camera capture via image_picker, then our own page editor.
class DocumentScannerService extends GetxService {
  final _perm = Get.find<PermissionService>();

  bool get hasSmartScanner => Platform.isAndroid;

  /// Returns JPEG paths for each scanned page.
  Future<List<String>> scan({int pageLimit = 30}) async {
    if (hasSmartScanner) {
      final scanner = DocumentScanner(
        options: DocumentScannerOptions(
          documentFormats: const {DocumentFormat.jpeg},
          mode: ScannerMode.full,
          pageLimit: pageLimit,
          isGalleryImport: true,
        ),
      );
      try {
        final res = await AdsService.external(scanner.scanDocument);
        return res.images ?? [];
      } on PlatformException catch (e, s) {
        // User backed out of the scanner: not an error.
        if ((e.message ?? '').toLowerCase().contains('cancel')) return [];
        // Google's scanner module is missing or still downloading (needs
        // Play services): log it and fall back to the plain camera below.
        ErrorReporter.report(e, s, silent: true);
      } finally {
        scanner.close();
      }
    }
    if (!await _perm.camera()) return [];
    final shot = await AdsService.external(
      () =>
          ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 92),
    );
    return shot == null ? [] : [shot.path];
  }

  Future<List<String>> pickFromGallery() async {
    final l = await AdsService.external(
      () => ImagePicker().pickMultiImage(imageQuality: 92),
    );
    return l.map((e) => e.path).toList();
  }

  /// The whole image, as a crop rectangle in 0..1 image coordinates.
  static const fullCrop = Rect.fromLTRB(0, 0, 1, 1);

  /// Applies rotation, crop ([crop] in 0..1 coordinates of the rotated
  /// image), filter, brightness (-100..100) and contrast (50..150 %) in a
  /// background isolate. Returns JPEG bytes.
  Future<Uint8List> process(
    String path, {
    ScanFilter filter = ScanFilter.original,
    double brightness = 0,
    double contrast = 100,
    int rotateQuarterTurns = 0,
    Rect crop = fullCrop,
  }) {
    return Isolate.run(() {
      var im = img.decodeImage(File(path).readAsBytesSync())!;
      im = img.bakeOrientation(im);
      if (rotateQuarterTurns % 4 != 0) {
        im = img.copyRotate(im, angle: 90 * (rotateQuarterTurns % 4));
      }
      if (crop != fullCrop) {
        final x = (crop.left * im.width).round();
        final y = (crop.top * im.height).round();
        im = img.copyCrop(
          im,
          x: x,
          y: y,
          width: ((crop.right * im.width).round() - x).clamp(1, im.width - x),
          height: ((crop.bottom * im.height).round() - y).clamp(
            1,
            im.height - y,
          ),
        );
      }
      if (brightness != 0 || contrast != 100) {
        im = img.adjustColor(
          im,
          brightness: 1 + brightness / 100,
          contrast: contrast / 100,
        );
      }
      switch (filter) {
        case ScanFilter.enhance:
          im = img.adjustColor(im, saturation: 1.25, contrast: 1.15);
        case ScanFilter.grayscale:
          im = img.grayscale(im);
        case ScanFilter.blackWhite:
          im = img.grayscale(im);
          im = img.luminanceThreshold(im, threshold: 0.55);
        case ScanFilter.original:
          break;
      }
      return Uint8List.fromList(img.encodeJpg(im, quality: 88));
    });
  }
}
