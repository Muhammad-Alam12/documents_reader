import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:get/get.dart';

import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../routes/app_routes.dart';
import '../../services/document_scanner_service.dart';
import '../../services/file_manager_service.dart';
import '../../services/ocr_service.dart';
import '../../services/pdf_tools_service.dart';
import 'crop_view.dart';
import '../../services/ads_service.dart';
import '../../core/config/ads_config.dart';

class ScanPage {
  final String src;
  ScanFilter filter = ScanFilter.original;
  double brightness = 0;
  double contrast = 100;
  int turns = 0;

  /// Kept area in 0..1 coordinates of the rotated image.
  Rect crop = DocumentScannerService.fullCrop;
  Uint8List? processed;
  ScanPage(this.src);
}

class ScanEditorController extends GetxController {
  final _scanner = Get.find<DocumentScannerService>();
  final _tools = Get.find<PdfToolsService>();
  final _files = Get.find<FileManagerService>();
  final _ocr = Get.find<OcrService>();

  final pages = <ScanPage>[].obs;
  final current = 0.obs;
  final working = false.obs;

  @override
  void onInit() {
    final a = Get.arguments;
    if (a is List) pages.assignAll(a.whereType<String>().map(ScanPage.new));
    super.onInit();
  }

  bool _saving = false;

  ScanPage get page => pages[current.value];

  Future<void> apply({
    ScanFilter? filter,
    double? brightness,
    double? contrast,
    int? rotate,
    Rect? crop,
  }) async {
    if (pages.isEmpty) return;
    final p = page;
    if (filter != null) p.filter = filter;
    if (brightness != null) p.brightness = brightness;
    if (contrast != null) p.contrast = contrast;
    if (crop != null) p.crop = crop;
    if (rotate != null) {
      p.turns = (p.turns + rotate) % 4;
      // Keep the same area of the page selected after a quarter turn.
      for (var i = 0; i < rotate % 4; i++) {
        p.crop = rotateCropClockwise(p.crop);
      }
    }
    working.value = true;
    try {
      p.processed = await _scanner.process(
        p.src,
        filter: p.filter,
        brightness: p.brightness,
        contrast: p.contrast,
        rotateQuarterTurns: p.turns,
        crop: p.crop,
      );
      pages.refresh();
    } catch (e) {
      Ui.toast('Could not process this image: $e', error: true);
    } finally {
      working.value = false;
    }
  }

  /// [r] after the image under it turns 90° clockwise.
  static Rect rotateCropClockwise(Rect r) =>
      Rect.fromLTRB(1 - r.bottom, r.left, 1 - r.top, r.right);

  /// Opens the crop screen on the current page (rotated, unfiltered).
  Future<void> cropPage() async {
    if (pages.isEmpty || working.value) return;
    final p = page;
    final preview = await Ui.busy(
      () => _scanner.process(p.src, rotateQuarterTurns: p.turns),
      label: 'Preparing page…',
    );
    if (preview == null) return;
    final r = await Get.to<Rect>(
      () => CropView(image: preview, initial: p.crop),
      fullscreenDialog: true,
    );
    if (r != null) await apply(crop: r);
  }

  /// [newI] is already adjusted for the removed item (onReorderItem).
  void reorderItem(int oldI, int newI) {
    final p = pages.removeAt(oldI);
    pages.insert(newI, p);
    current.value = newI;
  }

  /// Deletes page [i] at once and offers Undo (no confirmation dialog:
  /// the action is reversible until the toast goes away).
  void remove(int i) {
    if (pages.length == 1) {
      Ui.toast('A scan needs at least one page');
      return;
    }
    final removed = pages.removeAt(i);
    current.value = current.value.clamp(0, pages.length - 1);
    Ui.toast(
      'Page ${i + 1} deleted',
      actionLabel: 'Undo',
      duration: const Duration(seconds: 5),
      onAction: () {
        pages.insert(i.clamp(0, pages.length), removed);
        current.value = i.clamp(0, pages.length - 1);
      },
    );
  }

  void deleteCurrent() => remove(current.value);

  bool _adding = false;
  Future<void> addMore() async {
    if (_adding) return;
    _adding = true;
    try {
      final more = await _scanner.scan();
      pages.addAll(more.map(ScanPage.new));
      if (more.isNotEmpty) current.value = pages.length - 1;
    } catch (e) {
      Ui.toast('Scanner error: $e', error: true);
    } finally {
      _adding = false;
    }
  }

  Future<Uint8List> _bytes(ScanPage p) async =>
      p.processed ?? await File(p.src).readAsBytes();

  String get _defaultName {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'Scan ${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}.${two(n.minute)}';
  }

  Future<void> savePdf() async {
    if (_saving || pages.isEmpty) return;
    _saving = true;
    try {
      await _savePdf();
    } finally {
      _saving = false;
    }
  }

  Future<void> _savePdf() async {
    final name = await Ui.prompt(
      'Save as PDF',
      initial: _defaultName,
      ok: 'Save PDF',
      validate: (v) => v.isEmpty ? 'Enter a name' : null,
    );
    if (name == null || name.isEmpty) return;
    final doc = await Ui.busy(() async {
      final imgs = [for (final p in pages) await _bytes(p)];
      final pdf = await _tools.imagesToPdf(imgs);
      return _files.addBytes(pdf, '$name.pdf');
    }, label: 'Creating PDF…');
    if (doc != null) {
      Ui.back();
      // Opening the new PDF shows the "open a document" ad when one is due.
      DocOpener.open(doc);
    }
  }

  Future<void> saveImages() async {
    if (_saving || pages.isEmpty) return;
    _saving = true;
    try {
      final name = await Ui.prompt(
        'Name the images',
        initial: _defaultName,
        ok: 'Save images',
        validate: (v) => v.isEmpty ? 'Enter a name' : null,
      );
      if (name == null || name.isEmpty) return;
      final ok = await Ui.busy(() async {
        for (var i = 0; i < pages.length; i++) {
          await _files.addBytes(
            await _bytes(pages[i]),
            pages.length == 1 ? '$name.jpg' : '$name - ${i + 1}.jpg',
          );
        }
        return true;
      }, label: 'Saving images…');
      // Only report success (and leave the editor) when it really worked.
      if (ok != true) return;
      AdsService.to.interstitialAfter(AdPlacement.interstitialScan);
      Ui.toast(
        'Saved ${pages.length} image${pages.length == 1 ? '' : 's'} to Documents',
        success: true,
      );
      Ui.back();
    } finally {
      _saving = false;
    }
  }

  Future<void> extractText() async {
    if (pages.isEmpty) return;
    if (!await _ocr.ready()) return;
    final text = await Ui.busy(() async {
      final out = <String>[];
      for (var i = 0; i < pages.length; i++) {
        final t = await _ocr.recognizeBytes(await _bytes(pages[i]));
        out.add(pages.length > 1 ? '[Page ${i + 1}]\n$t' : t);
      }
      return out.join('\n\n');
    }, label: _ocr.busyLabel);
    if (text == null) return; // error already shown
    if (text.replaceAll(RegExp(r'\[Page \d+\]'), '').trim().isEmpty) {
      Ui.toast('No text found', error: true);
      return;
    }
    Get.toNamed(
      Routes.textResult,
      arguments: {'title': _defaultName, 'text': text, 'source': 'OCR'},
    );
  }
}
