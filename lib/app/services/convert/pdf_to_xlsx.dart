import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:image/image.dart' as img;

import '../office/sheet_model.dart';
import '../office/xlsx_writer.dart';
import 'pdf_layout.dart';

/// PDF -> Excel that keeps the table structure: columns found from how
/// words line up across rows (left, right and centred columns all land in
/// one column), header cells that span several columns merged, numbers,
/// money and percentages stored as numbers with their format, fonts,
/// sizes, bold and italic kept, text alignment inside the column, column
/// widths and row heights from the page, and blank rows where the page
/// has gaps. One sheet per page (one sheet for very long documents).
class PdfToXlsx {
  PdfToXlsx._();

  static Uint8List build(List<PPage> pages) => _build(pages, const []);

  /// v1.0.15: with each page rendered ([pngs], same order as [pages]; a
  /// null entry or a short list leaves that page without), cells also keep
  /// their text colour, underline / strikethrough, background fill and
  /// table borders, and the page's pictures are placed on the sheet.
  static Uint8List buildStyled((List<PPage>, List<Uint8List?>) a) =>
      _build(a.$1, a.$2);

  static Uint8List _build(List<PPage> pages, List<Uint8List?> pngs) {
    final sheets = <XSheet>[];
    if (pages.length <= 50) {
      for (var i = 0; i < pages.length; i++) {
        sheets.add(
          _sheet(
            'Page ${i + 1}',
            [pages[i]],
            [i < pngs.length ? pngs[i] : null],
          ),
        );
      }
    } else {
      sheets.add(_sheet('PDF', pages));
    }
    return XlsxWriter.build(sheets);
  }

  /// The rendered page, its scale (pixels per point) and background.
  static (img.Image, double, int)? _raster(Uint8List? png, PPage page) {
    if (png == null || page.turned || page.width <= 0) return null;
    try {
      final im = img.decodePng(png);
      if (im == null) return null;
      return (im, im.width / page.width, PdfLayout.backgroundOf(im));
    } catch (_) {
      return null;
    }
  }

  /// True when a pixel row between [y0] and [y1] (points) is drawn across
  /// at least 85 % of [l]..[r]: a table rule.
  static bool _ruleIn(
    img.Image im,
    double scale,
    int bg,
    double l,
    double r,
    double y0,
    double y1,
  ) {
    final py0 = (y0 * scale).floor().clamp(0, im.height - 1);
    final py1 = (y1 * scale).ceil().clamp(0, im.height - 1);
    final px0 = (l * scale).floor().clamp(0, im.width - 1);
    final px1 = (r * scale).ceil().clamp(0, im.width - 1);
    if (px1 - px0 < 10) return false;
    for (var y = py0; y <= py1; y++) {
      var hit = 0;
      const n = 60;
      for (var k = 0; k < n; k++) {
        final x = px0 + ((px1 - px0) * k / (n - 1)).round();
        final p = im.getPixel(x, y);
        final d = math.max(
          (p.r.toInt() - ((bg >> 16) & 255)).abs(),
          math.max(
            (p.g.toInt() - ((bg >> 8) & 255)).abs(),
            (p.b.toInt() - (bg & 255)).abs(),
          ),
        );
        if (d > 60) hit++;
      }
      if (hit >= n * 0.85) return true;
    }
    return false;
  }

  /// Most common colour inside [r] on the rendered page (sampled), as
  /// 0xRRGGBB, or null when it is the page background.
  static int? _fillOf(img.Image im, double scale, Rect r, int bg) {
    final x0 = (r.left * scale).floor().clamp(0, im.width - 1);
    final x1 = (r.right * scale).ceil().clamp(x0 + 1, im.width);
    final y0 = (r.top * scale).floor().clamp(0, im.height - 1);
    final y1 = (r.bottom * scale).ceil().clamp(y0 + 1, im.height);
    final counts = <int, int>{};
    var total = 0;
    final step = math.max(1, ((x1 - x0) * (y1 - y0) / 1500).floor());
    var i = 0;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        if (i++ % step != 0) continue;
        final p = im.getPixel(x, y);
        final k =
            ((p.r.toInt() >> 3) << 10) |
            ((p.g.toInt() >> 3) << 5) |
            (p.b.toInt() >> 3);
        counts[k] = (counts[k] ?? 0) + 1;
        total++;
      }
    }
    if (total == 0) return null;
    var best = 0, n = -1;
    counts.forEach((k, v) {
      if (v > n) {
        n = v;
        best = k;
      }
    });
    if (n < total * 0.45) return null; // no single background colour
    final c =
        ((((best >> 10) & 31) * 255 ~/ 31) << 16) |
        ((((best >> 5) & 31) * 255 ~/ 31) << 8) |
        ((best & 31) * 255 ~/ 31);
    final d = math.max(
      ((c >> 16) - (bg >> 16)).abs(),
      math.max(
        (((c >> 8) & 255) - ((bg >> 8) & 255)).abs(),
        ((c & 255) - (bg & 255)).abs(),
      ),
    );
    return d > 24 ? c : null;
  }

  static Rect0 _bounds(Iterable<PWord> ws) {
    var l = double.infinity,
        t = double.infinity,
        r = -double.infinity,
        b = -double.infinity;
    for (final w in ws) {
      l = math.min(l, w.r.left);
      t = math.min(t, w.r.top);
      r = math.max(r, w.r.right);
      b = math.max(b, w.r.bottom);
    }
    return Rect0(l, t, r, b);
  }

  static double _median(Iterable<double> xs) {
    final l = xs.toList()..sort();
    return l.isEmpty ? 11 : l[l.length ~/ 2];
  }

  static XSheet _sheet(
    String name,
    List<PPage> pages, [
    List<Uint8List?> pngs = const [],
  ]) {
    final out = <List<XCell?>>[];
    final merges = <SheetMerge>[];
    final heights = <int, double>{};
    final widths = <int, double>{};
    final images = <XImage>[];
    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      if (pi > 0) out.add(const []);
      final raster = _raster(pi < pngs.length ? pngs[pi] : null, page);
      var words =
          page.words
              .where((w) => w.text.trim().isNotEmpty && !w.rotated)
              .toList();
      // Pictures and table rules on the rendered page.
      final pictures = <(Rect, Uint8List, String)>[];
      if (raster != null) {
        try {
          final (im, scale, _) = raster;
          for (final reg in PdfLayout.regions(im, scale, words)) {
            if (reg.thin) continue;
            final inside =
                words
                    .where((w) => reg.r.inflate(2).contains(w.r.center))
                    .toList();
            final textArea = inside.fold<double>(
              0,
              (a, w) => a + w.r.width * w.r.height,
            );
            // Mostly text on a shaded panel: keep the text in the cells.
            if (textArea > reg.r.width * reg.r.height * 0.25) continue;
            final box = reg.r.inflate(1);
            final crop = img.copyCrop(
              im,
              x: (box.left * scale).floor().clamp(0, im.width - 1),
              y: (box.top * scale).floor().clamp(0, im.height - 1),
              width: (box.width * scale).ceil().clamp(1, im.width),
              height: (box.height * scale).ceil().clamp(1, im.height),
            );
            final big = crop.width * crop.height > 250000;
            pictures.add((
              box,
              Uint8List.fromList(
                big ? img.encodeJpg(crop, quality: 88) : img.encodePng(crop),
              ),
              big ? 'jpeg' : 'png',
            ));
            if (inside.isNotEmpty) {
              final drop = inside.toSet();
              words = words.where((w) => !drop.contains(w)).toList();
            }
          }
        } catch (_) {
          pictures.clear();
        }
      }
      if (words.isEmpty) {
        if (pages.length == 1 && pictures.isEmpty) {
          out.add([const XCell.text('(no text on this page)')]);
        }
        for (final (box, bytes, ext) in pictures) {
          images.add(
            XImage(
              bytes,
              ext: ext,
              row: out.length,
              col: 0,
              widthPt: box.width,
              heightPt: box.height,
            ),
          );
        }
        continue;
      }
      final rows = PdfLayout.rows(words);
      final rowCells = [for (final r in rows) PdfLayout.cells(r)];
      // Column bands from rows with two or more cells.
      final spans = <(double, double)>[];
      for (final cs in rowCells) {
        if (cs.length < 2) continue;
        for (final c in cs) {
          final b = _bounds(c);
          spans.add((b.l, b.r));
        }
      }
      spans.sort((a, b) => a.$1.compareTo(b.$1));
      final bands = <(double, double)>[];
      for (final s in spans) {
        if (bands.isNotEmpty && s.$1 <= bands.last.$2 + 3) {
          final m = bands.removeLast();
          bands.add((m.$1, math.max(m.$2, s.$2)));
        } else {
          bands.add(s);
        }
      }
      if (bands.isEmpty) {
        final b = _bounds(words);
        bands.add((b.l, b.r));
      }
      // Column widths (characters of Calibri 11: about 5.25 pt each).
      for (var c = 0; c < bands.length; c++) {
        final end = c + 1 < bands.length ? bands[c + 1].$1 : bands[c].$2 + 10;
        final pt = math.max(end - bands[c].$1, 18.0);
        final chars = (pt / 5.25 + 0.7).clamp(3.0, 100.0);
        if ((widths[c] ?? 0) < chars) widths[c] = chars;
      }
      final lineH = _median(words.map((w) => w.r.height));
      final rowTops = <(double, int)>[]; // page y -> sheet row
      double? lastBottom;
      for (var ri = 0; ri < rows.length; ri++) {
        final rb = _bounds(rows[ri]);
        if (lastBottom != null) {
          final gap = rb.t - lastBottom;
          final blanks = (gap / (lineH * 1.8)).floor().clamp(0, 2);
          for (var k = 0; k < blanks; k++) {
            out.add(const []);
          }
        }
        lastBottom = rb.b;
        final r = out.length;
        rowTops.add((rb.t, r));
        // A row of a ruled table: a horizontal rule just above or below it.
        var ruled = false;
        if (raster != null && rowCells[ri].length > 1) {
          final (im, scale, bg) = raster;
          ruled =
              _ruleIn(im, scale, bg, rb.l, rb.r, rb.t - lineH * 0.8, rb.t) ||
              _ruleIn(im, scale, bg, rb.l, rb.r, rb.b, rb.b + lineH * 0.8);
        }
        final row = List<XCell?>.filled(bands.length, null);
        for (final cell in rowCells[ri]) {
          final cb = _bounds(cell);
          final cx = (cb.l + cb.r) / 2;
          var col = 0;
          var best = double.infinity;
          for (var c = 0; c < bands.length; c++) {
            final (l, rr) = bands[c];
            final d = cx < l ? l - cx : (cx > rr ? cx - rr : 0.0);
            if (d < best) {
              best = d;
              col = c;
            }
          }
          // A cell covering several columns (a heading over them) merges.
          var last = col;
          if (rowCells[ri].length > 1 || cb.r - cb.l < 400) {
            var first = col;
            for (var c = 0; c < bands.length; c++) {
              if (cb.l <= bands[c].$1 + 2 && cb.r >= bands[c].$2 - 2) {
                if (c < first) first = c;
                if (c > last) last = c;
              }
            }
            if (first < col && row[first] == null) col = first;
          }
          final text = cell.map((w) => w.text).join(' ');
          final prev = row[col];
          final cellText = prev?.text != null ? '${prev!.text} $text' : text;
          final size = _median(cell.map((w) => w.size));
          final bold = cell.every((w) => w.bold);
          final italic = cell.every((w) => w.italic);
          final font = PdfLayout.mapFont(cell.first.font);
          final (l, rr) = bands[col];
          final bandR = last > col ? bands[last].$2 : rr;
          final leftGap = cb.l - l, rightGap = bandR - cb.r;
          String? align;
          if ((leftGap - rightGap).abs() < 3 && leftGap > 3) {
            align = 'center';
          } else if (rightGap < 2.5 && leftGap > 6) {
            align = 'right';
          }
          int? color, fill;
          var underline = false, strike = false;
          if (raster != null) {
            final (im, scale, bg) = raster;
            try {
              final colors = <int, int>{};
              var marked = 0, under = 0, struck = 0;
              int? highlight;
              for (final w in cell) {
                final d = PdfLayout.decorations(
                  im,
                  scale,
                  w,
                  bg,
                  row: rows[ri],
                );
                if (d.$1) under++;
                if (d.$2) struck++;
                highlight ??= d.$3;
                final c = PdfLayout.inkColor(im, scale, w.r, bg, local: d.$3);
                if (c != null) {
                  colors[c] = (colors[c] ?? 0) + w.text.length;
                  marked += w.text.length;
                }
              }
              final chars = cell.fold<int>(0, (a, w) => a + w.text.length);
              if (colors.isNotEmpty && marked * 2 >= chars) {
                color =
                    colors.entries
                        .reduce((a, b) => a.value >= b.value ? a : b)
                        .key;
              }
              underline = under * 2 > cell.length;
              strike = struck * 2 > cell.length;
              final bandL = l, bandRight = bandR;
              fill =
                  highlight ??
                  _fillOf(
                    im,
                    scale,
                    Rect.fromLTRB(
                      math.min(cb.l, bandL) - 1,
                      rb.t - 1,
                      math.max(cb.r, bandRight) + 1,
                      rb.b + 1,
                    ),
                    bg,
                  );
            } catch (_) {
              color = fill = null;
              underline = strike = false;
            }
          }
          row[col] = _value(
            cellText,
            XFmt(
              font: font,
              size: (size * 2).round() / 2,
              bold: bold,
              italic: italic,
              align: align,
              color: color,
              fill: fill,
              underline: underline,
              strike: strike,
              border: ruled,
            ),
          );
          if (last > col) merges.add(SheetMerge(r, col, r, last));
        }
        out.add(row);
        final maxSize = rows[ri].map((w) => w.size).reduce(math.max);
        if (maxSize > 12.5) heights[r] = (maxSize * 1.35).clamp(15.0, 120.0);
      }
      // Pictures: anchored at the row and column nearest their top-left.
      for (final (box, bytes, ext) in pictures) {
        var row = rowTops.isEmpty ? out.length : rowTops.first.$2;
        for (final (y, r) in rowTops) {
          if (y <= box.top + 1) row = r;
        }
        if (rowTops.isNotEmpty && box.top > lastBottom!) row = out.length;
        var col = 0;
        for (var c = 0; c < bands.length; c++) {
          if (bands[c].$1 <= box.left + 1) col = c;
        }
        images.add(
          XImage(
            bytes,
            ext: ext,
            row: row,
            col: col,
            widthPt: box.width,
            heightPt: box.height,
          ),
        );
      }
    }
    return XSheet(
      name,
      out,
      colWidths: widths,
      merges: merges,
      rowHeights: heights,
      freezeHeader: false,
      images: images,
    );
  }

  /// Numbers, money and percentages as numbers with their format.
  static XCell _value(String text, XFmt f) {
    final t = text.trim();
    XFmt withFmt(String? code, {bool right = true}) => XFmt(
      font: f.font,
      size: f.size,
      bold: f.bold,
      italic: f.italic,
      underline: f.underline,
      strike: f.strike,
      color: f.color,
      fill: f.fill,
      border: f.border,
      align: f.align == 'center' ? 'center' : null,
      numFmt: code,
    );
    final money = RegExp(
      r'^(\(?)([-+]?)([$€£¥₹])\s?(\d{1,3}(?:,\d{3})+|\d+)(\.\d+)?(\)?)$',
    ).firstMatch(t);
    if (money != null) {
      final neg = money[1] == '(' || money[2] == '-';
      final v = num.parse('${money[4]!.replaceAll(',', '')}${money[5] ?? ''}');
      final dec = (money[5]?.length ?? 1) - 1;
      final sym = money[3]!;
      return XCell.number(
        neg ? -v : v,
        fmt: withFmt('"$sym"#,##0${dec > 0 ? '.${'0' * dec}' : ''}'),
      );
    }
    final pct = RegExp(r'^([-+]?\d+(?:\.\d+)?)\s?%$').firstMatch(t);
    if (pct != null) {
      final v = num.parse(pct[1]!) / 100;
      final dec = pct[1]!.contains('.') ? pct[1]!.split('.')[1].length : 0;
      return XCell.number(
        v,
        fmt: withFmt('0${dec > 0 ? '.${'0' * dec}' : ''}%'),
      );
    }
    final neg = RegExp(r'^\((\d{1,3}(?:,\d{3})+|\d+)(\.\d+)?\)$').firstMatch(t);
    if (neg != null) {
      final v = num.parse('${neg[1]!.replaceAll(',', '')}${neg[2] ?? ''}');
      return XCell.number(
        -v,
        fmt: withFmt(
          '#,##0${neg[2] != null ? '.${'0' * (neg[2]!.length - 1)}' : ''};(#,##0${neg[2] != null ? '.${'0' * (neg[2]!.length - 1)}' : ''})',
        ),
      );
    }
    final n = XCell.parseNumber(t);
    if (n != null) {
      final grouped = t.contains(',');
      final dec = t.contains('.') ? t.split('.')[1].length : 0;
      final code =
          grouped
              ? '#,##0${dec > 0 ? '.${'0' * dec}' : ''}'
              : (dec > 0 ? '0.${'0' * dec}' : null);
      return XCell.number(n, fmt: withFmt(code));
    }
    return XCell.text(t, fmt: f);
  }
}

class Rect0 {
  final double l, t, r, b;
  const Rect0(this.l, this.t, this.r, this.b);
}
