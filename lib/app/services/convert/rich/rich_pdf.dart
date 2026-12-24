import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'doc_fonts.dart';
import 'rich_model.dart';

/// Lays out an [RDoc] on PDF pages the way a word processor does: page
/// size and margins per section, headers and footers with page numbers,
/// paragraphs with their fonts, sizes, colours, bold / italic / underline /
/// strikethrough, highlight, alignment (justified too), indents, tab stops,
/// line and paragraph spacing, list labels, shading and borders; tables
/// with their column widths, merged cells, shading and borders; inline and
/// floating pictures; links. Pure Dart (runs in a background isolate).
///
/// Right-to-left and complex-script paragraphs (Arabic, Urdu, Hebrew,
/// Devanagari…) are shaped by the PDF library as whole paragraphs.
class RichPdf {
  RichPdf._();

  static Uint8List build(RDoc doc, {DocFontKit kit = DocFontKit.empty}) {
    final pdf = PdfDocument();
    pdf.pageSettings.margins.all = 0;
    if (doc.title.isNotEmpty) pdf.documentInformation.title = doc.title;
    final e = _Engine(pdf, PdfFontBook(kit));
    e.run(doc);
    final out = Uint8List.fromList(pdf.saveSync());
    pdf.dispose();
    return out;
  }

  /// PNG or JPEG bytes the PDF library can draw (other formats are
  /// converted to PNG); null when the picture can't be decoded.
  static Uint8List? drawable(Uint8List b) {
    if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8) return b;
    if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50) return b;
    try {
      final im = img.decodeImage(b);
      if (im == null) return null;
      return Uint8List.fromList(img.encodePng(im));
    } catch (_) {
      return null;
    }
  }
}

/// Formatted blocks measured and drawn inside a box (slide text boxes,
/// table cells, PDF -> slide text), with the same text engine as pages.
class RichBox {
  RichBox(PdfFontBook fonts) : _e = _Engine(null, fonts) {
    _e.sec = const RSection();
  }
  final _Engine _e;

  /// Height of [blocks] laid out [width] wide.
  double height(List<RBlock> blocks, double width) =>
      _e._layoutBlocks(blocks, width).fold<double>(0, (a, b) => a + b.height);

  /// Width of the widest line of [blocks] (for text that does not wrap).
  double naturalWidth(List<RBlock> blocks) {
    var w = 0.0;
    for (final b in _e._layoutBlocks(blocks, 100000)) {
      if (b is _LPara) {
        for (final l in b.lines) {
          w = math.max(w, l.width + b.p.indentLeft + b.p.indentRight);
        }
      }
    }
    return w;
  }

  void draw(
    PdfGraphics g,
    PdfPage page,
    List<RBlock> blocks,
    double x,
    double y,
    double width, {
    int pageNumber = 1,
    int pages = 1,
  }) => _e._drawStack(
    _e._layoutBlocks(blocks, width),
    g,
    _PageCtx(page, pageNumber, pages),
    x,
    y,
  );
}

final _complexRe = RegExp(
  r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF\u0900-\u0DFF\u0E00-\u0E7F\u1000-\u109F]',
);
final _rtlRe = RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

PdfColor _pc(int rgb, [int a = 255]) =>
    PdfColor((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF, a);

/// One drawing operation on a page, run once every page is known.
typedef _Op = void Function(PdfGraphics g, _PageCtx c);

class _PageCtx {
  final PdfPage page;
  final int number, total;
  const _PageCtx(this.page, this.number, this.total);
}

class _Page {
  final RSection sec;
  final int secIndex;
  final bool firstOfSection;
  int number = 1;
  final ops = <(int, _Op)>[];
  _Page(this.sec, this.secIndex, this.firstOfSection);
  void add(int z, _Op op) => ops.add((z, op));
}

// --------------------------------------------------------------- layout
/// A drawable piece of a line.
class _Item {
  final String text;
  final ResolvedFont? f;
  final RStyle s;
  double w;
  final RImage? image;
  final RField? field;

  /// Baseline shift (positive = up).
  final double rise;
  final bool space, tab, br;
  double x = 0;
  _Item(
    this.text,
    this.f,
    this.s,
    this.w, {
    this.image,
    this.field,
    this.rise = 0,
    this.space = false,
    this.tab = false,
    this.br = false,
  });

  bool get isWordPart => !space && !tab && !br;
}

class _Line {
  final List<_Item> items;
  final double height, baseline, width;
  double offset; // alignment shift
  final bool last;
  final double extraPerSpace;
  _Line(
    this.items,
    this.height,
    this.baseline,
    this.width, {
    this.offset = 0,
    this.last = false,
    this.extraPerSpace = 0,
  });
}

sealed class _Laid {
  double get height;
}

class _LPara extends _Laid {
  final RPara p;
  final List<_Line> lines;
  final double width; // text area width the paragraph was laid in
  final double before, after;

  /// Complex-script paragraph drawn by the PDF library in one piece.
  final String? complexText;
  final ResolvedFont? complexFont;
  final double complexHeight;
  _LPara(
    this.p,
    this.lines,
    this.width,
    this.before,
    this.after, {
    this.complexText,
    this.complexFont,
    this.complexHeight = 0,
  });

  double get linesHeight =>
      complexText != null
          ? complexHeight
          : lines.fold<double>(0, (a, l) => a + l.height);
  @override
  double get height => before + linesHeight + after;
}

class _LCell {
  final RCell c;
  final int col, span;
  int rowSpan = 1;
  final List<_Laid> content;
  final double x, w;
  _LCell(this.c, this.col, this.span, this.content, this.x, this.w);
  double get contentHeight =>
      content.fold<double>(0, (a, b) => a + b.height) + c.padTop + c.padBottom;
}

class _LRow {
  final RRow r;
  final List<_LCell?> cells; // by grid column (null: covered)
  final List<_LCell> starts; // cells starting in this row
  double height;
  _LRow(this.r, this.cells, this.starts, this.height);
}

class _LTable extends _Laid {
  final RTable t;
  final List<double> cols;
  final List<_LRow> rows;
  final double x; // left offset inside the text area
  final int headerRows;
  _LTable(this.t, this.cols, this.rows, this.x, this.headerRows);
  double get width => cols.fold<double>(0, (a, b) => a + b);
  @override
  double get height => rows.fold<double>(0, (a, r) => a + r.height);
}

class _Engine {
  _Engine(this.pdf, this.fonts);
  final PdfDocument? pdf;
  final PdfFontBook fonts;

  final pages = <_Page>[];

  // Flow state.
  late _Page page;
  late RSection sec;
  int secIndex = 0;
  double y = 0, top = 0, bottom = 0, left = 0, width = 0;
  int column = 0;
  bool atTop = true;

  /// Where the current columns start (the body top, or below the part of
  /// the page a continuous section break left above them), and the lowest
  /// y any column reached.
  double colTop = 0, colMax = 0;

  void run(RDoc doc) {
    final sections =
        doc.sections.isEmpty ? [const RSection(blocks: [])] : doc.sections;
    for (var i = 0; i < sections.length; i++) {
      secIndex = i;
      final prev = i > 0 ? sec : sections[i];
      sec = sections[i];
      if (i > 0 &&
          sec.continuous &&
          pages.isNotEmpty &&
          (prev.pageWidth - sec.pageWidth).abs() < 1 &&
          (prev.pageHeight - sec.pageHeight).abs() < 1) {
        // Same page: start below everything placed so far.
        y = math.max(y, colMax);
        colTop = y;
        colMax = y;
        column = 0;
        width = _colWidth;
        left = sec.marginLeft;
        if (bottom - y < 24) _newPage(firstOfSection: true);
      } else {
        _newPage(firstOfSection: true);
      }
      _flow(sec.blocks);
      colMax = math.max(colMax, y);
    }
    _number();
    _render();
  }

  // ---------------------------------------------------------- pagination
  double _bodyTop(RSection s, bool first) {
    var t = s.marginTop;
    final h = _headerBlocks(s, first, pages.length + 1);
    if (h.isNotEmpty) {
      final laid = _layoutBlocks(h, s.pageWidth - s.marginLeft - s.marginRight);
      final hh = laid.fold<double>(0, (a, b) => a + b.height);
      t = math.max(t, s.headerDistance + hh);
    }
    return t;
  }

  double _bodyBottom(RSection s, bool first) {
    var b = s.pageHeight - s.marginBottom;
    final f = _footerBlocks(s, first, pages.length + 1);
    if (f.isNotEmpty) {
      final laid = _layoutBlocks(f, s.pageWidth - s.marginLeft - s.marginRight);
      final fh = laid.fold<double>(0, (a, b) => a + b.height);
      b = math.min(b, s.pageHeight - s.footerDistance - fh);
    }
    return b;
  }

  List<RBlock> _headerBlocks(RSection s, bool first, int n) {
    if (first && s.titlePage) return s.firstHeader ?? const [];
    if (n.isEven && s.evenHeader != null) return s.evenHeader!;
    return s.header;
  }

  List<RBlock> _footerBlocks(RSection s, bool first, int n) {
    if (first && s.titlePage) return s.firstFooter ?? const [];
    if (n.isEven && s.evenFooter != null) return s.evenFooter!;
    return s.footer;
  }

  double get _colWidth {
    final full = sec.pageWidth - sec.marginLeft - sec.marginRight;
    if (sec.columns <= 1) return full;
    return (full - sec.columnSpace * (sec.columns - 1)) / sec.columns;
  }

  void _newPage({bool firstOfSection = false}) {
    page = _Page(sec, secIndex, firstOfSection);
    pages.add(page);
    top = _bodyTop(sec, firstOfSection);
    bottom = _bodyBottom(sec, firstOfSection);
    if (bottom - top < 72) bottom = math.min(sec.pageHeight - 18, top + 72);
    column = 0;
    width = _colWidth;
    left = sec.marginLeft;
    y = top;
    colTop = top;
    colMax = top;
    atTop = true;
  }

  /// Next column, or a new page.
  void _break() {
    if (column + 1 < sec.columns) {
      colMax = math.max(colMax, y);
      column++;
      left = sec.marginLeft + column * (_colWidth + sec.columnSpace);
      y = colTop;
      atTop = true;
      return;
    }
    _newPage();
  }

  double get _room => bottom - y;

  void _flow(List<RBlock> blocks) {
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      switch (b) {
        case RPageBreak br:
          if (br.column) {
            _break();
          } else {
            _newPage();
          }
        case RPara p:
          if (p.pageBreakBefore && !atTop) _newPage();
          final laid = _layoutPara(p, width);
          // Keep with next: heading and the first line of what follows.
          var need = laid.height;
          if (p.keepNext && i + 1 < blocks.length) {
            need += _firstLineHeight(blocks[i + 1]);
          }
          if (need > _room &&
              !atTop &&
              need <= bottom - top &&
              (p.keepNext || laid.lines.length <= 2)) {
            _break();
          }
          _placePara(laid);
        case RTable t:
          final laid = _layoutTable(t, width);
          _placeTable(laid);
      }
    }
  }

  double _firstLineHeight(RBlock b) {
    if (b is RPara) {
      final l = _layoutPara(b, width);
      return l.before +
          (l.complexText != null
              ? l.complexHeight
              : (l.lines.isEmpty ? 0 : l.lines.first.height));
    }
    if (b is RTable) {
      final t = _layoutTable(b, width);
      return t.rows.isEmpty ? 0 : t.rows.first.height;
    }
    return 0;
  }

  void _placePara(_LPara lp) {
    final p = lp.p;
    final before = atTop ? 0.0 : lp.before;
    if (lp.complexText != null) {
      if (before + lp.complexHeight > _room && !atTop) _break();
      y += atTop ? 0 : lp.before;
      _floats(p, y);
      final x0 = left, y0 = y, w = lp.width;
      _decor(p, x0, y0, w, lp.complexHeight);
      final text = lp.complexText!, f = lp.complexFont!;
      final h = lp.complexHeight;
      final rtl = p.rtl || _rtlRe.hasMatch(text);
      final style = p.runs.firstOrNull?.style ?? p.markStyle;
      page.add(2, (g, c) {
        final fmt = PdfStringFormat(
          alignment: switch (p.align) {
            'center' => PdfTextAlignment.center,
            'right' => PdfTextAlignment.right,
            'both' => PdfTextAlignment.justify,
            _ => rtl ? PdfTextAlignment.right : PdfTextAlignment.left,
          },
          textDirection:
              rtl ? PdfTextDirection.rightToLeft : PdfTextDirection.none,
        )..complexScript = !rtl;
        g.drawString(
          text,
          f.font,
          brush: PdfSolidBrush(_pc(style.color ?? 0)),
          bounds: Rect.fromLTWH(
            x0 + p.indentLeft,
            y0,
            math.max(10, w - p.indentLeft - p.indentRight),
            h + 4,
          ),
          format: fmt,
        );
      });
      y += h + lp.after;
      atTop = false;
      return;
    }
    if (lp.lines.isEmpty) return;
    if (!atTop) {
      if (before + lp.lines.first.height > _room) {
        _break();
      } else {
        y += before;
      }
    }
    _floats(p, y);
    var segStart = y;
    var segX = left;
    var segH = 0.0;
    for (final line in lp.lines) {
      if (line.height > _room && !atTop) {
        _decor(p, segX, segStart, lp.width, segH, open: true);
        _break();
        segStart = y;
        segX = left;
        segH = 0;
      }
      _drawLine(line, p, left, y);
      y += line.height;
      segH += line.height;
      atTop = false;
    }
    _decor(p, segX, segStart, lp.width, segH);
    y += lp.after;
    if (y > bottom) y = bottom;
  }

  /// Paragraph shading and borders behind / around its lines.
  void _decor(
    RPara p,
    double x,
    double y0,
    double w,
    double h, {
    bool open = false,
  }) {
    if (p.shading == null && p.borders.isEmpty) return;
    final l = x + p.indentLeft - (p.borders.left?.space ?? 0);
    final r = x + w - p.indentRight + (p.borders.right?.space ?? 0);
    final t = y0 - (p.borders.top?.space ?? 0);
    final b = y0 + h + (p.borders.bottom?.space ?? 0);
    if (p.shading != null) {
      final fill = p.shading!;
      page.add(1, (g, c) {
        g.drawRectangle(
          brush: PdfSolidBrush(_pc(fill)),
          bounds: Rect.fromLTRB(l, t, r, b),
        );
      });
    }
    final bs = p.borders;
    page.add(2, (g, c) {
      if (bs.top != null) _hline(g, bs.top!, l, r, t);
      if (bs.bottom != null && !open) _hline(g, bs.bottom!, l, r, b);
      if (bs.left != null) _vline(g, bs.left!, l, t, b);
      if (bs.right != null) _vline(g, bs.right!, r, t, b);
    });
  }

  void _floats(RPara p, double paraTop) {
    for (final f in p.floats) {
      final s = sec;
      final contentW = s.pageWidth - s.marginLeft - s.marginRight;
      final contentH = s.pageHeight - s.marginTop - s.marginBottom;
      double x, yy;
      final baseX =
          f.relX == 'page' ? 0.0 : (f.relX == 'margin' ? s.marginLeft : left);
      final spanX =
          f.relX == 'page'
              ? s.pageWidth
              : (f.relX == 'margin' ? contentW : width);
      x = switch (f.alignX) {
        'center' => baseX + (spanX - f.width) / 2,
        'right' => baseX + spanX - f.width,
        'left' => baseX,
        _ => baseX + f.x,
      };
      final baseY =
          f.relY == 'page' ? 0.0 : (f.relY == 'margin' ? s.marginTop : paraTop);
      final spanY = f.relY == 'page' ? s.pageHeight : contentH;
      yy = switch (f.alignY) {
        'center' => baseY + (spanY - f.height) / 2,
        'bottom' => baseY + spanY - f.height,
        'top' => baseY,
        _ => baseY + f.y,
      };
      final rect = Rect.fromLTWH(x, yy, f.width, f.height);
      final z = f.behind ? 1 : 3;
      page.add(z, (g, c) => _drawFloat(g, c, f, rect));
    }
  }

  void _drawFloat(PdfGraphics g, _PageCtx c, RFloat f, Rect rect) {
    if (f.fill != null || f.line != null) {
      final brush = f.fill == null ? null : PdfSolidBrush(_pc(f.fill!));
      final pen = f.line == null ? null : _pen(f.line!);
      if (f.ellipse) {
        g.drawEllipse(rect, brush: brush, pen: pen);
      } else {
        g.drawRectangle(brush: brush, pen: pen, bounds: rect);
      }
    }
    if (f.image != null) _image(g, f.image!.bytes, rect);
    if (f.text.isNotEmpty) {
      final inner = rect.deflate(5);
      final laid = _layoutBlocks(f.text, math.max(10, inner.width));
      g.save();
      g.setClip(bounds: rect.inflate(2));
      _drawStack(laid, g, c, inner.left, inner.top);
      g.restore();
    }
  }

  void _placeTable(_LTable lt) {
    if (lt.rows.isEmpty) return;
    final header = lt.rows.take(lt.headerRows).toList();
    final headerH = header.fold<double>(0, (a, r) => a + r.height);
    var i = 0;
    var firstOnPage = true;
    while (i < lt.rows.length) {
      // A vertically merged group moves as one when it fits on a page.
      var groupEnd = i + 1;
      for (final c in lt.rows[i].starts) {
        groupEnd = math.max(groupEnd, i + c.rowSpan);
      }
      groupEnd = math.min(groupEnd, lt.rows.length);
      final groupH = [
        for (var k = i; k < groupEnd; k++) lt.rows[k].height,
      ].fold<double>(0, (a, b) => a + b);
      final full = bottom - top - (i >= lt.headerRows ? headerH : 0);
      if (groupH > _room && !atTop && groupH <= full) {
        _break();
        firstOnPage = true;
        if (i >= lt.headerRows && lt.headerRows > 0) {
          for (var h = 0; h < lt.headerRows; h++) {
            _drawRow(lt, h, left + lt.x, y, true);
            y += lt.rows[h].height;
          }
        }
      }
      final row = lt.rows[i];
      if (row.height > _room) {
        // Taller than the page: drawn in slices, one per page.
        var sliceTop = 0.0;
        while (sliceTop < row.height - 0.5) {
          final room = _room;
          final st = sliceTop, yy = y, x = left + lt.x, idx = i;
          final h = math.min(room, row.height - sliceTop);
          page.add(2, (g, c) {
            g.save();
            g.setClip(bounds: Rect.fromLTWH(x - 2, yy, lt.width + 4, h));
            _drawRowAt(lt, idx, g, c, x, yy - st, firstOnPage || st > 0);
            g.restore();
          });
          sliceTop += h;
          y += h;
          atTop = false;
          if (sliceTop < row.height - 0.5) _break();
        }
        i++;
        firstOnPage = false;
        continue;
      }
      _drawRow(lt, i, left + lt.x, y, firstOnPage);
      y += row.height;
      atTop = false;
      firstOnPage = false;
      i++;
    }
    y += 0;
  }

  void _drawRow(_LTable lt, int i, double x, double yy, bool topEdge) {
    page.add(2, (g, c) => _drawRowAt(lt, i, g, c, x, yy, topEdge));
  }

  // ------------------------------------------------------------ drawing
  void _drawRowAt(
    _LTable lt,
    int ri,
    PdfGraphics g,
    _PageCtx ctx,
    double x,
    double y0,
    bool topEdge,
  ) {
    final row = lt.rows[ri];
    final t = lt.t;
    for (final cell in row.starts) {
      var h = 0.0;
      for (var k = ri; k < ri + cell.rowSpan && k < lt.rows.length; k++) {
        h += lt.rows[k].height;
      }
      final rect = Rect.fromLTWH(x + cell.x, y0, cell.w, h);
      if (cell.c.fill != null) {
        g.drawRectangle(brush: PdfSolidBrush(_pc(cell.c.fill!)), bounds: rect);
      }
      final ch = cell.content.fold<double>(0, (a, b) => a + b.height);
      final inner = h - cell.c.padTop - cell.c.padBottom;
      final dy = switch (cell.c.vAlign) {
        'center' => math.max(0.0, (inner - ch) / 2),
        'bottom' => math.max(0.0, inner - ch),
        _ => 0.0,
      };
      _drawStack(
        cell.content,
        g,
        ctx,
        rect.left + cell.c.padLeft,
        rect.top + cell.c.padTop + dy,
      );
      // Borders: the cell's own, else the table's (outer or inside).
      final lastCol = cell.col + cell.span >= lt.cols.length;
      final lastRow = ri + cell.rowSpan >= lt.rows.length;
      final b = cell.c.borders;
      final tb = t.borders;
      final topB = b.top ?? (ri == 0 || topEdge ? tb.top : tb.insideH);
      final botB = b.bottom ?? (lastRow ? tb.bottom : tb.insideH);
      final leftB = b.left ?? (cell.col == 0 ? tb.left : tb.insideV);
      final rightB = b.right ?? (lastCol ? tb.right : tb.insideV);
      if (topB != null) _hline(g, topB, rect.left, rect.right, rect.top);
      if (botB != null) _hline(g, botB, rect.left, rect.right, rect.bottom);
      if (leftB != null) _vline(g, leftB, rect.left, rect.top, rect.bottom);
      if (rightB != null) _vline(g, rightB, rect.right, rect.top, rect.bottom);
    }
  }

  PdfPen _pen(RBorder b) {
    final pen = PdfPen(_pc(b.color), width: math.max(0.25, b.width));
    if (b.style == 'dashed') pen.dashStyle = PdfDashStyle.dash;
    if (b.style == 'dotted') pen.dashStyle = PdfDashStyle.dot;
    return pen;
  }

  void _hline(PdfGraphics g, RBorder b, double x0, double x1, double yy) {
    if (b.width <= 0) return;
    final pen = _pen(b);
    if (b.style == 'double') {
      final d = math.max(0.75, b.width);
      g.drawLine(pen, Offset(x0, yy - d), Offset(x1, yy - d));
      g.drawLine(pen, Offset(x0, yy + d), Offset(x1, yy + d));
    } else {
      g.drawLine(pen, Offset(x0, yy), Offset(x1, yy));
    }
  }

  void _vline(PdfGraphics g, RBorder b, double xx, double y0, double y1) {
    if (b.width <= 0) return;
    final pen = _pen(b);
    if (b.style == 'double') {
      final d = math.max(0.75, b.width);
      g.drawLine(pen, Offset(xx - d, y0), Offset(xx - d, y1));
      g.drawLine(pen, Offset(xx + d, y0), Offset(xx + d, y1));
    } else {
      g.drawLine(pen, Offset(xx, y0), Offset(xx, y1));
    }
  }

  /// Blocks of a cell, text box or header drawn top to bottom.
  void _drawStack(
    List<_Laid> laid,
    PdfGraphics g,
    _PageCtx ctx,
    double x,
    double y0,
  ) {
    var yy = y0;
    for (final b in laid) {
      switch (b) {
        case _LPara lp:
          yy += lp.before;
          if (lp.complexText != null) {
            final p = lp.p;
            final rtl = p.rtl || _rtlRe.hasMatch(lp.complexText!);
            final st = p.runs.firstOrNull?.style ?? p.markStyle;
            g.drawString(
              lp.complexText!,
              lp.complexFont!.font,
              brush: PdfSolidBrush(_pc(st.color ?? 0)),
              bounds: Rect.fromLTWH(
                x + p.indentLeft,
                yy,
                math.max(10, lp.width - p.indentLeft - p.indentRight),
                lp.complexHeight + 4,
              ),
              format: PdfStringFormat(
                alignment: switch (p.align) {
                  'center' => PdfTextAlignment.center,
                  'right' => PdfTextAlignment.right,
                  _ => rtl ? PdfTextAlignment.right : PdfTextAlignment.left,
                },
                textDirection:
                    rtl ? PdfTextDirection.rightToLeft : PdfTextDirection.none,
              )..complexScript = !rtl,
            );
            yy += lp.complexHeight;
          } else {
            final start = yy;
            if (lp.p.shading != null) {
              g.drawRectangle(
                brush: PdfSolidBrush(_pc(lp.p.shading!)),
                bounds: Rect.fromLTWH(
                  x + lp.p.indentLeft,
                  start,
                  lp.width - lp.p.indentLeft - lp.p.indentRight,
                  lp.linesHeight,
                ),
              );
            }
            for (final line in lp.lines) {
              _paintLine(g, ctx, line, lp.p, x, yy);
              yy += line.height;
            }
            final bs = lp.p.borders;
            final l = x + lp.p.indentLeft, r = x + lp.width - lp.p.indentRight;
            if (bs.top != null) _hline(g, bs.top!, l, r, start);
            if (bs.bottom != null) _hline(g, bs.bottom!, l, r, yy);
          }
          yy += lp.after;
        case _LTable lt:
          for (var i = 0; i < lt.rows.length; i++) {
            _drawRowAt(lt, i, g, ctx, x + lt.x, yy, i == 0);
            yy += lt.rows[i].height;
          }
      }
    }
  }

  void _drawLine(_Line line, RPara p, double x, double yy) {
    page.add(2, (g, c) => _paintLine(g, c, line, p, x, yy));
  }

  void _paintLine(
    PdfGraphics g,
    _PageCtx ctx,
    _Line line,
    RPara p,
    double x0,
    double y0,
  ) {
    final base = y0 + line.baseline;
    final ox = x0 + line.offset;
    // Highlights first (behind the text).
    for (final it in line.items) {
      if (it.s.highlight == null || it.br) continue;
      final f = it.f;
      final asc = f?.ascent ?? it.s.size;
      final desc = f?.descent ?? it.s.size * 0.25;
      g.drawRectangle(
        brush: PdfSolidBrush(_pc(it.s.highlight!)),
        bounds: Rect.fromLTRB(
          ox + it.x,
          base - it.rise - asc * 0.92,
          ox + it.x + it.w,
          base - it.rise + desc,
        ),
      );
    }
    for (final it in line.items) {
      if (it.s.hidden) continue;
      if (it.image != null) {
        _image(
          g,
          it.image!.bytes,
          Rect.fromLTWH(
            ox + it.x,
            base - it.image!.height,
            it.w,
            it.image!.height,
          ),
        );
        continue;
      }
      if (it.space || it.tab || it.br || it.f == null) {
        if (it.tab && it.text.isNotEmpty) {
          // Tab leader dots.
          _drawText(
            g,
            it.text,
            it.f ?? fonts.primary(null, it.s.size),
            it.s,
            ox + it.x,
            base,
          );
        }
        continue;
      }
      var text = it.text;
      if (it.field == RField.page) text = '${ctx.number}';
      if (it.field == RField.pages) text = '${ctx.total}';
      _drawText(g, text, it.f!, it.s, ox + it.x, base - it.rise);
    }
    // Underline / strikethrough, joined across the spaces between words.
    void decorate(
      bool Function(RStyle) on,
      double Function(_Item) yOf, {
      bool doubled = false,
    }) {
      var i = 0;
      final items = line.items;
      while (i < items.length) {
        if (!items[i].isWordPart || !on(items[i].s) || items[i].s.hidden) {
          i++;
          continue;
        }
        var j = i;
        var last = i;
        while (j + 1 < items.length &&
            (on(items[j + 1].s) || items[j + 1].space) &&
            !items[j + 1].br) {
          j++;
          if (items[j].isWordPart && on(items[j].s)) last = j;
        }
        final a = items[i], b = items[last];
        final size = a.s.size;
        final yy = yOf(a);
        final pen = PdfPen(
          _pc(a.s.color ?? 0),
          width: math.max(0.5, size * 0.055),
        );
        g.drawLine(pen, Offset(ox + a.x, yy), Offset(ox + b.x + b.w, yy));
        if (doubled) {
          final d = math.max(1.2, size * 0.1);
          g.drawLine(
            pen,
            Offset(ox + a.x, yy + d),
            Offset(ox + b.x + b.w, yy + d),
          );
        }
        i = last + 1;
      }
    }

    decorate(
      (s) => s.underline && !s.doubleUnderline,
      (it) => base - it.rise + it.s.size * 0.12,
    );
    decorate(
      (s) => s.doubleUnderline,
      (it) => base - it.rise + it.s.size * 0.1,
      doubled: true,
    );
    decorate((s) => s.strike, (it) => base - it.rise - it.s.size * 0.27);
    // Links.
    for (final it in line.items) {
      final link = it.s.link;
      if (link == null || !it.isWordPart) continue;
      if (!link.startsWith('http') && !link.startsWith('mailto:')) continue;
      try {
        final f = it.f;
        final r = Rect.fromLTRB(
          ox + it.x,
          base - (f?.ascent ?? it.s.size),
          ox + it.x + it.w,
          base + (f?.descent ?? 2),
        );
        if (identical(g, ctx.page.graphics)) {
          final a = PdfUriAnnotation(bounds: r, uri: link);
          a.border = PdfAnnotationBorder(0);
          ctx.page.annotations.add(a);
        }
      } catch (_) {}
    }
  }

  void _drawText(
    PdfGraphics g,
    String text,
    ResolvedFont f,
    RStyle s,
    double x,
    double baseline,
  ) {
    try {
      g.drawString(
        text,
        f.font,
        brush: PdfSolidBrush(_pc(s.color ?? 0)),
        bounds: Rect.fromLTWH(x, baseline - f.ascent, 0, 0),
        format:
            s.spacing != 0
                ? (PdfStringFormat()..characterSpacing = s.spacing)
                : null,
      );
    } catch (_) {}
  }

  void _image(PdfGraphics g, Uint8List bytes, Rect r) {
    final b = RichPdf.drawable(bytes);
    if (b == null) {
      g.drawRectangle(
        pen: PdfPen(PdfColor(200, 200, 200), width: 0.5),
        bounds: r,
      );
      return;
    }
    try {
      g.drawImage(PdfBitmap(b), r);
    } catch (_) {}
  }

  // ------------------------------------------------------- measuring
  List<_Laid> _layoutBlocks(List<RBlock> blocks, double w) {
    final out = <_Laid>[];
    for (final b in blocks) {
      switch (b) {
        case RPara p:
          out.add(_layoutPara(p, w));
        case RTable t:
          out.add(_layoutTable(t, w));
        case RPageBreak _:
          break;
      }
    }
    return out;
  }

  final _paraCache = Expando<Map<double, _LPara>>();

  _LPara _layoutPara(RPara p, double w) {
    final cache = _paraCache[p] ??= {};
    final hit = cache[w];
    if (hit != null) return hit;
    final r = _layoutParaRaw(p, w);
    if (!p.runs.any((x) => x.field != null)) cache[w] = r;
    return r;
  }

  _LPara _layoutParaRaw(RPara p, double w) {
    final raw = p.text;
    if (_complexRe.hasMatch(raw)) {
      final text =
          p.label != null && p.label!.isNotEmpty ? '${p.label} $raw' : raw;
      final st =
          p.runs
              .firstWhere(
                (r) => r.text.trim().isNotEmpty,
                orElse: () => RRun('', p.markStyle),
              )
              .style;
      // The font that has most of the paragraph's characters.
      final pieces = fonts.split(
        text,
        st.font,
        st.size,
        bold: st.bold,
        italic: st.italic,
      );
      var best = pieces.first.$2;
      var bestLen = -1;
      final byFont = <ResolvedFont, int>{};
      for (final (t, f) in pieces) {
        final n = (byFont[f] ?? 0) + t.trim().length;
        byFont[f] = n;
        if (n > bestLen && _complexRe.hasMatch(t)) {
          bestLen = n;
          best = f;
        }
      }
      final rtl = p.rtl || _rtlRe.hasMatch(text);
      final inner = math.max(10.0, w - p.indentLeft - p.indentRight);
      double h;
      try {
        h =
            best.font
                .measureString(
                  text,
                  layoutArea: Size(inner, 0),
                  format: PdfStringFormat(
                    textDirection:
                        rtl
                            ? PdfTextDirection.rightToLeft
                            : PdfTextDirection.none,
                  )..complexScript = !rtl,
                )
                .height;
      } catch (_) {
        h = best.lineHeight * (text.split('\n').length);
      }
      final lineH = best.lineHeight * (p.lineRule == 'auto' ? p.line : 1);
      h = math.max(
        h * (p.lineRule == 'auto' ? math.max(1.0, p.line) : 1),
        lineH,
      );
      return _LPara(
        p,
        const [],
        w,
        p.spaceBefore,
        p.spaceAfter,
        complexText: text,
        complexFont: best,
        complexHeight: h + 2,
      );
    }

    // Items.
    final items = <_Item>[];
    for (final run in p.runs) {
      final s = run.style;
      if (run.image != null) {
        final im = run.image!;
        var iw = im.width, ih = im.height;
        final maxW = math.max(10.0, w - p.indentLeft - p.indentRight);
        if (iw > maxW) {
          ih = ih * maxW / iw;
          iw = maxW;
        }
        items.add(
          _Item('', null, s, iw, image: RImage(im.bytes, iw, ih, alt: im.alt)),
        );
        continue;
      }
      var size = s.size;
      var rise = 0.0;
      if (s.vertAlign != 0) {
        size = s.size * 0.65;
        rise = s.vertAlign > 0 ? s.size * 0.33 : -s.size * 0.14;
      }
      var t =
          run.field == RField.page
              ? '99'
              : run.field == RField.pages
              ? '99'
              : run.text;
      if (s.caps || s.smallCaps) t = t.toUpperCase();
      if (s.smallCaps && !s.caps) size *= 0.85;
      if (run.field != null) {
        final f = fonts.primary(s.font, size, bold: s.bold, italic: s.italic);
        items.add(
          _Item(t, f, s, fonts.width(t, f), field: run.field, rise: rise),
        );
        continue;
      }
      final tokens = RegExp(r'\n|\t| +|[^ \t\n]+').allMatches(t);
      for (final m in tokens) {
        final tok = m.group(0)!;
        if (tok == '\n') {
          items.add(_Item('', fonts.primary(s.font, size), s, 0, br: true));
        } else if (tok == '\t') {
          items.add(_Item('', fonts.primary(s.font, size), s, 0, tab: true));
        } else if (tok.startsWith(' ')) {
          final f = fonts.primary(s.font, size, bold: s.bold, italic: s.italic);
          final sw = _spaceWidth(f) + s.spacing;
          items.add(_Item(tok, f, s, sw * tok.length, space: true));
        } else {
          for (final (piece, f) in fonts.split(
            tok,
            s.font,
            size,
            bold: s.bold,
            italic: s.italic,
          )) {
            final pw = fonts.width(piece, f) + s.spacing * piece.length;
            items.add(_Item(piece, f, s, pw, rise: rise));
          }
        }
      }
    }

    final textW = math.max(10.0, w - p.indentLeft - p.indentRight);
    final lines = <_Line>[];
    final mark = p.markStyle;
    final markFont = fonts.primary(
      mark.font,
      mark.size,
      bold: mark.bold,
      italic: mark.italic,
    );

    // Label (list number / bullet) in the hanging indent.
    _Item? label;
    if (p.label != null && p.label!.isNotEmpty) {
      final ls = p.labelStyle ?? mark;
      final pieces = fonts.split(
        p.label!,
        ls.font,
        ls.size,
        bold: ls.bold,
        italic: ls.italic,
      );
      final f = pieces.first.$2;
      label = _Item(p.label!, f, ls, fonts.width(p.label!, f));
    }

    var i = 0;
    var first = true;
    while (i < items.length || (lines.isEmpty && first)) {
      final start = first ? p.firstLine : 0.0;
      // Text starts at [start] (relative to indentLeft); avail = textW - start.
      final lineItems = <_Item>[];
      var x = start;
      if (first && label != null) {
        final lx = p.firstLine < 0 ? p.firstLine : start;
        label.x = lx;
        lineItems.add(label);
        var after = lx + label.w;
        if (p.firstLine < 0 && after < 0) {
          x = 0; // text at the indent: the hanging area acts as a tab
        } else {
          // Next default tab after the label.
          final tabs =
              p.tabs
                  .map((t) => t.pos - p.indentLeft)
                  .where((t) => t > after + 1)
                  .toList()
                ..sort();
          x = tabs.isNotEmpty ? tabs.first : _nextDefaultTab(after + 1, p);
          if (p.firstLine < 0 && x > 0 && after < 0) x = 0;
        }
      }
      var lastBreakable = -1; // index in lineItems after which we may break
      var forced = false;
      while (i < items.length) {
        final it = items[i];
        if (it.br) {
          i++;
          forced = true;
          break;
        }
        if (it.space) {
          it.x = x;
          lineItems.add(it);
          x += it.w;
          lastBreakable = lineItems.length - 1;
          i++;
          continue;
        }
        if (it.tab) {
          final tabW = _tabWidth(items, i, x, p, textW);
          if (tabW == null) {
            // No stop left on this line.
            if (lineItems.isNotEmpty) break;
            it.w = _spaceWidth(it.f!);
          } else {
            it.w = tabW.$1;
          }
          final leader = tabW?.$2 ?? 'none';
          final lead =
              leader == 'dot'
                  ? '.'
                  : leader == 'hyphen'
                  ? '-'
                  : leader == 'underscore'
                  ? '_'
                  : '';
          final tabItem = _Item(
            lead.isEmpty
                ? ''
                : lead *
                    math.max(
                      0,
                      (it.w / math.max(1, fonts.width(lead, it.f!))).floor() -
                          1,
                    ),
            it.f,
            it.s,
            it.w,
            tab: true,
          );
          tabItem.x = x;
          lineItems.add(tabItem);
          x += it.w;
          lastBreakable = lineItems.length - 1;
          i++;
          continue;
        }
        // A word: this item and the word parts right after it.
        var j = i;
        var ww = 0.0;
        while (j < items.length && items[j].isWordPart) {
          ww += items[j].w;
          j++;
        }
        if (x + ww > textW + 0.01 &&
            lineItems.any((e) => e.isWordPart && e != label)) {
          break; // wrap before this word
        }
        if (x + ww > textW + 0.01 && ww > textW - math.max(0, start)) {
          // A word longer than the line: break it by characters.
          for (var k = i; k < j; k++) {
            final part = items[k];
            if (part.image != null ||
                x + part.w <= textW ||
                part.text.length <= 1) {
              part.x = x;
              lineItems.add(part);
              x += part.w;
              continue;
            }
            var cut = part.text.length;
            while (cut > 1 &&
                x + fonts.width(part.text.substring(0, cut), part.f!) > textW) {
              cut--;
            }
            final head = _Item(
              part.text.substring(0, cut),
              part.f,
              part.s,
              fonts.width(part.text.substring(0, cut), part.f!),
              rise: part.rise,
            );
            final tail = _Item(
              part.text.substring(cut),
              part.f,
              part.s,
              fonts.width(part.text.substring(cut), part.f!),
              rise: part.rise,
            );
            head.x = x;
            lineItems.add(head);
            x += head.w;
            items[k] = tail;
            i = k;
            j = -1;
            break;
          }
          if (j == -1) break;
          i = j;
          continue;
        }
        for (var k = i; k < j; k++) {
          items[k].x = x;
          lineItems.add(items[k]);
          x += items[k].w;
        }
        i = j;
      }
      // Trailing spaces do not count.
      while (lineItems.isNotEmpty && lineItems.last.space) {
        lineItems.removeLast();
      }
      final contentW =
          lineItems.isEmpty
              ? 0.0
              : lineItems.map((e) => e.x + e.w).reduce(math.max);
      final isLast = i >= items.length;
      lines.add(
        _finishLine(
          lineItems,
          p,
          markFont,
          contentW,
          textW,
          start,
          last: isLast || forced,
          firstLine: first,
        ),
      );
      first = false;
      if (isLast) break;
      if (lastBreakable < 0 && i < items.length && lineItems.isEmpty) {
        i++; // safety: never loop forever
      }
    }
    return _LPara(p, lines, w, p.spaceBefore, p.spaceAfter);
  }

  double _spaceWidth(ResolvedFont f) {
    final w = fonts.width('a a', f) - fonts.width('aa', f);
    return w > 0 ? w : f.font.size * 0.25;
  }

  double _nextDefaultTab(double x, RPara p) {
    final d = p.defaultTab <= 0 ? 36.0 : p.defaultTab;
    // Default stops count from the margin, x counts from indentLeft.
    final abs = x + p.indentLeft;
    final next = ((abs / d).floor() + 1) * d;
    return next - p.indentLeft;
  }

  /// Width of the tab at [i] starting at [x], and its leader; null when no
  /// stop is left on the line.
  (double, String)? _tabWidth(
    List<_Item> items,
    int i,
    double x,
    RPara p,
    double textW,
  ) {
    final stops =
        p.tabs
            .map((t) => (t.pos - p.indentLeft, t))
            .where((e) => e.$1 > x + 0.5)
            .toList()
          ..sort((a, b) => a.$1.compareTo(b.$1));
    // Hanging indent acts as a stop.
    if (p.firstLine < 0 && x < 0) return (-x, 'none');
    if (stops.isEmpty) {
      final next = _nextDefaultTab(x + 0.5, p);
      if (next > textW + 1) return null;
      return (next - x, 'none');
    }
    final (pos, tab) = stops.first;
    // Text after the tab up to the next tab / line break.
    var seg = 0.0;
    var beforeDot = 0.0;
    var seenDot = false;
    for (var k = i + 1; k < items.length; k++) {
      final it = items[k];
      if (it.tab || it.br) break;
      seg += it.w;
      if (!seenDot && it.text.contains('.')) {
        seenDot = true;
        final d = it.text.indexOf('.');
        if (it.f != null)
          beforeDot += fonts.width(it.text.substring(0, d), it.f!);
      } else if (!seenDot) {
        beforeDot += it.w;
      }
    }
    final w = switch (tab.align) {
      'right' => pos - x - seg,
      'center' => pos - x - seg / 2,
      'decimal' => pos - x - (seenDot ? beforeDot : seg),
      _ => pos - x,
    };
    return (math.max(0.0, w), tab.leader);
  }

  _Line _finishLine(
    List<_Item> items,
    RPara p,
    ResolvedFont markFont,
    double contentW,
    double textW,
    double start, {
    required bool last,
    required bool firstLine,
  }) {
    var natural = 0.0, asc = 0.0, desc = 0.0;
    var imgH = 0.0;
    for (final it in items) {
      if (it.image != null) {
        imgH = math.max(imgH, it.image!.height);
        continue;
      }
      final f = it.f;
      if (f == null) continue;
      natural = math.max(natural, f.lineHeight);
      asc = math.max(asc, f.ascent + math.max(0, it.rise));
      desc = math.max(desc, f.descent - math.min(0, it.rise));
    }
    if (natural == 0) {
      natural = markFont.lineHeight;
      asc = markFont.ascent;
      desc = markFont.descent;
    }
    double h;
    switch (p.lineRule) {
      case 'exact':
        h = p.line;
      case 'atLeast':
        h = math.max(p.line, math.max(natural, imgH + desc));
      default:
        h = math.max(natural * p.line, imgH + desc * p.line);
    }
    // Baseline: descent at the bottom of the line box.
    final baseline = math.max(
      math.min(h - desc * (p.lineRule == 'auto' ? 1 : 0.8), h),
      imgH > 0 ? imgH : math.min(asc, h),
    );
    var offset = p.indentLeft;
    var extra = 0.0;
    final free = textW - contentW;
    final rtlish = p.rtl;
    var align = p.align;
    if (rtlish && align == 'left') align = 'right';
    if (align == 'center') {
      offset += math.max(0, free / 2) + (firstLine ? 0 : 0);
    } else if (align == 'right') {
      offset += math.max(0, free);
    } else if (align == 'both' && !last && free > 0) {
      final spaces = items.where((e) => e.space).toList();
      if (spaces.isNotEmpty) {
        extra = free / spaces.length;
        var shift = 0.0;
        for (final it in items) {
          it.x += shift;
          if (it.space) {
            it.w += extra;
            shift += extra;
          }
        }
      }
    }
    return _Line(
      items,
      h,
      baseline,
      contentW,
      offset: offset,
      last: last,
      extraPerSpace: extra,
    );
  }

  _LTable _layoutTable(RTable t, double avail) {
    var cols = t.grid.where((g) => g > 0).toList();
    final nCols = t.rows.fold<int>(
      0,
      (m, r) => math.max(m, r.cells.fold<int>(0, (a, c) => a + c.span)),
    );
    if (cols.length < nCols) {
      final have = cols.fold<double>(0, (a, b) => a + b);
      final left = math.max(avail - have, 20.0 * (nCols - cols.length));
      final each = left / math.max(1, nCols - cols.length);
      cols = [...cols, for (var k = cols.length; k < nCols; k++) each];
    }
    if (cols.isEmpty) cols = [avail];
    var total = cols.fold<double>(0, (a, b) => a + b);
    double? target;
    if (t.widthPct != null && t.widthPct! > 0) target = avail * t.widthPct!;
    if (t.width != null && t.width! > 0) target = t.width;
    final maxW =
        math.max(avail - t.indent, 40.0) +
        (sec.marginRight * 0.9); // Word lets tables run into the margin
    if (target != null && (total - target).abs() > 1) {
      cols = [for (final c in cols) c * target / total];
      total = target;
    }
    if (total > maxW) {
      cols = [for (final c in cols) c * maxW / total];
      total = maxW;
    }
    final x = switch (t.align) {
      'center' => math.max(0.0, (avail - total) / 2),
      'right' => math.max(0.0, avail - total),
      _ => t.indent,
    };
    final colX = <double>[0];
    for (final c in cols) {
      colX.add(colX.last + c);
    }
    final rows = <_LRow>[];
    final open = <int, _LCell>{}; // column -> cell that is merging down
    for (final r in t.rows) {
      final byCol = List<_LCell?>.filled(cols.length, null);
      final starts = <_LCell>[];
      var col = 0;
      for (final c in r.cells) {
        if (col >= cols.length) break;
        final span = c.span.clamp(1, cols.length - col);
        if (c.vMerge == 'continue' && open[col] != null) {
          open[col]!.rowSpan++;
          col += span;
          continue;
        }
        final cx = colX[col];
        final cw = colX[col + span] - cx;
        final inner = math.max(4.0, cw - c.padLeft - c.padRight);
        final cell = _LCell(
          c,
          col,
          span,
          _layoutBlocks(c.blocks, inner),
          cx,
          cw,
        );
        for (var k = col; k < col + span; k++) {
          byCol[k] = cell;
          open.remove(k);
        }
        if (c.vMerge == 'restart') open[col] = cell;
        starts.add(cell);
        col += span;
      }
      var h = 0.0;
      for (final c in starts) {
        if (c.c.vMerge != 'restart') h = math.max(h, c.contentHeight);
      }
      if (starts.isEmpty) h = 0;
      if (r.heightRule == 'exact' && r.height > 0) {
        h = r.height;
      } else {
        h = math.max(h, r.height);
      }
      if (h <= 0) h = 14;
      rows.add(_LRow(r, byCol, starts, h));
    }
    // Merged cells taller than their rows grow the last row they cover.
    for (var i = 0; i < rows.length; i++) {
      for (final c in rows[i].starts) {
        if (c.rowSpan <= 1 && c.c.vMerge != 'restart') continue;
        final end = math.min(rows.length, i + c.rowSpan);
        var have = 0.0;
        for (var k = i; k < end; k++) {
          have += rows[k].height;
        }
        final need = c.contentHeight;
        if (need > have) rows[end - 1].height += need - have;
      }
    }
    var headers = 0;
    while (headers < t.rows.length && t.rows[headers].header) {
      headers++;
    }
    if (headers == t.rows.length) headers = 0;
    return _LTable(t, cols, rows, x, headers);
  }

  // ------------------------------------------------------- final pass
  void _number() {
    var n = 0;
    var lastSec = -1;
    for (final pg in pages) {
      if (pg.secIndex != lastSec) {
        lastSec = pg.secIndex;
        if (pg.sec.pageStart != null) n = pg.sec.pageStart! - 1;
      }
      pg.number = ++n;
    }
  }

  void _render() {
    PdfSection? cur;
    var curKey = '';
    for (var pi = 0; pi < pages.length; pi++) {
      final pg = pages[pi];
      final s = pg.sec;
      final key = '${s.pageWidth}x${s.pageHeight}';
      if (cur == null || key != curKey || pg.firstOfSection) {
        cur = pdf!.sections!.add();
        curKey = key;
        cur.pageSettings.margins.all = 0;
        cur.pageSettings.size = Size(s.pageWidth, s.pageHeight);
        cur.pageSettings.orientation =
            s.pageWidth > s.pageHeight
                ? PdfPageOrientation.landscape
                : PdfPageOrientation.portrait;
        cur.pageSettings.size = Size(s.pageWidth, s.pageHeight);
      }
      final page = cur.pages.add();
      final g = page.graphics;
      final ctx = _PageCtx(page, pg.number, pages.length);
      if (s.background != null) {
        g.drawRectangle(
          brush: PdfSolidBrush(_pc(s.background!)),
          bounds: Rect.fromLTWH(0, 0, s.pageWidth, s.pageHeight),
        );
      }
      // Header and footer (behind the body, laid out with this page's
      // number).
      sec = s;
      final cw = s.pageWidth - s.marginLeft - s.marginRight;
      final hb = _headerBlocks(s, pg.firstOfSection, pg.number);
      if (hb.isNotEmpty) {
        _drawStack(
          _layoutBlocks(hb, cw),
          g,
          ctx,
          s.marginLeft,
          s.headerDistance,
        );
      }
      final fb = _footerBlocks(s, pg.firstOfSection, pg.number);
      if (fb.isNotEmpty) {
        final laid = _layoutBlocks(fb, cw);
        final fh = laid.fold<double>(0, (a, b) => a + b.height);
        _drawStack(
          laid,
          g,
          ctx,
          s.marginLeft,
          s.pageHeight - s.footerDistance - fh,
        );
      }
      // Stable: by layer, then in the order they were added.
      final idx = [for (var k = 0; k < pg.ops.length; k++) k]..sort((a, b) {
        final d = pg.ops[a].$1.compareTo(pg.ops[b].$1);
        return d != 0 ? d : a.compareTo(b);
      });
      for (final k in idx) {
        final op = pg.ops[k].$2;
        try {
          op(g, ctx);
        } catch (_) {}
      }
    }
  }
}
