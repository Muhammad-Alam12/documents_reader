import 'package:flutter/material.dart';

import '../core/theme/app_tokens.dart';

/// DocuAI's mark (v1.0.20): a deep-teal page with a folded corner and a
/// saffron spark, drawn in code so it stays sharp at any size.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      image: true,
      label: 'DocuAI',
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _MarkPainter(t.signal, t.aiAccent)),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.ink, this.spark);
  final Color ink, spark;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final r = w * 0.22;
    final fold = w * 0.34;
    // Page with the top-right corner cut.
    final page =
        Path()
          ..moveTo(r, 0)
          ..lineTo(w - fold, 0)
          ..lineTo(w, fold)
          ..lineTo(w, h - r)
          ..quadraticBezierTo(w, h, w - r, h)
          ..lineTo(r, h)
          ..quadraticBezierTo(0, h, 0, h - r)
          ..lineTo(0, r)
          ..quadraticBezierTo(0, 0, r, 0)
          ..close();
    canvas.drawPath(page, Paint()..color = ink);
    // The folded flap.
    canvas.drawPath(
      Path()
        ..moveTo(w - fold, 0)
        ..lineTo(w - fold, fold * 0.8)
        ..quadraticBezierTo(w - fold, fold, w - fold * 0.8, fold)
        ..lineTo(w, fold)
        ..close(),
      Paint()..color = Color.lerp(ink, Colors.white, 0.45)!,
    );
    // Two text lines.
    final line =
        Paint()
          ..color = Colors.white.withValues(alpha: 0.9)
          ..strokeWidth = h * 0.08
          ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.22, h * 0.5), Offset(w * 0.62, h * 0.5), line);
    canvas.drawLine(Offset(w * 0.22, h * 0.7), Offset(w * 0.48, h * 0.7), line);
    // Saffron spark (four-point star) at the lower right.
    final c = Offset(w * 0.74, h * 0.72), k = w * 0.16;
    canvas.drawPath(
      Path()
        ..moveTo(c.dx, c.dy - k)
        ..quadraticBezierTo(c.dx, c.dy, c.dx + k, c.dy)
        ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + k)
        ..quadraticBezierTo(c.dx, c.dy, c.dx - k, c.dy)
        ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - k)
        ..close(),
      Paint()..color = spark,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter o) => o.ink != ink || o.spark != spark;
}
