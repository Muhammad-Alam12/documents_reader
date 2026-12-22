import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../services/document_scanner_service.dart';

/// Full-screen crop editor: drag a corner to resize the kept area, drag
/// inside it to move it. Pops with the area in 0..1 image coordinates, or
/// nothing when cancelled.
class CropView extends StatefulWidget {
  const CropView({super.key, required this.image, required this.initial});

  final Uint8List image;
  final Rect initial;

  /// Smallest side of the kept area, as a fraction of the image side.
  static const minSide = 0.1;

  @override
  State<CropView> createState() => _CropViewState();
}

enum _Grip { topLeft, topRight, bottomLeft, bottomRight, move }

class _CropViewState extends State<CropView> {
  late Rect _crop = widget.initial;
  ui.Image? _decoded;
  _Grip? _grip;

  /// Touch radius around a corner handle, in logical pixels.
  static const _handleReach = 36.0;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    final im = await decodeImageFromList(widget.image);
    if (mounted) {
      setState(() => _decoded = im);
    } else {
      im.dispose();
    }
  }

  @override
  void dispose() {
    _decoded?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Crop page'),
        actions: [
          TextButton(
            onPressed:
                _crop == DocumentScannerService.fullCrop
                    ? null
                    : () =>
                        setState(() => _crop = DocumentScannerService.fullCrop),
            child: const Text('Reset'),
          ),
          const SizedBox(width: AppSpace.xs),
          Padding(
            padding: const EdgeInsets.only(right: AppSpace.s),
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Ui.back(_crop),
              child: const Text('Apply'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child:
              _decoded == null
                  ? const Center(child: CircularProgressIndicator())
                  : LayoutBuilder(
                    builder: (context, box) {
                      final image = _imageRect(box.biggest);
                      return Stack(
                        children: [
                          Positioned.fromRect(
                            rect: image,
                            child: RawImage(image: _decoded, fit: BoxFit.fill),
                          ),
                          Positioned.fill(
                            child: GestureDetector(
                              key: const ValueKey('crop-area'),
                              onPanStart:
                                  (d) =>
                                      _grip = _gripAt(d.localPosition, image),
                              onPanUpdate: (d) => _drag(d.delta, image),
                              onPanEnd: (_) => _grip = null,
                              child: CustomPaint(
                                painter: _CropPainter(
                                  image: image,
                                  crop: _toLocal(_crop, image),
                                  color: cs.primary,
                                  scrim: context.tokens.scrim,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
        ),
      ),
    );
  }

  /// Where the image sits when fitted (contain) into [area].
  Rect _imageRect(Size area) {
    final src = Size(_decoded!.width.toDouble(), _decoded!.height.toDouble());
    final fitted = applyBoxFit(BoxFit.contain, src, area).destination;
    return Alignment.center.inscribe(fitted, Offset.zero & area);
  }

  Rect _toLocal(Rect r, Rect image) => Rect.fromLTRB(
    image.left + r.left * image.width,
    image.top + r.top * image.height,
    image.left + r.right * image.width,
    image.top + r.bottom * image.height,
  );

  _Grip? _gripAt(Offset p, Rect image) {
    final c = _toLocal(_crop, image);
    final corners = {
      _Grip.topLeft: c.topLeft,
      _Grip.topRight: c.topRight,
      _Grip.bottomLeft: c.bottomLeft,
      _Grip.bottomRight: c.bottomRight,
    };
    for (final e in corners.entries) {
      if ((e.value - p).distance <= _handleReach) return e.key;
    }
    return c.contains(p) ? _Grip.move : null;
  }

  void _drag(Offset delta, Rect image) {
    final grip = _grip;
    if (grip == null) return;
    final dx = delta.dx / image.width;
    final dy = delta.dy / image.height;
    final c = _crop;
    const m = CropView.minSide;
    final next = switch (grip) {
      _Grip.move => c.shift(
        Offset(dx.clamp(-c.left, 1 - c.right), dy.clamp(-c.top, 1 - c.bottom)),
      ),
      _Grip.topLeft => Rect.fromLTRB(
        (c.left + dx).clamp(0, c.right - m),
        (c.top + dy).clamp(0, c.bottom - m),
        c.right,
        c.bottom,
      ),
      _Grip.topRight => Rect.fromLTRB(
        c.left,
        (c.top + dy).clamp(0, c.bottom - m),
        (c.right + dx).clamp(c.left + m, 1),
        c.bottom,
      ),
      _Grip.bottomLeft => Rect.fromLTRB(
        (c.left + dx).clamp(0, c.right - m),
        c.top,
        c.right,
        (c.bottom + dy).clamp(c.top + m, 1),
      ),
      _Grip.bottomRight => Rect.fromLTRB(
        c.left,
        c.top,
        (c.right + dx).clamp(c.left + m, 1),
        (c.bottom + dy).clamp(c.top + m, 1),
      ),
    };
    setState(() => _crop = next);
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter({
    required this.image,
    required this.crop,
    required this.color,
    required this.scrim,
  });

  final Rect image;
  final Rect crop;
  final Color color;
  final Color scrim;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(image),
        Path()..addRect(crop),
      ),
      Paint()..color = scrim,
    );
    canvas.drawRect(
      crop,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final handle = Paint()..color = color;
    for (final p in [
      crop.topLeft,
      crop.topRight,
      crop.bottomLeft,
      crop.bottomRight,
    ]) {
      canvas.drawCircle(p, 9, handle);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.image != image ||
      old.crop != crop ||
      old.color != color ||
      old.scrim != scrim;
}
