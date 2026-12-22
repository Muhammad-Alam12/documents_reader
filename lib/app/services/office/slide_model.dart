import 'dart:typed_data';

/// A presentation as the slide viewer draws it. Geometry is in points
/// (1/72 inch; PowerPoint EMU / 12700) so text sizes, which PowerPoint
/// gives in points, line up with the boxes. Pure Dart, no Flutter imports.
class SlideDeck {
  final double width, height; // points
  final List<SlideData> slides;

  /// Pictures found in the file that could not be placed on a slide
  /// (legacy .ppt): shown after the slides.
  final List<Uint8List> looseImages;

  /// True when only the text could be read (legacy .ppt).
  final bool textOnly;

  const SlideDeck({
    required this.width,
    required this.height,
    required this.slides,
    this.looseImages = const [],
    this.textOnly = false,
  });

  /// One text section per slide (same shape the text extractor returns).
  List<String> toSections() => [for (final s in slides) s.plainText];
}

class SlideData {
  /// ARGB background colour, or null for white.
  final int? background;
  final Uint8List? backgroundImage;
  final List<SlideShape> shapes;
  final String notes;

  const SlideData({
    this.background,
    this.backgroundImage,
    this.shapes = const [],
    this.notes = '',
  });

  String get plainText => shapes
      .expand((s) => s.paragraphs)
      .map((p) => p.text)
      .where((t) => t.trim().isNotEmpty)
      .join('\n');
}

enum SlideShapeKind { text, picture, table, shape }

class SlideShape {
  final SlideShapeKind kind;
  final double x, y, w, h; // points
  final int? fill; // ARGB
  final int? line; // ARGB outline
  final bool ellipse;
  final List<SlideParagraph> paragraphs;
  final Uint8List? image;

  /// Table cells, row by row (tables only).
  final List<List<String>> table;

  /// Vertical anchor of the text: 't', 'ctr' or 'b'.
  final String anchor;

  /// Preset geometry ('rect', 'roundRect', 'ellipse', 'triangle', 'line'…).
  final String? geom;

  /// Outline width in points.
  final double lineWidth;

  /// 'dash', 'dot' or null (solid).
  final String? lineDash;

  /// Clockwise rotation in degrees.
  final double rotation;
  final bool flipH, flipV;

  /// Text insets (points): left, top, right, bottom.
  final List<double> insets;

  /// False when the text does not wrap (bodyPr wrap="none").
  final bool wrap;

  /// Second gradient stop (fill is the first) and its angle in degrees.
  final int? fill2;
  final double gradAngle;

  /// Formatted table cells (tables only), with column widths and row
  /// heights in points.
  final List<List<SlideCell>> cells;
  final List<double> colWidths, rowHeights;

  /// Picture crop (fractions of the picture cut from each side: l, t, r, b).
  final List<double>? crop;

  /// Line spacing reduction of autofit text (0..1).
  final double lineReduction;

  const SlideShape({
    required this.kind,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.fill,
    this.line,
    this.ellipse = false,
    this.paragraphs = const [],
    this.image,
    this.table = const [],
    this.anchor = 't',
    this.geom,
    this.lineWidth = 0.75,
    this.lineDash,
    this.rotation = 0,
    this.flipH = false,
    this.flipV = false,
    this.insets = const [7.2, 3.6, 7.2, 3.6],
    this.wrap = true,
    this.fill2,
    this.gradAngle = 90,
    this.cells = const [],
    this.colWidths = const [],
    this.rowHeights = const [],
    this.crop,
    this.lineReduction = 0,
  });
}

/// One formatted table cell of a slide table.
class SlideCell {
  final List<SlideParagraph> paragraphs;
  final int? fill; // ARGB
  final int gridSpan, rowSpan;

  /// Covered by a merged neighbour (hMerge / vMerge).
  final bool hMerge, vMerge;

  /// Border colours (ARGB) and widths (points): left, top, right, bottom.
  final List<int?> borderColors;
  final List<double> borderWidths;
  final String anchor;
  final List<double> margins; // l, t, r, b

  const SlideCell(
    this.paragraphs, {
    this.fill,
    this.gridSpan = 1,
    this.rowSpan = 1,
    this.hMerge = false,
    this.vMerge = false,
    this.borderColors = const [null, null, null, null],
    this.borderWidths = const [0, 0, 0, 0],
    this.anchor = 't',
    this.margins = const [7.2, 3.6, 7.2, 3.6],
  });

  String get text => paragraphs.map((p) => p.text).join('\n');
}

class SlideParagraph {
  final List<SlideRun> runs;

  /// 'l', 'ctr', 'r' or 'just'.
  final String align;
  final bool bullet;
  final int level;

  /// Bullet character (null: '•'), or an auto-number scheme such as
  /// 'arabicPeriod' in [autoNum].
  final String? bulletChar;
  final String? autoNum;
  final int autoNumStart;
  final int? bulletColor;
  final double bulletSize; // fraction of the text size

  /// Points.
  final double spaceBefore, spaceAfter;

  /// Line spacing as a multiple of single (0: default).
  final double lineSpacing;

  /// Exact line spacing in points (0: not set).
  final double lineSpacingPt;

  /// Left margin and first-line indent (negative: hanging), points; null
  /// when the file does not set them.
  final double? marginLeft, indent;

  const SlideParagraph(
    this.runs, {
    this.align = 'l',
    this.bullet = false,
    this.level = 0,
    this.bulletChar,
    this.autoNum,
    this.autoNumStart = 1,
    this.bulletColor,
    this.bulletSize = 1,
    this.spaceBefore = 0,
    this.spaceAfter = 0,
    this.lineSpacing = 0,
    this.lineSpacingPt = 0,
    this.marginLeft,
    this.indent,
  });

  String get text => runs.map((r) => r.text).join();
}

class SlideRun {
  final String text;
  final double size; // points
  final bool bold, italic, underline;
  final int? color; // ARGB
  final String? font;
  final bool strike;
  final int? highlight; // ARGB

  /// 1 superscript, -1 subscript.
  final int baseline;
  final String? link;

  const SlideRun(
    this.text, {
    this.size = 18,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.color,
    this.font,
    this.strike = false,
    this.highlight,
    this.baseline = 0,
    this.link,
  });
}
