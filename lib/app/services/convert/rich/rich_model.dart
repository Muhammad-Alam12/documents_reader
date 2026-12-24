import 'dart:typed_data';

/// A formatted document as the converters read it from Word, OpenDocument,
/// RTF, Markdown, HTML or EPUB, and as [RichPdf] lays it out. All lengths
/// are points (1/72 inch); colours are 0xRRGGBB.

/// Character formatting of a run.
class RStyle {
  final String? font;
  final double size;
  final bool bold, italic, underline, doubleUnderline, strike;
  final int? color;

  /// Highlight / character shading behind the text.
  final int? highlight;

  /// 1 superscript, -1 subscript.
  final int vertAlign;
  final bool caps, smallCaps;

  /// Hyperlink target (URL) for the run.
  final String? link;

  /// Extra space between characters (points).
  final double spacing;
  final bool hidden;

  const RStyle({
    this.font,
    this.size = 11,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.doubleUnderline = false,
    this.strike = false,
    this.color,
    this.highlight,
    this.vertAlign = 0,
    this.caps = false,
    this.smallCaps = false,
    this.link,
    this.spacing = 0,
    this.hidden = false,
  });

  RStyle copyWith({
    String? font,
    double? size,
    bool? bold,
    bool? italic,
    bool? underline,
    bool? doubleUnderline,
    bool? strike,
    int? color,
    bool clearColor = false,
    int? highlight,
    int? vertAlign,
    bool? caps,
    bool? smallCaps,
    String? link,
    double? spacing,
    bool? hidden,
  }) => RStyle(
    font: font ?? this.font,
    size: size ?? this.size,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    doubleUnderline: doubleUnderline ?? this.doubleUnderline,
    strike: strike ?? this.strike,
    color: clearColor ? null : (color ?? this.color),
    highlight: highlight ?? this.highlight,
    vertAlign: vertAlign ?? this.vertAlign,
    caps: caps ?? this.caps,
    smallCaps: smallCaps ?? this.smallCaps,
    link: link ?? this.link,
    spacing: spacing ?? this.spacing,
    hidden: hidden ?? this.hidden,
  );
}

/// A picture with the size it is shown at.
class RImage {
  final Uint8List bytes;
  final double width, height;
  final String alt;
  const RImage(this.bytes, this.width, this.height, {this.alt = ''});
}

/// Page number fields filled in when the page is known.
enum RField { page, pages }

/// Text (may hold '\t' and '\n'), an inline picture, or a field.
class RRun {
  final String text;
  final RStyle style;
  final RImage? image;
  final RField? field;
  const RRun(this.text, this.style, {this.image, this.field});
}

class RBorder {
  final double width;
  final int color;

  /// single, double, dashed, dotted.
  final String style;

  /// Distance from the text (paragraph borders).
  final double space;
  const RBorder({
    this.width = 0.5,
    this.color = 0x000000,
    this.style = 'single',
    this.space = 0,
  });
}

class RBorders {
  final RBorder? top, left, bottom, right;

  /// Inner lines of a table (tables only).
  final RBorder? insideH, insideV;
  const RBorders({
    this.top,
    this.left,
    this.bottom,
    this.right,
    this.insideH,
    this.insideV,
  });

  static const none = RBorders();
  static const all = RBorders(
    top: RBorder(),
    left: RBorder(),
    bottom: RBorder(),
    right: RBorder(),
    insideH: RBorder(),
    insideV: RBorder(),
  );

  bool get isEmpty =>
      top == null &&
      left == null &&
      bottom == null &&
      right == null &&
      insideH == null &&
      insideV == null;
}

/// A tab stop: [pos] from the left edge of the text area.
class RTab {
  final double pos;

  /// left, center, right, decimal.
  final String align;

  /// none, dot, hyphen, underscore.
  final String leader;
  const RTab(this.pos, {this.align = 'left', this.leader = 'none'});
}

/// Something placed at a position instead of in the text flow: a floating
/// picture, a text box or a drawn shape.
class RFloat {
  /// Offset from what [relX] / [relY] name.
  final double x, y, width, height;

  /// page, margin (or column).
  final String relX;

  /// page, margin, paragraph.
  final String relY;
  final RImage? image;
  final List<RBlock> text;
  final int? fill;
  final RBorder? line;
  final bool behind;
  final bool ellipse;

  /// Horizontal alignment instead of an offset: left, center, right.
  final String? alignX;
  final String? alignY;

  const RFloat({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.relX = 'column',
    this.relY = 'paragraph',
    this.image,
    this.text = const [],
    this.fill,
    this.line,
    this.behind = false,
    this.ellipse = false,
    this.alignX,
    this.alignY,
  });
}

sealed class RBlock {
  const RBlock();
}

class RPara extends RBlock {
  final List<RRun> runs;

  /// left, center, right, both.
  final String align;
  final double indentLeft, indentRight;

  /// Positive: first-line indent; negative: hanging.
  final double firstLine;
  final double spaceBefore, spaceAfter;

  /// auto (multiple of single), exact, atLeast.
  final String lineRule;

  /// Multiple for auto (1.0 = single), points otherwise.
  final double line;

  /// List label ("1.", "•") drawn in the hanging indent.
  final String? label;
  final RStyle? labelStyle;
  final List<RTab> tabs;
  final double defaultTab;
  final int? shading;
  final RBorders borders;
  final bool pageBreakBefore, keepNext, rtl;

  /// 1..9 for headings (outline level), 0 for body text.
  final int heading;
  final List<RFloat> floats;

  /// The paragraph's own run style (empty paragraphs keep their height).
  final RStyle markStyle;

  const RPara(
    this.runs, {
    this.align = 'left',
    this.indentLeft = 0,
    this.indentRight = 0,
    this.firstLine = 0,
    this.spaceBefore = 0,
    this.spaceAfter = 0,
    this.lineRule = 'auto',
    this.line = 1.0,
    this.label,
    this.labelStyle,
    this.tabs = const [],
    this.defaultTab = 36,
    this.shading,
    this.borders = RBorders.none,
    this.pageBreakBefore = false,
    this.keepNext = false,
    this.rtl = false,
    this.heading = 0,
    this.floats = const [],
    this.markStyle = const RStyle(),
  });

  String get text => runs.map((r) => r.text).join();
}

class RCell {
  final List<RBlock> blocks;
  final int span;

  /// null, 'restart' or 'continue' (vertically merged).
  final String? vMerge;
  final int? fill;
  final RBorders borders;

  /// top, center, bottom.
  final String vAlign;
  final double padLeft, padRight, padTop, padBottom;

  const RCell(
    this.blocks, {
    this.span = 1,
    this.vMerge,
    this.fill,
    this.borders = RBorders.none,
    this.vAlign = 'top',
    this.padLeft = 5.4,
    this.padRight = 5.4,
    this.padTop = 0,
    this.padBottom = 0,
  });
}

class RRow {
  final List<RCell> cells;
  final double height;

  /// atLeast, exact, auto.
  final String heightRule;
  final bool header;
  final bool cantSplit;
  const RRow(
    this.cells, {
    this.height = 0,
    this.heightRule = 'atLeast',
    this.header = false,
    this.cantSplit = false,
  });
}

class RTable extends RBlock {
  /// Column widths (points); may be empty (equal columns).
  final List<double> grid;
  final List<RRow> rows;

  /// left, center, right.
  final String align;
  final double indent;

  /// Table-level borders, used where a cell sets none.
  final RBorders borders;

  /// Fraction of the text width when the table is set in percent.
  final double? widthPct;
  final double? width;

  const RTable(
    this.grid,
    this.rows, {
    this.align = 'left',
    this.indent = 0,
    this.borders = RBorders.none,
    this.widthPct,
    this.width,
  });
}

class RPageBreak extends RBlock {
  /// A column break (v1.0.20): the next column, or a new page after the
  /// last column.
  final bool column;
  const RPageBreak({this.column = false});
}

/// Paper, margins and headers/footers of a run of pages.
class RSection {
  final double pageWidth, pageHeight;
  final double marginTop, marginRight, marginBottom, marginLeft;
  final double headerDistance, footerDistance;
  final List<RBlock> header, footer;

  /// First-page header/footer (when [titlePage]).
  final List<RBlock>? firstHeader, firstFooter;
  final List<RBlock>? evenHeader, evenFooter;
  final bool titlePage;
  final List<RBlock> blocks;

  /// Number shown on the first page of the section (null: continue).
  final int? pageStart;

  /// Page fill colour.
  final int? background;

  /// Columns of text (1 = normal).
  final int columns;
  final double columnSpace;

  /// Starts on the same page as the section before it (Word's continuous
  /// section break), e.g. a two-column part under a one-column title.
  final bool continuous;

  const RSection({
    this.pageWidth = 595.3,
    this.pageHeight = 841.9,
    this.marginTop = 72,
    this.marginRight = 72,
    this.marginBottom = 72,
    this.marginLeft = 72,
    this.headerDistance = 36,
    this.footerDistance = 36,
    this.header = const [],
    this.footer = const [],
    this.firstHeader,
    this.firstFooter,
    this.evenHeader,
    this.evenFooter,
    this.titlePage = false,
    this.blocks = const [],
    this.pageStart,
    this.background,
    this.continuous = false,
    this.columns = 1,
    this.columnSpace = 36,
  });

  RSection withBlocks(List<RBlock> b) => RSection(
    pageWidth: pageWidth,
    pageHeight: pageHeight,
    marginTop: marginTop,
    marginRight: marginRight,
    marginBottom: marginBottom,
    marginLeft: marginLeft,
    headerDistance: headerDistance,
    footerDistance: footerDistance,
    header: header,
    footer: footer,
    firstHeader: firstHeader,
    firstFooter: firstFooter,
    evenHeader: evenHeader,
    evenFooter: evenFooter,
    titlePage: titlePage,
    blocks: b,
    pageStart: pageStart,
    background: background,
    columns: columns,
    columnSpace: columnSpace,
  );
}

class RDoc {
  final List<RSection> sections;
  final String title;

  /// What could not be kept (shown after converting), if anything.
  final List<String> notes;
  const RDoc(this.sections, {this.title = '', this.notes = const []});

  Iterable<RBlock> get allBlocks => sections.expand((s) => s.blocks);

  /// Plain text (paragraph per line), for checks and fallbacks.
  String get plainText {
    final b = StringBuffer();
    void walk(List<RBlock> bs) {
      for (final x in bs) {
        switch (x) {
          case RPara p:
            b.writeln(p.text);
          case RTable t:
            for (final r in t.rows) {
              for (final c in r.cells) {
                walk(c.blocks);
              }
            }
          case RPageBreak _:
            break;
        }
      }
    }

    for (final s in sections) {
      walk(s.blocks);
    }
    return b.toString();
  }
}
