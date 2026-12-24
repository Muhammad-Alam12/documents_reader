import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

import 'convert_core.dart' show runInBackground;

/// One region the layout model found on a page, in PDF points from the
/// page's top-left.
class LBox {
  final String label;
  final double score;
  final Rect r;
  const LBox(this.label, this.score, this.r);

  bool get isTitle => label == 'doc_title' || label == 'paragraph_title';
  bool get isTable => label == 'table';

  /// Pictures cut from the rendered page (their words stay in the picture).
  bool get isFigure => const {
    'image',
    'chart',
    'seal',
    'header_image',
    'footer_image',
  }.contains(label);

  @override
  String toString() => '$label ${score.toStringAsFixed(2)} $r';
}

/// On-device document layout detection with PaddleOCR's PP-DocLayout-S
/// (Apache-2.0, 4.7 MB, PicoDet/GFL, 23 classes), run by ONNX Runtime.
/// Free and offline: no server and no API key.
///
/// Model: assets/models/pp_doclayout_s.onnx, the paddle2onnx export of
/// PaddlePaddle/PP-DocLayout-S (huggingface.co/stefanj0/PP-DocLayout-S-ONNX,
/// sha256 33688dbee1c23e34b81777e97cb428eb40f24b242c02b5f623484959e830aec8).
/// Inputs: image [1,3,480,480] float32 (bilinear resize without keeping
/// the ratio, /255, ImageNet mean/std), scale_factor [1,2] = [480/h, 480/w].
/// Outputs: [M,6] rows of class, score, x1, y1, x2, y2 in the original
/// image's pixels (NMS inside the graph), and the number of valid rows.
class LayoutModel {
  LayoutModel._();

  static const asset = 'assets/models/pp_doclayout_s.onnx';
  static const size = 480;
  static const labels = [
    'paragraph_title',
    'image',
    'text',
    'number',
    'abstract',
    'content',
    'figure_title',
    'formula',
    'table',
    'table_title',
    'reference',
    'doc_title',
    'footnote',
    'header',
    'algorithm',
    'footer',
    'seal',
    'chart_title',
    'chart',
    'formula_number',
    'header_image',
    'footer_image',
    'aside_text',
  ];

  /// Lowest score kept (the graph already drops < 0.3).
  static double minScore = 0.4;

  static OrtSession? _session;
  static Future<OrtSession?>? _loading;
  static bool _broken = false;

  /// False after the model failed to load (old device, missing ABI): the
  /// converter then works as before without it.
  static bool get available => !_broken;

  static Future<OrtSession?> _open() {
    if (_session != null) return Future.value(_session);
    return _loading ??= () async {
      try {
        _session = await OnnxRuntime().createSessionFromAsset(asset);
      } catch (e) {
        debugPrint('Layout model unavailable: $e');
        _broken = true;
      }
      return _session;
    }();
  }

  /// The 480x480 input tensor of a rendered page (CHW, normalised), with
  /// the page image's width and height. Pure Dart: runs in an isolate.
  static (Float32List, int, int) preprocess(Uint8List png) {
    final src = img.decodeImage(png);
    if (src == null) throw const FormatException('Bad page image');
    final rs = img.copyResize(
      src,
      width: size,
      height: size,
      // Area-averaged like PIL/OpenCV downscaling the model was tuned on.
      interpolation: img.Interpolation.average,
    );
    const mean = [0.485, 0.456, 0.406];
    const std = [0.229, 0.224, 0.225];
    final out = Float32List(3 * size * size);
    const plane = size * size;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final p = rs.getPixel(x, y);
        final i = y * size + x;
        // The page renderer leaves the paper transparent (alpha 0, RGB 0):
        // read it as white paper, not black, or the model sees a black page.
        final a = rs.hasAlpha ? p.a / p.maxChannelValue : 1.0;
        double ch(num v) => (v / p.maxChannelValue) * a + (1 - a);
        out[i] = (ch(p.r) - mean[0]) / std[0];
        out[plane + i] = (ch(p.g) - mean[1]) / std[1];
        out[2 * plane + i] = (ch(p.b) - mean[2]) / std[2];
      }
    }
    return (out, src.width, src.height);
  }

  /// Model rows -> boxes in PDF points (pure; used by tests too).
  static List<LBox> decode(
    List<double> flat,
    int count, {
    required int imageWidth,
    required int imageHeight,
    required double pageWidth,
    required double pageHeight,
  }) {
    final sx = pageWidth / imageWidth, sy = pageHeight / imageHeight;
    final out = <LBox>[];
    for (var i = 0; i < count && (i + 1) * 6 <= flat.length; i++) {
      final c = flat[i * 6].round(), s = flat[i * 6 + 1];
      if (c < 0 || c >= labels.length || s < minScore) continue;
      final r = Rect.fromLTRB(
        (flat[i * 6 + 2] * sx).clamp(0, pageWidth).toDouble(),
        (flat[i * 6 + 3] * sy).clamp(0, pageHeight).toDouble(),
        (flat[i * 6 + 4] * sx).clamp(0, pageWidth).toDouble(),
        (flat[i * 6 + 5] * sy).clamp(0, pageHeight).toDouble(),
      );
      if (r.width < 2 || r.height < 2) continue;
      out.add(LBox(labels[c], s, r));
    }
    return out;
  }

  /// The regions of one rendered page, or null when the model is not
  /// available or fails (the converter then uses its own rules only).
  static Future<List<LBox>?> detect(
    Uint8List png, {
    required double pageWidth,
    required double pageHeight,
  }) async {
    if (_broken) return null;
    final session = await _open();
    if (session == null) return null;
    OrtValue? image, scale;
    Map<String, OrtValue>? outs;
    try {
      final (tensor, w, h) = await runInBackground(preprocess, png);
      image = await OrtValue.fromList(tensor, [1, 3, size, size]);
      scale = await OrtValue.fromList(
        Float32List.fromList([size / h, size / w]),
        [1, 2],
      );
      final names = session.inputNames;
      outs = await session.run({
        names.isNotEmpty ? names[0] : 'image': image,
        names.length > 1 ? names[1] : 'scale_factor': scale,
      });
      final outNames = session.outputNames;
      final dets = outs[outNames[0]]!;
      final flat =
          (await dets.asFlattenedList())
              .map((e) => (e as num).toDouble())
              .toList();
      var count = flat.length ~/ 6;
      if (outNames.length > 1 && outs[outNames[1]] != null) {
        final n = await outs[outNames[1]]!.asFlattenedList();
        if (n.isNotEmpty) count = (n.first as num).toInt();
      }
      final boxes = decode(
        flat,
        count,
        imageWidth: w,
        imageHeight: h,
        pageWidth: pageWidth,
        pageHeight: pageHeight,
      );
      debugPrint(
        'Layout model: ${flat.length ~/ 6} raw, count $count, '
        '${boxes.length} kept (${boxes.map((b) => b.label).join(',')}) '
        'image ${w}x$h page ${pageWidth.round()}x${pageHeight.round()}',
      );
      return boxes;
    } catch (e) {
      debugPrint('Layout model failed on a page: $e');
      return null;
    } finally {
      await image?.dispose();
      await scale?.dispose();
      for (final v in outs?.values ?? const <OrtValue>[]) {
        await v.dispose();
      }
    }
  }
}
