import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../../office/slide_model.dart';
import 'doc_fonts.dart';
import 'rich_model.dart';
import 'rich_pdf.dart';

/// PowerPoint -> PDF: one page per slide at the slide's size; backgrounds;
/// shapes by preset geometry (rectangles, rounded rectangles, ellipses,
/// triangles, diamonds, arrows, stars, lines…) with solid or two-stop
/// gradient fills, outlines (width, dashes) and rotation; pictures with
/// their crop; text boxes with insets, anchoring, wrapping, the theme and
/// run fonts, sizes, bold / italic / underline / strikethrough, colours,
/// highlight, super/subscript, bullets and numbering, indents, paragraph
/// and line spacing; tables with column widths, row heights, cell fills,
/// borders and merged cells. Charts, SmartArt, effects (shadows, glow,
/// 3-D) and custom geometry outlines are not drawn (custom shapes become
/// rectangles). Pure Dart.
class SlidePdf {
  SlidePdf._();

  static Uint8List build(
    SlideDeck deck, {
    DocFontKit kit = DocFontKit.empty,
    String title = '',
  }) {
    final pdf = PdfDocument();
    pdf.pageSettings.margins.all = 0;
    if (title.isNotEmpty) pdf.documentInformation.title = title;
    final fonts = PdfFontBook(kit);
    final box = RichBox(fonts);
    final size = Size(
      deck.width <= 0 ? 720 : deck.width,
      deck.height <= 0 ? 405 : deck.height,
    );
    final slides = [
      ...deck.slides,
      for (final img in deck.looseImages)
        SlideData(
          shapes: [
            SlideShape(
              kind: SlideShapeKind.picture,
              x: 0,
              y: 0,
              w: size.width,
              h: size.height,
              image: img,
            ),
          ],
        ),
    ];
    if (slides.isEmpty) throw const FormatException('This deck has no slides');
    final sec = pdf.sections!.add();
    sec.pageSettings.margins.all = 0;
    sec.pageSettings.size = size;
    sec.pageSettings.orientation =
        size.width > size.height
            ? PdfPageOrientation.landscape
            : PdfPageOrientation.portrait;
    sec.pageSettings.size = size;
    for (var i = 0; i < slides.length; i++) {
      final s = slides[i];
      final page = sec.pages.add();
      final g = page.graphics;
      final area = Rect.fromLTWH(0, 0, size.width, size.height);
      g.drawRectangle(
        brush: PdfSolidBrush(_c(s.background ?? 0xFFFFFFFF)),
        bounds: area,
      );
      if (s.backgroundImage != null) _image(g, s.backgroundImage!, area);
      for (final sh in s.shapes) {
        try {
          _shape(g, page, sh, fonts, box, i + 1, slides.length);
        } catch (_) {
          // One odd shape never stops the deck.
        }
      }
    }
    final out = Uint8List.fromList(pdf.saveSync());
    pdf.dispose();
    return out;
  }

  static PdfColor _c(int argb) => PdfColor(
    (argb >> 16) & 0xFF,
    (argb >> 8) & 0xFF,
    argb & 0xFF,
    (argb >> 24) & 0xFF,
  );

  static int _rgb(int argb) => argb & 0xFFFFFF;

  static void _image(PdfGraphics g, Uint8List bytes, Rect r) {
    final b = RichPdf.drawable(bytes);
    if (b == null) return;
    try {
      g.drawImage(PdfBitmap(b), r);
    } catch (_) {}
  }

  static void _shape(
    PdfGraphics g,
    PdfPage page,
    SlideShape sh,
    PdfFontBook fonts,
    RichBox box,
    int number,
    int total,
  ) {
    final r = Rect.fromLTWH(sh.x, sh.y, sh.w, sh.h);
    final rotated = sh.rotation % 360 != 0;
    if (rotated) {
      g.save();
      g.translateTransform(r.center.dx, r.center.dy);
      g.rotateTransform(sh.rotation);
      g.translateTransform(-r.center.dx, -r.center.dy);
    }
    switch (sh.kind) {
      case SlideShapeKind.picture:
        if (sh.image != null) {
          if (sh.crop != null) {
            final c = sh.crop!;
            final fw = r.width / math.max(0.05, 1 - c[0] - c[2]);
            final fh = r.height / math.max(0.05, 1 - c[1] - c[3]);
            g.save();
            g.setClip(bounds: r);
            _image(
              g,
              sh.image!,
              Rect.fromLTWH(r.left - c[0] * fw, r.top - c[1] * fh, fw, fh),
            );
            g.restore();
          } else {
            _image(g, sh.image!, r);
          }
          if (sh.line != null) {
            g.drawRectangle(pen: _pen(sh), bounds: r);
          }
        }
      case SlideShapeKind.table:
        _table(g, page, sh, box, number, total);
      case SlideShapeKind.text:
      case SlideShapeKind.shape:
        _geometry(g, sh, r);
        _text(g, page, sh, r, box, number, total);
    }
    if (rotated) g.restore();
  }

  static PdfPen _pen(SlideShape sh) {
    final pen = PdfPen(_c(sh.line!), width: math.max(0.25, sh.lineWidth));
    if (sh.lineDash == 'dash') pen.dashStyle = PdfDashStyle.dash;
    if (sh.lineDash == 'dot') pen.dashStyle = PdfDashStyle.dot;
    return pen;
  }

  static void _geometry(PdfGraphics g, SlideShape sh, Rect r) {
    if (sh.fill == null && sh.line == null) return;
    final brush =
        sh.fill == null || sh.fill2 != null
            ? null
            : PdfSolidBrush(_c(sh.fill!));
    final pen = sh.line == null ? null : _pen(sh);
    final geom = sh.geom ?? (sh.ellipse ? 'ellipse' : 'rect');
    final alpha = sh.fill == null ? 255 : (sh.fill! >> 24) & 0xFF;
    if (alpha < 255) {
      g.save();
      g.setTransparency(alpha / 255);
    }
    final l = r.left, t = r.top, w = r.width, h = r.height;
    final rt = r.right, b = r.bottom;
    List<Offset>? poly;
    PdfPath? path;
    switch (geom) {
      case 'ellipse':
      case 'flowChartConnector':
        path = PdfPath()..addEllipse(r);
      case 'roundRect':
      case 'flowChartTerminator':
      case 'round2SameRect':
      case 'flowChartAlternateProcess':
        final rad =
            geom == 'flowChartTerminator'
                ? math.min(w, h) / 2
                : math.min(w, h) * 0.1667;
        path = _roundRect(r, rad);
      case 'line':
      case 'straightConnector1':
      case 'bentConnector2':
      case 'bentConnector3':
      case 'curvedConnector3':
        if (pen != null) {
          final a = Offset(sh.flipH ? rt : l, sh.flipV ? b : t);
          final z = Offset(sh.flipH ? l : rt, sh.flipV ? t : b);
          g.drawLine(pen, a, z);
        }
      case 'triangle':
      case 'flowChartExtract':
        poly = [Offset(l + w / 2, t), Offset(rt, b), Offset(l, b)];
      case 'rtTriangle':
        poly = [Offset(l, t), Offset(rt, b), Offset(l, b)];
      case 'diamond':
      case 'flowChartDecision':
        poly = [
          Offset(l + w / 2, t),
          Offset(rt, t + h / 2),
          Offset(l + w / 2, b),
          Offset(l, t + h / 2),
        ];
      case 'parallelogram':
      case 'flowChartInputOutput':
        final o = math.min(w, h) * 0.25;
        poly = [
          Offset(l + o, t),
          Offset(rt, t),
          Offset(rt - o, b),
          Offset(l, b),
        ];
      case 'trapezoid':
        final o = math.min(w, h) * 0.25;
        poly = [
          Offset(l + o, t),
          Offset(rt - o, t),
          Offset(rt, b),
          Offset(l, b),
        ];
      case 'pentagon':
      case 'homePlate':
        final o = math.min(w, h) * 0.5;
        poly = [
          Offset(l, t),
          Offset(rt - o, t),
          Offset(rt, t + h / 2),
          Offset(rt - o, b),
          Offset(l, b),
        ];
      case 'chevron':
        final o = math.min(w, h) * 0.5;
        poly = [
          Offset(l, t),
          Offset(rt - o, t),
          Offset(rt, t + h / 2),
          Offset(rt - o, b),
          Offset(l, b),
          Offset(l + o, t + h / 2),
        ];
      case 'hexagon':
        final o = math.min(w, h) * 0.25;
        poly = [
          Offset(l + o, t),
          Offset(rt - o, t),
          Offset(rt, t + h / 2),
          Offset(rt - o, b),
          Offset(l + o, b),
          Offset(l, t + h / 2),
        ];
      case 'octagon':
        final o = math.min(w, h) * 0.29;
        poly = [
          Offset(l + o, t),
          Offset(rt - o, t),
          Offset(rt, t + o),
          Offset(rt, b - o), //
          Offset(rt - o, b),
          Offset(l + o, b),
          Offset(l, b - o),
          Offset(l, t + o),
        ];
      case 'rightArrow':
        final hw = math.min(w, h) * 0.5;
        poly = [
          Offset(l, t + h * 0.25),
          Offset(rt - hw, t + h * 0.25),
          Offset(rt - hw, t), //
          Offset(rt, t + h / 2),
          Offset(rt - hw, b),
          Offset(rt - hw, b - h * 0.25),
          Offset(l, b - h * 0.25),
        ];
      case 'leftArrow':
        final hw = math.min(w, h) * 0.5;
        poly = [
          Offset(rt, t + h * 0.25),
          Offset(l + hw, t + h * 0.25),
          Offset(l + hw, t), //
          Offset(l, t + h / 2),
          Offset(l + hw, b),
          Offset(l + hw, b - h * 0.25),
          Offset(rt, b - h * 0.25),
        ];
      case 'upArrow':
        final hh = math.min(w, h) * 0.5;
        poly = [
          Offset(l + w * 0.25, b),
          Offset(l + w * 0.25, t + hh),
          Offset(l, t + hh), //
          Offset(l + w / 2, t),
          Offset(rt, t + hh),
          Offset(rt - w * 0.25, t + hh),
          Offset(rt - w * 0.25, b),
        ];
      case 'downArrow':
        final hh = math.min(w, h) * 0.5;
        poly = [
          Offset(l + w * 0.25, t),
          Offset(l + w * 0.25, b - hh),
          Offset(l, b - hh), //
          Offset(l + w / 2, b),
          Offset(rt, b - hh),
          Offset(rt - w * 0.25, b - hh),
          Offset(rt - w * 0.25, t),
        ];
      case 'star5':
        poly = [];
        for (var k = 0; k < 10; k++) {
          final ang = -math.pi / 2 + k * math.pi / 5;
          final rad = k.isEven ? 1.0 : 0.38;
          poly.add(
            Offset(
              r.center.dx + math.cos(ang) * w / 2 * rad,
              r.center.dy + math.sin(ang) * h / 2 * rad,
            ),
          );
        }
      case 'plus':
      case 'mathPlus':
        final o = math.min(w, h) * 0.25;
        poly = [
          Offset(l + o, t),
          Offset(rt - o, t),
          Offset(rt - o, t + o),
          Offset(rt, t + o), //
          Offset(rt, b - o),
          Offset(rt - o, b - o),
          Offset(rt - o, b),
          Offset(l + o, b),
          Offset(l + o, b - o),
          Offset(l, b - o),
          Offset(l, t + o),
          Offset(l + o, t + o),
        ];
      case 'snip1Rect':
        final o = math.min(w, h) * 0.1667;
        poly = [
          Offset(l, t),
          Offset(rt - o, t),
          Offset(rt, t + o),
          Offset(rt, b),
          Offset(l, b),
        ];
      default:
        path = PdfPath()..addRectangle(r);
    }
    if (poly != null) {
      if (sh.flipH || sh.flipV) {
        poly = [
          for (final p in poly)
            Offset(
              sh.flipH ? l + rt - p.dx : p.dx,
              sh.flipV ? t + b - p.dy : p.dy,
            ),
        ];
      }
      path = PdfPath()..addPolygon(poly);
    }
    if (path != null) {
      if (sh.fill != null && sh.fill2 != null) {
        // Two-stop gradient as fine bands clipped to the shape.
        g.save();
        g.setClip(path: path);
        _bands(g, r, sh.fill!, sh.fill2!, sh.gradAngle);
        g.restore();
        if (pen != null) g.drawPath(path, pen: pen);
      } else {
        g.drawPath(path, brush: brush, pen: pen);
      }
    }
    if (alpha < 255) g.restore();
  }

  static void _bands(PdfGraphics g, Rect r, int c1, int c2, double angle) {
    const n = 40;
    final a = (angle % 360) * math.pi / 180;
    final dx = math.cos(a), dy = math.sin(a);
    final len = (r.width * dx.abs() + r.height * dy.abs()).abs();
    final c = r.center;
    final diag = math.sqrt(r.width * r.width + r.height * r.height);
    int mix(int x, int y, double t) => (x + (y - x) * t).round();
    for (var i = 0; i < n; i++) {
      final t0 = i / n, t1 = (i + 1) / n;
      final t = (t0 + t1) / 2;
      final col = PdfColor(
        mix((c1 >> 16) & 0xFF, (c2 >> 16) & 0xFF, t),
        mix((c1 >> 8) & 0xFF, (c2 >> 8) & 0xFF, t),
        mix(c1 & 0xFF, c2 & 0xFF, t),
      );
      // A band across the box perpendicular to the gradient direction.
      final s0 = -len / 2 + len * t0, s1 = -len / 2 + len * t1 + 0.5;
      final p0 = c + Offset(dx * s0, dy * s0),
          p1 = c + Offset(dx * s1, dy * s1);
      final nx = -dy * diag, ny = dx * diag;
      g.drawPolygon([
        Offset(p0.dx + nx, p0.dy + ny),
        Offset(p1.dx + nx, p1.dy + ny),
        Offset(p1.dx - nx, p1.dy - ny),
        Offset(p0.dx - nx, p0.dy - ny),
      ], brush: PdfSolidBrush(col));
    }
  }

  static PdfPath _roundRect(Rect r, double rad) {
    final p = PdfPath();
    final d = rad * 2;
    if (rad <= 0.5) {
      p.addRectangle(r);
      return p;
    }
    p.addArc(Rect.fromLTWH(r.left, r.top, d, d), 180, 90);
    p.addLine(Offset(r.left + rad, r.top), Offset(r.right - rad, r.top));
    p.addArc(Rect.fromLTWH(r.right - d, r.top, d, d), 270, 90);
    p.addLine(Offset(r.right, r.top + rad), Offset(r.right, r.bottom - rad));
    p.addArc(Rect.fromLTWH(r.right - d, r.bottom - d, d, d), 0, 90);
    p.addLine(Offset(r.right - rad, r.bottom), Offset(r.left + rad, r.bottom));
    p.addArc(Rect.fromLTWH(r.left, r.bottom - d, d, d), 90, 90);
    p.addLine(Offset(r.left, r.bottom - rad), Offset(r.left, r.top + rad));
    p.closeFigure();
    return p;
  }

  // ---------------------------------------------------------------- text
  static String _autoLabel(String scheme, int n) {
    String roman(int v) {
      const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
      const syms = [
        'M',
        'CM',
        'D',
        'CD',
        'C',
        'XC',
        'L',
        'XL',
        'X',
        'IX',
        'V',
        'IV',
        'I',
      ];
      final b = StringBuffer();
      var x = v;
      for (var i = 0; i < vals.length; i++) {
        while (x >= vals[i]) {
          b.write(syms[i]);
          x -= vals[i];
        }
      }
      return b.toString();
    }

    final s = scheme.toLowerCase();
    String core;
    if (s.startsWith('alphalc')) {
      core = String.fromCharCode(97 + (n - 1) % 26);
    } else if (s.startsWith('alphauc')) {
      core = String.fromCharCode(65 + (n - 1) % 26);
    } else if (s.startsWith('romanlc')) {
      core = roman(n).toLowerCase();
    } else if (s.startsWith('romanuc')) {
      core = roman(n);
    } else {
      core = '$n';
    }
    if (s.endsWith('parenboth')) return '($core)';
    if (s.endsWith('parenr')) return '$core)';
    if (s.endsWith('plain')) return core;
    return '$core.';
  }

  /// Slide paragraphs as formatted paragraphs for the text engine.
  static List<RBlock> paragraphsOf(
    List<SlideParagraph> paras, {
    double lineReduction = 0,
    int? defaultColor,
  }) {
    final out = <RBlock>[];
    for (final p in paras) {
      RStyle style(SlideRun r) => RStyle(
        font: r.font,
        size: r.size <= 0 ? 18 : r.size.clamp(1.0, 400.0),
        bold: r.bold,
        italic: r.italic,
        underline: r.underline,
        strike: r.strike,
        color: r.color == null ? defaultColor : _rgb(r.color!),
        highlight: r.highlight == null ? null : _rgb(r.highlight!),
        vertAlign: r.baseline,
        link: r.link,
      );
      final runs = [
        for (final r in p.runs)
          if (r.text.isNotEmpty) RRun(r.text, style(r)),
      ];
      final first = p.runs.isEmpty ? const SlideRun('') : p.runs.first;
      final mark = style(first);
      String? label;
      if (p.bullet) {
        label =
            p.autoNum != null
                ? _autoLabel(p.autoNum!, p.autoNumStart)
                : (p.bulletChar ?? '•');
      }
      final marL =
          p.marginLeft ?? (p.bullet ? 22.5 + p.level * 36.0 : p.level * 36.0);
      final ind = p.indent ?? (p.bullet ? -22.5 : 0.0);
      var lineRule = 'auto';
      var line = 0.9; // PowerPoint's single spacing is tighter than Word's
      if (p.lineSpacingPt > 0) {
        lineRule = 'exact';
        line = p.lineSpacingPt;
      } else if (p.lineSpacing > 0) {
        line = p.lineSpacing * 0.9;
      }
      if (lineReduction > 0 && lineRule == 'auto') {
        line = line * (1 - lineReduction);
      }
      out.add(
        RPara(
          runs,
          align: switch (p.align) {
            'ctr' => 'center',
            'r' => 'right',
            'just' || 'dist' => 'both',
            _ => 'left',
          },
          indentLeft: math.max(0, marL),
          firstLine: ind,
          spaceBefore: p.spaceBefore,
          spaceAfter: p.spaceAfter,
          lineRule: lineRule,
          line: line,
          label: label,
          labelStyle:
              label == null
                  ? null
                  : mark.copyWith(
                    underline: false,
                    strike: false,
                    size: mark.size * p.bulletSize,
                    color:
                        p.bulletColor == null
                            ? mark.color
                            : _rgb(p.bulletColor!),
                  ),
          defaultTab: 72,
          markStyle: mark,
        ),
      );
    }
    return out;
  }

  static void _text(
    PdfGraphics g,
    PdfPage page,
    SlideShape sh,
    Rect r,
    RichBox box,
    int number,
    int total,
  ) {
    if (sh.paragraphs.every((p) => p.text.trim().isEmpty)) return;
    final blocks = paragraphsOf(sh.paragraphs, lineReduction: sh.lineReduction);
    final ins = sh.insets.length == 4 ? sh.insets : const [7.2, 3.6, 7.2, 3.6];
    final inner = Rect.fromLTRB(
      r.left + ins[0],
      r.top + ins[1],
      math.max(r.left + ins[0] + 4, r.right - ins[2]),
      math.max(r.top + ins[1] + 4, r.bottom - ins[3]),
    );
    var width = inner.width;
    var x = inner.left;
    if (!sh.wrap) {
      final natural = box.naturalWidth(blocks) + 2;
      if (natural > width) {
        final align = sh.paragraphs.firstOrNull?.align ?? 'l';
        x = switch (align) {
          'ctr' => inner.center.dx - natural / 2,
          'r' => inner.right - natural,
          _ => inner.left,
        };
        width = natural;
      }
    }
    final h = box.height(blocks, width);
    final y = switch (sh.anchor) {
      'ctr' => inner.top + (inner.height - h) / 2,
      'b' => inner.bottom - h,
      _ => inner.top,
    };
    box.draw(g, page, blocks, x, y, width, pageNumber: number, pages: total);
  }

  static void _table(
    PdfGraphics g,
    PdfPage page,
    SlideShape sh,
    RichBox box,
    int number,
    int total,
  ) {
    if (sh.cells.isEmpty) return;
    final cols = sh.cells.fold<int>(0, (m, r) => math.max(m, r.length));
    var grid = sh.colWidths.where((w) => w > 0).toList();
    if (grid.length != cols) grid = List.filled(cols, sh.w / math.max(1, cols));
    RBorder? side(SlideCell c, int i) {
      final w = c.borderWidths.length > i ? c.borderWidths[i] : 0.0;
      final col = c.borderColors.length > i ? c.borderColors[i] : null;
      if (col == null || w <= 0) return const RBorder(width: 0);
      return RBorder(width: w, color: _rgb(col));
    }

    final rows = <RRow>[];
    for (var ri = 0; ri < sh.cells.length; ri++) {
      final cells = <RCell>[];
      for (final c in sh.cells[ri]) {
        if (c.hMerge) continue;
        cells.add(
          RCell(
            paragraphsOf(c.paragraphs),
            span: c.gridSpan,
            vMerge: c.vMerge ? 'continue' : (c.rowSpan > 1 ? 'restart' : null),
            fill: c.fill == null ? null : _rgb(c.fill!),
            borders: RBorders(
              left: side(c, 0),
              top: side(c, 1),
              right: side(c, 2),
              bottom: side(c, 3),
            ),
            vAlign: switch (c.anchor) {
              'ctr' => 'center',
              'b' => 'bottom',
              _ => 'top',
            },
            padLeft: c.margins[0],
            padTop: c.margins[1],
            padRight: c.margins[2],
            padBottom: c.margins[3],
          ),
        );
      }
      rows.add(
        RRow(cells, height: ri < sh.rowHeights.length ? sh.rowHeights[ri] : 0),
      );
    }
    final total0 = grid.fold<double>(0, (a, b) => a + b);
    box.draw(
      g,
      page,
      [RTable(grid, rows, width: total0)],
      sh.x,
      sh.y,
      total0 + 400,
      pageNumber: number,
      pages: total,
    );
  }
}
