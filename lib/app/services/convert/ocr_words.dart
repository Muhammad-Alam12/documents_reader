import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import 'pdf_layout.dart';

/// Words of a scanned page read on the device with Google ML Kit (free,
/// offline, Latin script), as PDF words in points so the PDF -> Word
/// layout (and the layout model's zones) can rebuild the page as editable
/// text instead of a picture.
class OcrWords {
  OcrWords._();

  /// Null when OCR is not available or finds no text.
  static Future<PPage?> read(
    Uint8List png,
    PPage page, {
    required int imageWidth,
  }) async {
    final scale = page.width / imageWidth; // points per pixel
    final dir = await getTemporaryDirectory();
    final f = File(
      '${dir.path}/docuai_ocr_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      await f.writeAsBytes(png, flush: true);
      final res = await rec.processImage(InputImage.fromFilePath(f.path));
      final words = <PWord>[];
      for (final block in res.blocks) {
        for (final line in block.lines) {
          final lh = line.boundingBox.height * scale;
          // Cap height + descenders ~ 0.95 of the font size for Latin text.
          final size = (lh / 0.95).clamp(5.0, 72.0);
          final angle = (line.angle ?? 0).abs();
          for (final e in line.elements) {
            final b = e.boundingBox;
            if (e.text.trim().isEmpty) continue;
            words.add(
              PWord(
                e.text,
                Rect.fromLTRB(
                  b.left * scale,
                  b.top * scale,
                  b.right * scale,
                  b.bottom * scale,
                ),
                font: 'Calibri',
                size: (size * 2).round() / 2,
                rotated: angle > 20,
              ),
            );
          }
        }
      }
      if (words.isEmpty) return null;
      return PPage(page.width, page.height, words);
    } catch (e) {
      debugPrint('On-device OCR failed: $e');
      return null;
    } finally {
      await rec.close();
      if (await f.exists()) await f.delete();
    }
  }
}
