import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'ai_consent_service.dart';
import 'ai_service.dart';
import 'pdf_reader_service.dart';
import 'storage_service.dart';

/// Text recognition in two modes:
/// - 'latin': on-device Google ML Kit (English and other Latin-script
///   languages). Nothing leaves the phone.
/// - 'all': the AI vision model reads any language and script (Urdu,
///   Arabic, Hindi, Chinese…). Needs internet; the image is sent to the AI.
/// ML Kit's Chinese, Devanagari, Japanese and Korean models are not bundled
/// in the app, and it has no Arabic-script model, so those languages use
/// the AI mode.
class OcrService extends GetxService {
  final _s = Get.find<StorageService>();
  final _pdf = Get.find<PdfReaderService>();
  AiService get _ai => Get.find<AiService>();

  static const scripts = {
    'latin': 'English and other Latin-script languages (on device)',
    'all': 'All languages: Urdu, Arabic, Hindi, Chinese… (AI, online)',
  };

  /// Earlier builds stored a script name; anything but Latin now means AI.
  bool get usesAi => _s.ocrScript != 'latin';

  String get busyLabel =>
      usesAi ? 'Reading text with AI…' : 'Reading text on device…';

  /// Asks for consent before images leave the phone (AI mode only).
  /// Returns false when the user declines.
  Future<bool> ready() async =>
      !usesAi || await Get.find<AiConsentService>().ensure();

  Future<String> recognizeFile(String path) async {
    if (usesAi) return _aiRead(await File(path).readAsBytes());
    final r = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final res = await r.processImage(InputImage.fromFilePath(path));
      return _layout(res);
    } on PlatformException catch (e) {
      // On-device recognition failed on this phone: read it with AI instead,
      // after the usual consent prompt.
      await _fallbackToAi(e);
      return _aiRead(await File(path).readAsBytes());
    } finally {
      await _closeQuietly(r);
    }
  }

  /// Called when ML Kit fails natively. Asks for AI consent; if the user
  /// declines, throws a short, readable error instead of the native trace.
  Future<void> _fallbackToAi(PlatformException e) async {
    final ok = await Get.find<AiConsentService>().ensure();
    if (!ok) {
      throw const OcrException(
        'On-device text recognition is not working on this phone. '
        'Allow AI text recognition, or choose All languages in Settings.',
      );
    }
  }

  Future<void> _closeQuietly(TextRecognizer r) async {
    try {
      await r.close();
    } on PlatformException catch (e) {
      Get.log('Text recognizer close failed: ${e.code}');
    }
  }

  Future<String> recognizeBytes(Uint8List png) async {
    if (usesAi) return _aiRead(png);
    final tmp = File(
      p.join(
        Directory.systemTemp.path,
        'ocr_${DateTime.now().microsecondsSinceEpoch}.png',
      ),
    );
    await tmp.writeAsBytes(png);
    try {
      return await recognizeFile(tmp.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  /// OCR every page of a (scanned) PDF. [onProgress] gets (done, total).
  Future<List<String>> recognizePdf(
    String path,
    int pageCount, {
    void Function(int, int)? onProgress,
    bool Function()? cancelled,
  }) async {
    final bytes = await File(path).readAsBytes();
    final out = <String>[];
    if (usesAi) {
      for (var i = 0; i < pageCount; i++) {
        if (cancelled?.call() ?? false) break;
        await for (final png in _pdf.rasterPng(bytes, pages: [i], dpi: 150)) {
          out.add(await _aiRead(png));
        }
        onProgress?.call(i + 1, pageCount);
      }
      return out;
    }
    final r = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      for (var i = 0; i < pageCount; i++) {
        if (cancelled?.call() ?? false) break;
        await for (final png in _pdf.rasterPng(bytes, pages: [i], dpi: 200)) {
          final tmp = File(p.join(Directory.systemTemp.path, 'ocrp_$i.png'));
          await tmp.writeAsBytes(png);
          try {
            final res = await r.processImage(InputImage.fromFilePath(tmp.path));
            out.add(_layout(res));
          } on PlatformException catch (e) {
            await _fallbackToAi(e);
            out.add(await _aiRead(png));
          } finally {
            if (await tmp.exists()) await tmp.delete();
          }
        }
        onProgress?.call(i + 1, pageCount);
      }
    } finally {
      await _closeQuietly(r);
    }
    return out;
  }

  /// Shrinks the image (long side at most 1600 px, JPEG) so the upload is
  /// small and fast, then asks the AI vision model for its text.
  Future<String> _aiRead(Uint8List bytes) async {
    final jpg = await Isolate.run(() => _shrink(bytes));
    if (jpg == null) {
      throw AiException(
        'This image format cannot be read. Use a JPG or PNG image.',
        retryable: false,
      );
    }
    return (await _ai.readImageText(jpg)).trim();
  }

  static Uint8List? _shrink(Uint8List bytes) {
    final im = img.decodeImage(bytes);
    if (im == null) return null;
    const maxSide = 1600;
    final big = im.width > im.height ? im.width : im.height;
    final out =
        big > maxSide
            ? img.copyResize(
              im,
              width: im.width >= im.height ? maxSide : null,
              height: im.height > im.width ? maxSide : null,
              interpolation: img.Interpolation.average,
            )
            : im;
    return img.encodeJpg(out, quality: 85);
  }

  /// Reading order: blocks top-to-bottom, then left-to-right; lines kept,
  /// blank line between blocks to preserve paragraphs.
  String _layout(RecognizedText res) {
    final blocks = [...res.blocks]..sort((a, b) {
      final dy = a.boundingBox.top - b.boundingBox.top;
      if (dy.abs() > 12) return dy.sign.toInt();
      return (a.boundingBox.left - b.boundingBox.left).sign.toInt();
    });
    return blocks
        .map((b) => b.lines.map((l) => l.text).join('\n'))
        .join('\n\n')
        .trim();
  }
}

class OcrException implements Exception {
  const OcrException(this.message);
  final String message;
  @override
  String toString() => message;
}
