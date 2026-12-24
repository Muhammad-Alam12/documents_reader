import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Pictures -> PDF that keep the picture: full resolution (JPEG and PNG
/// bytes are embedded as they are), the camera's rotation applied (EXIF
/// orientation, which PDF viewers ignore), nothing cropped, and each page
/// the shape of its picture (at the picture's own DPI when it says, else
/// at most A4's long side) or, with [pageSize], the picture fitted and
/// centred on that paper. Pages follow the order given. Pure Dart.
class ImagePdf {
  ImagePdf._();

  static Uint8List build(List<Uint8List> images, {Size? pageSize}) {
    final doc = PdfDocument();
    doc.pageSettings.margins.all = 0;
    var any = false;
    for (final raw in images) {
      final prepared = prepare(raw);
      if (prepared == null) continue;
      final (bytes, w, h, dpi) = prepared;
      any = true;
      double pw, ph;
      if (pageSize != null) {
        final land = w > h;
        pw = land ? pageSize.longestSide : pageSize.shortestSide;
        ph = land ? pageSize.shortestSide : pageSize.longestSide;
      } else {
        // Physical size from the DPI, else 96 dpi; very large pictures are
        // brought down to A4's long side (the resolution stays).
        final d = dpi ?? 96.0;
        pw = w * 72 / d;
        ph = h * 72 / d;
        const maxSide = 841.9;
        final long = pw > ph ? pw : ph;
        if (long > maxSide) {
          pw = pw * maxSide / long;
          ph = ph * maxSide / long;
        }
        if (pw < 36 || ph < 36) {
          final k = 36 / (pw < ph ? pw : ph);
          pw *= k;
          ph *= k;
        }
      }
      final sec = doc.sections!.add();
      sec.pageSettings.margins.all = 0;
      sec.pageSettings.size = Size(pw, ph);
      sec.pageSettings.orientation =
          pw > ph ? PdfPageOrientation.landscape : PdfPageOrientation.portrait;
      sec.pageSettings.size = Size(pw, ph);
      final page = sec.pages.add();
      final scale = [pw / w, ph / h].reduce((a, b) => a < b ? a : b);
      final dw = w * scale, dh = h * scale;
      page.graphics.drawImage(
        PdfBitmap(bytes),
        Rect.fromLTWH((pw - dw) / 2, (ph - dh) / 2, dw, dh),
      );
    }
    if (!any) {
      doc.dispose();
      throw const FormatException('This picture could not be read');
    }
    final out = Uint8List.fromList(doc.saveSync());
    doc.dispose();
    return out;
  }

  /// Drawable bytes, pixel size and DPI of a picture, upright.
  static (Uint8List, int, int, double?)? prepare(Uint8List raw) {
    final isJpeg = raw.length > 3 && raw[0] == 0xFF && raw[1] == 0xD8;
    final isPng = raw.length > 8 && raw[0] == 0x89 && raw[1] == 0x50;
    img.Image? im;
    try {
      im = img.decodeImage(raw);
    } catch (_) {
      im = null;
    }
    if (im == null) return null;
    final orientation =
        im.exif.imageIfd.hasOrientation
            ? (im.exif.imageIfd.orientation ?? 1)
            : 1;
    final dpi = _dpi(raw, isJpeg, isPng);
    if ((isJpeg || isPng) && orientation == 1) {
      return (raw, im.width, im.height, dpi);
    }
    final upright = img.bakeOrientation(im);
    final bytes =
        isPng || upright.hasAlpha
            ? img.encodePng(upright)
            : img.encodeJpg(upright, quality: 92);
    return (Uint8List.fromList(bytes), upright.width, upright.height, dpi);
  }

  static double? _dpi(Uint8List b, bool jpeg, bool png) {
    try {
      if (jpeg && b.length > 18 && b[2] == 0xFF && b[3] == 0xE0) {
        // JFIF: units 1 = dpi, 2 = dots per cm.
        final units = b[13];
        final x = b[14] << 8 | b[15];
        if (x > 1 && units == 1) return x.toDouble();
        if (x > 1 && units == 2) return x * 2.54;
      }
      if (png) {
        var i = 8;
        while (i + 12 < b.length) {
          final len =
              (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
          final type = String.fromCharCodes(b.sublist(i + 4, i + 8));
          if (type == 'pHYs' && len >= 9) {
            final ppu =
                (b[i + 8] << 24) |
                (b[i + 9] << 16) |
                (b[i + 10] << 8) |
                b[i + 11];
            if (b[i + 16] == 1 && ppu > 100) return ppu * 0.0254;
          }
          if (type == 'IDAT') break;
          i += 12 + len;
        }
      }
    } catch (_) {}
    return null;
  }
}
