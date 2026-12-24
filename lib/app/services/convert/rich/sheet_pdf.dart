import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../../office/sheet_model.dart';
import '../../office/styled_sheet.dart';
import 'doc_fonts.dart';
import 'rich_model.dart' show RBorder;
import 'rich_pdf.dart';

/// Prints a styled workbook the way Excel does: each sheet on pages of its
/// paper size and orientation (or landscape when a sheet is wider than a
/// portrait page and the file does not say), scaled by its print scale or
/// fit-to-page setting (wide sheets are shrunk to the page width when that
/// keeps them readable, otherwise split down-then-over), column widths and
/// row heights, merged cells, fills, borders, fonts, colours, alignment,
/// wrapping and overflow into empty neighbours, number formats, pictures,
/// and the sheet's header / footer. Sheets with no borders at all get
/// light gridlines so the table still reads as a table. A bookmark per
/// sheet. Pure Dart.
class SheetPdf {
  SheetPdf._();

  static Uint8List build(
    XWorkbook wb, {
    DocFontKit kit = DocFontKit.empty,
    String title = '',
    String fileName = '',
  }) {
    final pdf = PdfDocument();
    pdf.pageSettings.margins.all = 0;
    if (title.isNotEmpty) pdf.documentInformation.title = title;
    final fonts = PdfFontBook(kit);
    final jobs = <_PageJob>[];
    for (final s in wb.sheets) {
      jobs.addAll(_plan(_autoRows(s, wb.styles, fonts), wb.styles));
    }
    if (jobs.isEmpty) {
      final page = pdf.pages.add();
      page.graphics.drawString(
        'This workbook is empty.',
        PdfStandardFont(PdfFontFamily.helvetica, 12),
        bounds: const Rect.fromLTWH(48, 48, 400, 40),
      );
    }
    PdfSection? sec;
    String? key;
    XSheetStyled? lastSheet;
    var sheetPage = 0;
    final sheetTotals = <XSheetStyled, int>{};
    for (final j in jobs) {
      sheetTotals[j.sheet] = (sheetTotals[j.sheet] ?? 0) + 1;
    }
    for (var i = 0; i < jobs.length; i++) {
      final j = jobs[i];
      final k = '${j.pw}x${j.ph}';
      if (sec == null || k != key) {
        sec = pdf.sections!.add();
        key = k;
        sec.pageSettings.margins.all = 0;
        sec.pageSettings.size = Size(j.pw, j.ph);
        sec.pageSettings.orientation =
            j.pw > j.ph
                ? PdfPageOrientation.landscape
                : PdfPageOrientation.portrait;
        sec.pageSettings.size = Size(j.pw, j.ph);
      }
      final page = sec.pages.add();
      if (!identical(lastSheet, j.sheet)) {
        lastSheet = j.sheet;
        sheetPage = 0;
        try {
          final bm = pdf.bookmarks.add(j.sheet.name);
          bm.destination = PdfDestination(page);
        } catch (_) {}
      }
      sheetPage++;
      _draw(page.graphics, j, wb.styles, fonts);
      _headerFooter(
        page.graphics,
        j,
        fonts,
        page: sheetPage,
        pages: sheetTotals[j.sheet] ?? 1,
        fileName: fileName,
      );
    }
    final out = Uint8List.fromList(pdf.saveSync());
    pdf.dispose();
    return out;
  }

  // ------------------------------------------------------------ planning
  /// Rows without a stored height grow to fit wrapped text and big fonts,
  /// as Excel's automatic row height does.
  static XSheetStyled _autoRows(
    XSheetStyled s,
    List<XStyle> styles,
    PdfFontBook fonts,
  ) {
    final need = <int, double>{};
    s.cells.forEach((k, v) {
      final r = k ~/ 100000, c = k % 100000;
      if (s.rowHeights.containsKey(r) || v.text.isEmpty) return;
      final st = v.style < styles.length ? styles[v.style] : const XStyle();
      final f = fonts.primary(
        st.font,
        st.size,
        bold: st.bold,
        italic: st.italic,
      );
      var lines = 1;
      if (st.wrap) {
        final merged = s.merges.any((m) => m.contains(r, c));
        if (merged) return;
        final inner = s.colW(c) - 4 - st.indent * 7.5;
        for (final para in v.text.split('\n')) {
          var cur = '';
          var n = 1;
          for (final wd in para.split(' ')) {
            final cand = cur.isEmpty ? wd : '$cur $wd';
            if (cur.isNotEmpty && _width(fonts, cand, st, st.size) > inner) {
              n++;
              cur = wd;
            } else {
              cur = cand;
            }
          }
          lines += n;
        }
        lines -= 1;
      }
      final h = f.lineHeight * lines + 3;
      if (h > (need[r] ?? 0)) need[r] = h;
    });
    if (need.isEmpty) return s;
    final heights = {...s.rowHeights};
    need.forEach((r, h) {
      if (h > s.defaultRowHeight) heights[r] = h;
    });
    return XSheetStyled(
      name: s.name,
      cells: s.cells,
      rowStyles: s.rowStyles,
      colStyles: s.colStyles,
      colWidths: s.colWidths,
      rowHeights: heights,
      defaultColWidth: s.defaultColWidth,
      defaultRowHeight: s.defaultRowHeight,
      merges: s.merges,
      pictures: s.pictures,
      print: s.print,
      showGrid: s.showGrid,
    );
  }

  static List<_PageJob> _plan(XSheetStyled s, List<XStyle> styles) {
    final pr = s.print;
    int r0 = 0, c0 = 0, r1, c1;
    if (pr.area != null) {
      (r0, c0, r1, c1) = pr.area!;
    } else {
      final (rows, cols) = s.usedSize(styles);
      if (rows == 0 || cols == 0) return const [];
      r1 = rows - 1;
      c1 = cols - 1;
    }
    r1 = math.min(r1, r0 + 20000);
    c1 = math.min(c1, c0 + 600);
    final colX = <double>[0];
    for (var c = c0; c <= c1; c++) {
      colX.add(colX.last + s.colW(c));
    }
    final rowY = <double>[0];
    for (var r = r0; r <= r1; r++) {
      rowY.add(rowY.last + s.rowH(r));
    }
    final totalW = colX.last, totalH = rowY.last;
    var pw = pr.paperW ?? 595.3, ph = pr.paperH ?? 841.9;
    if (pw > ph) {
      final t = pw;
      pw = ph;
      ph = t;
    }
    final portraitW = pw - pr.left - pr.right;
    var landscape =
        pr.landscape ??
        (totalW * (pr.scale / 100) > portraitW * 1.02 && !pr.fitToPage);
    if (pr.landscape == null && pr.fitToPage) {
      landscape = totalW > portraitW * 1.3;
    }
    if (landscape) {
      final t = pw;
      pw = ph;
      ph = t;
    }
    final cw = pw - pr.left - pr.right;
    final ch = ph - pr.top - pr.bottom;
    var scale = pr.scale.clamp(10, 400) / 100;
    if (pr.fitToPage) {
      var f = 1.0;
      if (pr.fitWidth > 0) f = math.min(f, cw * pr.fitWidth / totalW);
      if (pr.fitHeight > 0) f = math.min(f, ch * pr.fitHeight / totalH);
      scale = math.max(0.1, f);
    } else if (totalW * scale > cw && cw / totalW >= 0.45) {
      // Readable when shrunk: one page wide instead of split columns.
      scale = cw / totalW;
    }
    // Column groups (pages across) and row groups (pages down).
    List<(int, int)> groups(List<double> pos, double room) {
      final out = <(int, int)>[];
      var start = 0;
      while (start < pos.length - 1) {
        var end = start + 1;
        while (end < pos.length - 1 &&
            (pos[end + 1] - pos[start]) * scale <= room + 0.01) {
          end++;
        }
        out.add((start, end));
        start = end;
      }
      return out;
    }

    final colGroups = groups(colX, cw);
    final rowGroups = groups(rowY, ch);
    final out = <_PageJob>[];
    for (final cg in colGroups) {
      for (final rg in rowGroups) {
        out.add(
          _PageJob(
            s,
            pw,
            ph,
            scale,
            r0,
            c0,
            rowY,
            colX,
            rg.$1,
            rg.$2,
            cg.$1,
            cg.$2,
          ),
        );
      }
    }
    return out;
  }

  // ------------------------------------------------------------- drawing
  static PdfColor _pc(int rgb) =>
      PdfColor((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);

  static void _draw(
    PdfGraphics g,
    _PageJob j,
    List<XStyle> styles,
    PdfFontBook fonts,
  ) {
    final s = j.sheet;
    final pr = s.print;
    final x0 = j.colX[j.ca], y0 = j.rowY[j.ra];
    final w = j.colX[j.cb] - x0, h = j.rowY[j.rb] - y0;
    var left = pr.left, top = pr.top;
    if (pr.hCentered) left = (j.pw - w * j.scale) / 2;
    if (pr.vCentered) top = (j.ph - h * j.scale) / 2;
    // Sheet points -> page: translate here, scale every coordinate (the
    // PDF library has no scale transform).
    final k = j.scale;
    Rect sr(Rect r) =>
        Rect.fromLTRB(r.left * k, r.top * k, r.right * k, r.bottom * k);
    Offset so(Offset o) => Offset(o.dx * k, o.dy * k);
    g.save();
    g.translateTransform(left - x0 * k, top - y0 * k);
    g.setClip(bounds: sr(Rect.fromLTWH(x0 - 1, y0 - 1, w + 2, h + 2)));

    XStyle st(int i) =>
        i >= 0 && i < styles.length ? styles[i] : const XStyle();
    Rect cellRect(int r, int c) {
      final m = _mergeAt(s, r, c);
      if (m != null) {
        return Rect.fromLTRB(
          j.colX[m.firstCol - j.c0],
          j.rowY[m.firstRow - j.r0],
          j.colX[math.min(m.lastCol - j.c0 + 1, j.colX.length - 1)],
          j.rowY[math.min(m.lastRow - j.r0 + 1, j.rowY.length - 1)],
        );
      }
      final ci = c - j.c0, ri = r - j.r0;
      return Rect.fromLTRB(
        j.colX[ci],
        j.rowY[ri],
        j.colX[ci + 1],
        j.rowY[ri + 1],
      );
    }

    // Cells on this page (merged cells starting before it included).
    final ra = j.r0 + j.ra, rb = j.r0 + j.rb - 1;
    final ca = j.c0 + j.ca, cb = j.c0 + j.cb - 1;
    final visible = <(int, int, XCellV)>[];
    s.cells.forEach((k, v) {
      final r = k ~/ 100000, c = k % 100000;
      if (r < j.r0 || c < j.c0) return;
      if (r - j.r0 >= j.rowY.length - 1 || c - j.c0 >= j.colX.length - 1)
        return;
      final m = _mergeAt(s, r, c);
      if (m != null) {
        if (m.lastRow < ra ||
            m.firstRow > rb ||
            m.lastCol < ca ||
            m.firstCol > cb)
          return;
      } else if (r < ra || r > rb || c < ca || c > cb) {
        // Text overflowing in from a cell to the left / right still shows.
        if (r < ra || r > rb || v.text.isEmpty) return;
      }
      visible.add((r, c, v));
    });

    // Gridlines: printed when asked, or when the sheet has no borders.
    final anyBorder = s.cells.values.any((v) => st(v.style).hasBorder);
    if (pr.gridLines || !anyBorder) {
      final pen = PdfPen(
        PdfColor(200, 200, 200),
        width: pr.gridLines ? 0.5 : 0.35,
      );
      for (var c = j.ca; c <= j.cb; c++) {
        g.drawLine(
          pen,
          so(Offset(j.colX[c], y0)),
          so(Offset(j.colX[c], y0 + h)),
        );
      }
      for (var r = j.ra; r <= j.rb; r++) {
        g.drawLine(
          pen,
          so(Offset(x0, j.rowY[r])),
          so(Offset(x0 + w, j.rowY[r])),
        );
      }
    }
    // Fills (they cover the gridlines, as in Excel).
    for (final (r, c, v) in visible) {
      final fill = st(v.style).fill;
      if (fill == null) continue;
      final m = _mergeAt(s, r, c);
      if (m != null && (m.firstRow != r || m.firstCol != c)) continue;
      g.drawRectangle(
        brush: PdfSolidBrush(_pc(fill)),
        bounds: sr(cellRect(r, c)),
      );
    }
    // Text.
    bool emptyAt(int r, int c) {
      final v = s.cells[SheetData.key(r, c)];
      return (v == null || v.text.isEmpty) && _mergeAt(s, r, c) == null;
    }

    for (final (r, c, v) in visible) {
      if (v.text.isEmpty) continue;
      final m = _mergeAt(s, r, c);
      if (m != null && (m.firstRow != r || m.firstCol != c)) continue;
      final style = st(v.style);
      final rect = cellRect(r, c);
      _cellText(g, s, j, r, c, v, style, rect, m != null, emptyAt, fonts, k);
    }
    // Borders.
    for (final (r, c, v) in visible) {
      final style = st(v.style);
      if (!style.hasBorder) continue;
      final ci = c - j.c0, ri = r - j.r0;
      final rect = Rect.fromLTRB(
        j.colX[ci],
        j.rowY[ri],
        j.colX[ci + 1],
        j.rowY[ri + 1],
      );
      void line(RBorder? b, Offset a, Offset z) {
        if (b == null || b.width <= 0) return;
        final pen = PdfPen(_pc(b.color), width: math.max(0.25, b.width * k));
        if (b.style == 'dashed') pen.dashStyle = PdfDashStyle.dash;
        if (b.style == 'dotted') pen.dashStyle = PdfDashStyle.dot;
        if (b.style == 'double') {
          final d = Offset(a.dx == z.dx ? 1 : 0, a.dy == z.dy ? 1 : 0);
          g.drawLine(pen, so(a - d), so(z - d));
          g.drawLine(pen, so(a + d), so(z + d));
        } else {
          g.drawLine(pen, so(a), so(z));
        }
      }

      line(style.top, rect.topLeft, rect.topRight);
      line(style.bottom, rect.bottomLeft, rect.bottomRight);
      line(style.left, rect.topLeft, rect.bottomLeft);
      line(style.right, rect.topRight, rect.bottomRight);
    }
    // Pictures and chart placeholders.
    for (final p in s.pictures) {
      final ox = j.colX.first, oy = j.rowY.first;
      final r = Rect.fromLTWH(p.x + ox, p.y + oy, p.w, p.h);
      // Pictures are anchored from A1; shift by the printed range start.
      var dx = 0.0, dy = 0.0;
      for (var c = 0; c < j.c0; c++) {
        dx += s.colW(c);
      }
      for (var rr = 0; rr < j.r0; rr++) {
        dy += s.rowH(rr);
      }
      final rect0 = r.translate(-dx, -dy);
      if (!rect0.overlaps(Rect.fromLTWH(x0, y0, w, h))) continue;
      final rect = sr(rect0);
      final b = p.bytes.isEmpty ? null : RichPdf.drawable(p.bytes);
      if (b != null) {
        try {
          g.drawImage(PdfBitmap(b), rect);
        } catch (_) {}
      } else {
        g.drawRectangle(
          pen: PdfPen(PdfColor(160, 160, 160), width: 0.75),
          brush: PdfSolidBrush(PdfColor(245, 245, 245)),
          bounds: rect,
        );
        g.drawString(
          p.alt.isEmpty ? 'Picture' : p.alt,
          PdfStandardFont(PdfFontFamily.helvetica, 10),
          brush: PdfSolidBrush(PdfColor(110, 110, 110)),
          bounds: rect,
          format: PdfStringFormat(
            alignment: PdfTextAlignment.center,
            lineAlignment: PdfVerticalAlignment.middle,
          ),
        );
      }
    }
    g.restore();
  }

  static SheetMerge? _mergeAt(XSheetStyled s, int r, int c) {
    for (final m in s.merges) {
      if (m.contains(r, c)) return m;
    }
    return null;
  }

  static double _width(PdfFontBook fonts, String t, XStyle st, double size) {
    var w = 0.0;
    for (final (piece, f) in fonts.split(
      t,
      st.font,
      size,
      bold: st.bold,
      italic: st.italic,
    )) {
      w += fonts.width(piece, f);
    }
    return w;
  }

  static void _cellText(
    PdfGraphics g,
    XSheetStyled s,
    _PageJob j,
    int r,
    int c,
    XCellV v,
    XStyle style,
    Rect rect,
    bool merged,
    bool Function(int, int) emptyAt,
    PdfFontBook fonts,
    double k,
  ) {
    const pad = 2.0;
    var size = style.size;
    final color = v.fmtColor ?? style.color ?? 0x000000;
    var align = style.hAlign;
    if (align == 'general') {
      align = v.number ? 'right' : (v.boolean ? 'center' : 'left');
    }
    if (align == 'centerContinuous' || align == 'distributed') align = 'center';
    if (align == 'fill' || align == 'justify') align = 'left';
    final indent = style.indent * 7.5;
    final inner = rect.width - pad * 2 - indent;
    final wrap = style.wrap || style.hAlign == 'justify';
    final lines = <String>[];
    var text = v.text;
    if (wrap) {
      for (final para in text.split('\n')) {
        final words = para.split(' ');
        var cur = '';
        for (final wd in words) {
          final cand = cur.isEmpty ? wd : '$cur $wd';
          if (cur.isNotEmpty && _width(fonts, cand, style, size) > inner) {
            lines.add(cur);
            cur = wd;
          } else {
            cur = cand;
          }
        }
        lines.add(cur);
      }
    } else {
      text = text.replaceAll('\n', ' ');
      var tw = _width(fonts, text, style, size);
      if (style.shrink && tw > inner && tw > 0) {
        size = math.max(4, size * inner / tw);
        tw = _width(fonts, text, style, size);
      }
      // Numbers that do not fit show as #### (as in Excel).
      if (v.number && !merged && tw > inner + 0.5 && !style.shrink) {
        final hw = math.max(1.0, _width(fonts, '#', style, size));
        text = '#' * math.max(1, (inner / hw).floor());
      }
      lines.add(text);
    }
    final f0 = fonts.primary(
      style.font,
      size,
      bold: style.bold,
      italic: style.italic,
    );
    final lh = f0.lineHeight;
    final blockH = lh * lines.length;
    var y = switch (style.vAlign) {
      'top' => rect.top + 1,
      'center' => rect.top + (rect.height - blockH) / 2,
      _ => rect.bottom - blockH - 1,
    };
    // Where the text may be drawn: the cell, or empty neighbours it
    // overflows into.
    var clipL = rect.left, clipR = rect.right;
    if (!wrap && !merged && !v.number) {
      final tw = _width(fonts, lines.first, style, size);
      if (tw > inner) {
        final lastCol = j.c0 + j.colX.length - 2;
        if (align == 'left' || align == 'center') {
          var cc = c + 1;
          while (cc <= lastCol &&
              emptyAt(r, cc) &&
              clipR - rect.left < tw + pad * 2 + indent) {
            clipR = j.colX[cc - j.c0 + 1];
            cc++;
          }
        }
        if (align == 'right' || align == 'center') {
          var cc = c - 1;
          while (cc >= j.c0 &&
              emptyAt(r, cc) &&
              rect.right - clipL < tw + pad * 2) {
            clipL = j.colX[cc - j.c0];
            cc--;
          }
        }
      }
    }
    g.save();
    g.setClip(
      bounds: Rect.fromLTRB(
        clipL * k,
        rect.top * k,
        clipR * k,
        rect.bottom * k,
      ),
    );
    for (final line in lines) {
      final tw = _width(fonts, line, style, size);
      var x = switch (align) {
        'right' => rect.right - pad - tw - indent,
        'center' => rect.left + (rect.width - tw) / 2,
        _ => rect.left + pad + indent,
      };
      final x0 = x;
      final base = y + lh - f0.descent;
      for (final (piece, f) in fonts.split(
        line,
        style.font,
        size,
        bold: style.bold,
        italic: style.italic,
      )) {
        // Drawn at the page scale.
        final fs =
            k == 1
                ? f
                : fonts
                    .split(
                      piece,
                      style.font,
                      size * k,
                      bold: style.bold,
                      italic: style.italic,
                    )
                    .first
                    .$2;
        try {
          g.drawString(
            piece,
            fs.font,
            brush: PdfSolidBrush(_pc(color)),
            bounds: Rect.fromLTWH(x * k, base * k - fs.ascent, 0, 0),
          );
        } catch (_) {}
        x += fonts.width(piece, f);
      }
      final pen = PdfPen(_pc(color), width: math.max(0.4, size * 0.055 * k));
      if (style.underline) {
        g.drawLine(
          pen,
          Offset(x0 * k, (base + size * 0.12) * k),
          Offset(x * k, (base + size * 0.12) * k),
        );
      }
      if (style.strike) {
        g.drawLine(
          pen,
          Offset(x0 * k, (base - size * 0.27) * k),
          Offset(x * k, (base - size * 0.27) * k),
        );
      }
      y += lh;
    }
    g.restore();
  }

  static void _headerFooter(
    PdfGraphics g,
    _PageJob j,
    PdfFontBook fonts, {
    required int page,
    required int pages,
    String fileName = '',
  }) {
    final pr = j.sheet.print;
    void draw(String code, double y, bool bottom) {
      if (code.trim().isEmpty) return;
      final parts = <String, String>{'L': '', 'C': '', 'R': ''};
      var cur = 'C';
      final b = StringBuffer();
      var i = 0;
      while (i < code.length) {
        final ch = code[i];
        if (ch == '&' && i + 1 < code.length) {
          final n = code[i + 1];
          if (n == 'L' || n == 'C' || n == 'R') {
            parts[cur] = parts[cur]! + b.toString();
            b.clear();
            cur = n;
            i += 2;
            continue;
          }
          if (n == '"') {
            final end = code.indexOf('"', i + 2);
            i = end < 0 ? code.length : end + 1;
            continue;
          }
          if (RegExp(r'\d').hasMatch(n)) {
            i += 2;
            while (i < code.length && RegExp(r'\d').hasMatch(code[i])) {
              i++;
            }
            continue;
          }
          final rep = switch (n) {
            'P' => '$page',
            'N' => '$pages',
            'A' => j.sheet.name,
            'F' => fileName,
            'D' => DateTime.now().toIso8601String().substring(0, 10),
            '&' => '&',
            _ => '',
          };
          b.write(rep);
          i += 2;
          continue;
        }
        b.write(ch);
        i++;
      }
      parts[cur] = parts[cur]! + b.toString();
      final f = fonts.primary('Calibri', 9);
      for (final e in parts.entries) {
        final t = e.value.trim();
        if (t.isEmpty) continue;
        final tw = fonts.width(t, f);
        final x = switch (e.key) {
          'L' => pr.left,
          'R' => j.pw - pr.right - tw,
          _ => (j.pw - tw) / 2,
        };
        g.drawString(
          t,
          f.font,
          brush: PdfSolidBrush(PdfColor(0, 0, 0)),
          bounds: Rect.fromLTWH(x, bottom ? y - f.lineHeight : y, 0, 0),
        );
      }
    }

    draw(pr.headerText, pr.header, false);
    draw(pr.footerText, j.ph - pr.footer, true);
  }
}

class _PageJob {
  final XSheetStyled sheet;
  final double pw, ph, scale;

  /// First row / column of the printed range.
  final int r0, c0;

  /// Offsets of the printed range's rows / columns (points, unscaled).
  final List<double> rowY, colX;

  /// Indexes into [rowY] / [colX] of this page: rows ra..rb-1, cols ca..cb-1.
  final int ra, rb, ca, cb;
  const _PageJob(
    this.sheet,
    this.pw,
    this.ph,
    this.scale,
    this.r0,
    this.c0,
    this.rowY,
    this.colX,
    this.ra,
    this.rb,
    this.ca,
    this.cb,
  );
}
