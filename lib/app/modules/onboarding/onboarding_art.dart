import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_typography.dart';

/// The three onboarding illustrations.
enum OnboardingArt { formats, scan, ai }

/// Paints one onboarding illustration in the theme's colours. [t] (0..1,
/// looping) drives the idle motion: floating cards, the scan beam, the
/// AI sparkle and the typing summary. Everything scales with the canvas, so
/// it stays crisp on small and large screens. No image assets.
class OnboardingArtPainter extends CustomPainter {
  OnboardingArtPainter({
    required this.art,
    required this.tokens,
    required this.dark,
    required this.t,
  });

  final OnboardingArt art;
  final AppTokens tokens;
  final bool dark;
  final double t;

  double get _wave => math.sin(t * math.pi * 2);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - s) / 2, (size.height - s) / 2);
    _backdrop(canvas, s);
    switch (art) {
      case OnboardingArt.formats:
        _formats(canvas, s);
      case OnboardingArt.scan:
        _scan(canvas, s);
      case OnboardingArt.ai:
        _ai(canvas, s);
    }
    canvas.restore();
  }

  // ------------------------------------------------------------ helpers
  Color get _tint => switch (art) {
    OnboardingArt.formats => tokens.signal,
    OnboardingArt.scan => tokens.aiAccent,
    OnboardingArt.ai => tokens.brandEnd,
  };

  /// A soft disc and two orbit rings behind the scene.
  void _backdrop(Canvas canvas, double s) {
    final c = Offset(s / 2, s / 2);
    canvas.drawCircle(
      c,
      s * 0.46,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _tint.withValues(alpha: dark ? 0.30 : 0.20),
            _tint.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: s * 0.46)),
    );
    final ring =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.004
          ..color = _tint.withValues(alpha: dark ? 0.28 : 0.18);
    canvas.drawCircle(c, s * 0.40, ring);
    canvas.drawCircle(
      c,
      s * 0.30,
      ring..color = ring.color.withValues(alpha: 0.12),
    );
    // A bead travelling round the outer ring.
    final a = t * math.pi * 2;
    canvas.drawCircle(
      c + Offset(math.cos(a), math.sin(a)) * s * 0.40,
      s * 0.012,
      Paint()..color = _tint.withValues(alpha: 0.7),
    );
  }

  void _shadow(Canvas canvas, RRect r, double s) {
    canvas.drawRRect(
      r.shift(Offset(0, s * 0.018)),
      Paint()
        ..color = Colors.black.withValues(alpha: dark ? 0.45 : 0.13)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.025),
    );
  }

  void _card(Canvas canvas, RRect r, double s, {Color? color}) {
    _shadow(canvas, r, s);
    canvas.drawRRect(r, Paint()..color = color ?? tokens.surface);
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.003
        ..color = tokens.border,
    );
  }

  void _lines(
    Canvas canvas,
    Rect area,
    int n,
    double s, {
    Color? color,
    double gap = 0.035,
  }) {
    final p = Paint()..color = color ?? tokens.border;
    for (var i = 0; i < n; i++) {
      final y = area.top + i * s * gap;
      if (y > area.bottom) break;
      final w = area.width * (i % 3 == 2 ? 0.62 : (i % 2 == 0 ? 1 : 0.86));
      canvas.drawRRect(
        RRect.fromLTRBR(
          area.left,
          y,
          area.left + w,
          y + s * 0.014,
          Radius.circular(s * 0.007),
        ),
        p,
      );
    }
  }

  void _text(
    Canvas canvas,
    String text,
    Offset center,
    double size,
    Color color, {
    FontWeight weight = FontWeight.w800,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: AppType.family,
          fontSize: size,
          fontWeight: weight,
          color: color,
          letterSpacing: 0.4,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  void _sparkle(Canvas canvas, Offset c, double r, Color color) {
    final path =
        Path()
          ..moveTo(c.dx, c.dy - r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
          ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  // ------------------------------------------------- 1. every format
  void _formats(Canvas canvas, double s) {
    final cards = [
      ('PDF', tokens.filePdf, -0.13, Offset(s * 0.30, s * 0.36), 0.0),
      ('DOC', tokens.fileWord, 0.09, Offset(s * 0.70, s * 0.33), 1.6),
      ('XLS', tokens.fileSheet, 0.10, Offset(s * 0.31, s * 0.68), 3.1),
      ('PPT', tokens.fileSlide, -0.08, Offset(s * 0.69, s * 0.67), 4.6),
    ];
    final w = s * 0.30, h = s * 0.36;
    for (final (label, color, angle, center, phase) in cards) {
      final bob = math.sin(t * math.pi * 2 + phase) * s * 0.018;
      canvas.save();
      canvas.translate(center.dx, center.dy + bob);
      canvas.rotate(angle + math.sin(t * math.pi * 2 + phase) * 0.025);
      final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w, height: h),
        Radius.circular(s * 0.035),
      );
      _card(canvas, r, s);
      // Coloured header with the format name.
      final head = RRect.fromRectAndCorners(
        Rect.fromLTWH(r.left, r.top, w, h * 0.28),
        topLeft: Radius.circular(s * 0.035),
        topRight: Radius.circular(s * 0.035),
      );
      canvas.drawRRect(head, Paint()..color = color);
      _text(canvas, label, head.center, s * 0.052, Colors.white);
      final body = Rect.fromLTRB(
        r.left + w * 0.14,
        r.top + h * 0.38,
        r.right - w * 0.14,
        r.bottom - h * 0.1,
      );
      switch (label) {
        case 'XLS':
          _grid(canvas, body, color, s);
        case 'PPT':
          _bars(canvas, body, color, s);
        default:
          _lines(canvas, body, 5, s);
      }
      canvas.restore();
    }
    // A sparkle in the middle: one library for all of them.
    final pulse = 0.85 + 0.15 * _wave;
    canvas.drawCircle(
      Offset(s / 2, s / 2),
      s * 0.075 * pulse,
      Paint()
        ..shader = LinearGradient(
          colors: [tokens.heroStart, tokens.brandEnd],
        ).createShader(
          Rect.fromCircle(center: Offset(s / 2, s / 2), radius: s * 0.075),
        ),
    );
    _sparkle(canvas, Offset(s / 2, s / 2), s * 0.04 * pulse, Colors.white);
  }

  void _grid(Canvas canvas, Rect r, Color color, double s) {
    final p =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.003
          ..color = tokens.border;
    const cols = 3, rows = 4;
    for (var i = 0; i <= cols; i++) {
      final x = r.left + r.width * i / cols;
      canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), p);
    }
    for (var j = 0; j <= rows; j++) {
      final y = r.top + r.height * j / rows;
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), p);
    }
    canvas.drawRect(
      Rect.fromLTWH(r.left, r.top, r.width, r.height / rows),
      Paint()..color = color.withValues(alpha: 0.22),
    );
    // One "selected" cell that moves along the column.
    final row = 1 + (t * 3).floor() % 3;
    canvas.drawRect(
      Rect.fromLTWH(
        r.left + r.width / cols,
        r.top + r.height * row / rows,
        r.width / cols,
        r.height / rows,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.006
        ..color = color,
    );
  }

  void _bars(Canvas canvas, Rect r, Color color, double s) {
    const n = 4;
    final bw = r.width / (n * 1.6);
    for (var i = 0; i < n; i++) {
      final grow = 0.55 + 0.45 * math.sin(t * math.pi * 2 + i * 0.9).abs();
      final hgt = r.height * (0.35 + 0.15 * i) * grow;
      final x = r.left + i * bw * 1.6 + bw * 0.3;
      canvas.drawRRect(
        RRect.fromLTRBR(
          x,
          r.bottom - hgt,
          x + bw,
          r.bottom,
          Radius.circular(s * 0.006),
        ),
        Paint()..color = color.withValues(alpha: 0.55 + 0.1 * i),
      );
    }
  }

  // ------------------------------------------------------ 2. scan + OCR
  void _scan(Canvas canvas, double s) {
    final accent = tokens.aiAccent;
    // Phone.
    final phone = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(s * 0.5, s * 0.5),
        width: s * 0.46,
        height: s * 0.78,
      ),
      Radius.circular(s * 0.07),
    );
    _card(canvas, phone, s, color: dark ? tokens.elevated : tokens.ink);
    final screen = phone.deflate(s * 0.018);
    canvas.drawRRect(
      screen,
      Paint()..color = dark ? tokens.paper : const Color(0xFF2A2C38),
    );
    // Paper sheet in the viewfinder, slightly tilted.
    canvas.save();
    canvas.translate(screen.center.dx, screen.center.dy - s * 0.02);
    canvas.rotate(-0.06 + 0.02 * _wave);
    final paper = Rect.fromCenter(
      center: Offset.zero,
      width: s * 0.30,
      height: s * 0.42,
    );
    canvas.drawRect(paper, Paint()..color = Colors.white);
    final textArea = paper.deflate(s * 0.035);
    _lines(canvas, textArea, 9, s, color: const Color(0xFFD5D7E0), gap: 0.04);
    // Lines above the beam are "recognised": outlined in the accent.
    final beamY = paper.top + paper.height * ((t * 1.25) % 1.0);
    final box =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.004
          ..color = accent;
    for (var i = 0; i < 9; i++) {
      final y = textArea.top + i * s * 0.04;
      if (y + s * 0.014 > beamY || y > textArea.bottom) break;
      final w = textArea.width * (i % 3 == 2 ? 0.62 : (i % 2 == 0 ? 1 : 0.86));
      canvas.drawRRect(
        RRect.fromLTRBR(
          textArea.left - s * 0.006,
          y - s * 0.006,
          textArea.left + w + s * 0.006,
          y + s * 0.02,
          Radius.circular(s * 0.006),
        ),
        box,
      );
    }
    // The scan beam.
    canvas.drawRect(
      Rect.fromLTRB(
        paper.left - s * 0.02,
        beamY - s * 0.05,
        paper.right + s * 0.02,
        beamY,
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withValues(alpha: 0), accent.withValues(alpha: 0.45)],
        ).createShader(Rect.fromLTRB(0, beamY - s * 0.05, 1, beamY)),
    );
    canvas.drawLine(
      Offset(paper.left - s * 0.02, beamY),
      Offset(paper.right + s * 0.02, beamY),
      Paint()
        ..color = accent
        ..strokeWidth = s * 0.006,
    );
    canvas.restore();
    // Viewfinder corners.
    final vf = screen.outerRect.deflate(s * 0.045);
    final cp =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = s * 0.012
          ..color = accent;
    final l = s * 0.06;
    for (final (o, dx, dy) in [
      (vf.topLeft, 1.0, 1.0),
      (vf.topRight, -1.0, 1.0),
      (vf.bottomLeft, 1.0, -1.0),
      (vf.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawLine(o, o + Offset(l * dx, 0), cp);
      canvas.drawLine(o, o + Offset(0, l * dy), cp);
    }
    // "Aa" chip floating off the phone: text recognised.
    final chipC = Offset(s * 0.80, s * 0.26 + _wave * s * 0.015);
    final chip = RRect.fromRectAndRadius(
      Rect.fromCenter(center: chipC, width: s * 0.17, height: s * 0.11),
      Radius.circular(s * 0.03),
    );
    _card(canvas, chip, s, color: accent);
    _text(canvas, 'Aa', chipC, s * 0.055, Colors.white);
    // PDF chip lower left: saved as PDF.
    final pdfC = Offset(s * 0.19, s * 0.74 - _wave * s * 0.015);
    final pdf = RRect.fromRectAndRadius(
      Rect.fromCenter(center: pdfC, width: s * 0.17, height: s * 0.11),
      Radius.circular(s * 0.03),
    );
    _card(canvas, pdf, s, color: tokens.filePdf);
    _text(canvas, 'PDF', pdfC, s * 0.045, Colors.white);
  }

  // ------------------------------------------------- 3. AI understands
  void _ai(Canvas canvas, double s) {
    // Document on the left.
    canvas.save();
    canvas.translate(s * 0.36, s * 0.47);
    canvas.rotate(-0.05);
    final doc = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: s * 0.44, height: s * 0.58),
      Radius.circular(s * 0.04),
    );
    _card(canvas, doc, s);
    final area = doc.outerRect.deflate(s * 0.05);
    // Key sentences highlighted one after another.
    final hl = (t * 4).floor() % 4;
    for (var i = 0; i < 4; i++) {
      final y = area.top + (1 + i * 3) * s * 0.035 - s * 0.008;
      if (i <= hl) {
        canvas.drawRRect(
          RRect.fromLTRBR(
            area.left - s * 0.01,
            y,
            area.right,
            y + s * 0.03,
            Radius.circular(s * 0.008),
          ),
          Paint()
            ..color = tokens.aiAccent.withValues(alpha: dark ? 0.30 : 0.22),
        );
      }
    }
    _lines(canvas, area, 13, s);
    canvas.restore();

    // Summary bubble on the right, in the AI gradient.
    final float = _wave * s * 0.015;
    final bubble = RRect.fromRectAndCorners(
      Rect.fromLTWH(s * 0.47, s * 0.40 + float, s * 0.42, s * 0.36),
      topLeft: Radius.circular(s * 0.05),
      topRight: Radius.circular(s * 0.05),
      bottomRight: Radius.circular(s * 0.05),
      bottomLeft: Radius.circular(s * 0.012),
    );
    _shadow(canvas, bubble, s);
    canvas.drawRRect(
      bubble,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tokens.heroStart, tokens.heroEnd],
        ).createShader(bubble.outerRect),
    );
    final b = bubble.outerRect.deflate(s * 0.04);
    _text(
      canvas,
      'Summary',
      Offset(b.left + s * 0.10, b.top + s * 0.02),
      s * 0.042,
      Colors.white,
    );
    // Lines "type" in.
    final typed = (t * 1.4).clamp(0.0, 1.0);
    final wp = Paint()..color = Colors.white.withValues(alpha: 0.85);
    for (var i = 0; i < 4; i++) {
      final lt = ((typed - i * 0.2) / 0.3).clamp(0.0, 1.0);
      if (lt <= 0) break;
      final y = b.top + s * 0.07 + i * s * 0.05;
      final w = b.width * (i == 3 ? 0.55 : 0.95) * lt;
      // Bullet + line.
      canvas.drawCircle(
        Offset(b.left + s * 0.008, y + s * 0.007),
        s * 0.008,
        wp,
      );
      canvas.drawRRect(
        RRect.fromLTRBR(
          b.left + s * 0.03,
          y,
          b.left + s * 0.03 + w * 0.9,
          y + s * 0.014,
          Radius.circular(s * 0.007),
        ),
        wp,
      );
    }
    // Sparkles.
    final spin = 0.85 + 0.15 * _wave;
    _sparkle(
      canvas,
      Offset(s * 0.83, s * 0.26 - float),
      s * 0.07 * spin,
      tokens.brandEnd,
    );
    _sparkle(
      canvas,
      Offset(s * 0.71, s * 0.20 + float),
      s * 0.035 * (2 - spin),
      tokens.aiAccent,
    );
    _sparkle(
      canvas,
      Offset(s * 0.17, s * 0.15 + float),
      s * 0.03 * spin,
      tokens.heroStart,
    );
  }

  @override
  bool shouldRepaint(OnboardingArtPainter o) =>
      o.t != t || o.art != art || o.dark != dark || o.tokens != tokens;
}
