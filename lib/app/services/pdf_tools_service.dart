import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui';

import 'package:get/get.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'convert/image_pdf.dart';

/// Write-side PDF operations. Every operation produces NEW bytes; callers save
/// them as a new document so originals stay untouched.
class PdfToolsService extends GetxService {
  /// Merge several PDFs in order.
  Future<Uint8List> merge(List<String> paths) async {
    final inputs = [for (final p in paths) await File(p).readAsBytes()];
    return Isolate.run(() {
      final out = PdfDocument();
      out.pageSettings.margins.all = 0;
      for (final bytes in inputs) {
        final src = PdfDocument(inputBytes: bytes);
        for (var i = 0; i < src.pages.count; i++) {
          _copyPage(src.pages[i], out);
        }
        src.dispose();
      }
      final r = Uint8List.fromList(out.saveSync());
      out.dispose();
      return r;
    });
  }

  /// Extract the given 1-based pages into a new PDF.
  Future<Uint8List> extractPages(String path, List<int> pages) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      final src = PdfDocument(inputBytes: bytes);
      final out = PdfDocument();
      out.pageSettings.margins.all = 0;
      for (final n in pages) {
        if (n >= 1 && n <= src.pages.count) _copyPage(src.pages[n - 1], out);
      }
      final r = Uint8List.fromList(out.saveSync());
      out.dispose();
      src.dispose();
      return r;
    });
  }

  /// Split into chunks of [every] pages.
  Future<List<Uint8List>> split(String path, int every) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      final src = PdfDocument(inputBytes: bytes);
      final parts = <Uint8List>[];
      for (var start = 0; start < src.pages.count; start += every) {
        final out = PdfDocument();
        out.pageSettings.margins.all = 0;
        for (var i = start; i < start + every && i < src.pages.count; i++) {
          _copyPage(src.pages[i], out);
        }
        parts.add(Uint8List.fromList(out.saveSync()));
        out.dispose();
      }
      src.dispose();
      return parts;
    });
  }

  /// Re-saves with maximum stream compression. Results vary: image-heavy
  /// scans shrink little because embedded JPEGs are already compressed.
  Future<Uint8List> compress(String path) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      final doc = PdfDocument(inputBytes: bytes);
      doc.compressionLevel = PdfCompressionLevel.best;
      doc.fileStructure.incrementalUpdate = false;
      final r = Uint8List.fromList(doc.saveSync());
      doc.dispose();
      return r;
    });
  }

  /// One image per page, scaled to fit A4.
  Future<Uint8List> imagesToPdf(List<Uint8List> images) => Isolate.run(() {
    final doc = PdfDocument();
    doc.pageSettings.margins.all = 0;
    doc.pageSettings.size = PdfPageSize.a4;
    for (final img in images) {
      // Upright (the camera's EXIF rotation applied; PDF viewers ignore it).
      final upright = ImagePdf.prepare(img)?.$1 ?? img;
      final bmp = PdfBitmap(upright);
      final page = doc.pages.add();
      final ps = page.getClientSize();
      final scale = [
        ps.width / bmp.width,
        ps.height / bmp.height,
      ].reduce((a, b) => a < b ? a : b);
      final w = bmp.width * scale, h = bmp.height * scale;
      page.graphics.drawImage(
        bmp,
        Rect.fromLTWH((ps.width - w) / 2, (ps.height - h) / 2, w, h),
      );
    }
    final r = Uint8List.fromList(doc.saveSync());
    doc.dispose();
    return r;
  });

  /// Paginated plain-text PDF (used for OCR / translation / summary export).
  /// [fontBytes] must be a TrueType font covering the script (Urdu, Hindi…);
  /// [rtl] lays the text out right-to-left for Arabic-script languages.
  Future<Uint8List> textToPdf(
    String text, {
    String? title,
    Uint8List? fontBytes,
    bool rtl = false,
  }) => Isolate.run(() {
    final doc = PdfDocument();
    doc.pageSettings.margins.all = 48;
    final PdfFont body =
        fontBytes != null
            ? PdfTrueTypeFont(fontBytes, 11)
            : PdfStandardFont(PdfFontFamily.helvetica, 11);
    final PdfFont head =
        fontBytes != null
            ? PdfTrueTypeFont(fontBytes, 16, style: PdfFontStyle.bold)
            : PdfStandardFont(
              PdfFontFamily.helvetica,
              16,
              style: PdfFontStyle.bold,
            );
    final fmt = PdfStringFormat(
      textDirection: rtl ? PdfTextDirection.rightToLeft : PdfTextDirection.none,
      alignment: rtl ? PdfTextAlignment.right : PdfTextAlignment.left,
      paragraphIndent: 0,
    );
    final page = doc.pages.add();
    final width = page.getClientSize().width;
    var top = 0.0;
    if (title != null && title.isNotEmpty) {
      final res = PdfTextElement(
        text: title,
        font: head,
        format: fmt,
      ).draw(page: page, bounds: Rect.fromLTWH(0, 0, width, 0));
      top = res!.bounds.bottom + 14;
    }
    PdfTextElement(text: text, font: body, format: fmt).draw(
      page: page,
      bounds: Rect.fromLTWH(0, top, width, page.getClientSize().height - top),
      format: PdfLayoutFormat(layoutType: PdfLayoutType.paginate),
    );
    final r = Uint8List.fromList(doc.saveSync());
    doc.dispose();
    return r;
  });

  /// Stamps a PNG signature onto a page (1-based) at a relative position.
  Future<Uint8List> stampImage(
    String path,
    Uint8List png,
    int pageNo, {
    double relX = 0.6,
    double relY = 0.82,
    double relW = 0.3,
  }) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      final doc = PdfDocument(inputBytes: bytes);
      final page = doc.pages[pageNo - 1];
      final size = page.getClientSize();
      final bmp = PdfBitmap(png);
      final w = size.width * relW;
      final h = w * bmp.height / bmp.width;
      page.graphics.drawImage(
        bmp,
        Rect.fromLTWH(size.width * relX, size.height * relY, w, h),
      );
      final r = Uint8List.fromList(doc.saveSync());
      doc.dispose();
      return r;
    });
  }

  static void _copyPage(PdfPage srcPage, PdfDocument out) {
    final size = srcPage.size;
    final template = srcPage.createTemplate();
    final section = out.sections!.add();
    section.pageSettings.size = size;
    section.pageSettings.margins.all = 0;
    section.pageSettings.orientation =
        size.width > size.height
            ? PdfPageOrientation.landscape
            : PdfPageOrientation.portrait;
    final page = section.pages.add();
    page.graphics.drawPdfTemplate(template, Offset.zero, size);
  }
}
