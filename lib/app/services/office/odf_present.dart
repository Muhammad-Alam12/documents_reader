import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'office_zip.dart';
import 'sheet_model.dart';
import 'slide_model.dart';

/// Shared OpenDocument helpers: files of the package and named styles
/// (automatic styles of content.xml and the styles of styles.xml).
class _Odf {
  _Odf(List<int> bytes) {
    final arc = OfficeArchive.decode(bytes);
    for (final f in arc.files) {
      if (f.isFile) files[f.name] = Uint8List.fromList(f.content as List<int>);
    }
    content = xml('content.xml');
    styles = xml('styles.xml');
    if (content == null) {
      throw const FormatException('This is not an OpenDocument file');
    }
    _collect(styles);
    _collect(content);
  }

  final files = <String, Uint8List>{};
  XmlDocument? content, styles;
  final _named = <String, XmlElement>{};

  XmlDocument? xml(String name) {
    final b = files[name];
    if (b == null) return null;
    try {
      return XmlDocument.parse(utf8.decode(b, allowMalformed: true));
    } catch (_) {
      return null;
    }
  }

  void _collect(XmlDocument? d) {
    if (d == null) return;
    for (final s in d.findAllElements('style', namespaceUri: '*')) {
      final n = a(s, 'name');
      if (n != null) _named['${a(s, 'family')}:$n'] = s;
    }
    for (final s in d.findAllElements('default-style', namespaceUri: '*')) {
      _named['${a(s, 'family')}:__default'] = s;
    }
  }

  static String? a(XmlElement? e, String local) {
    if (e == null) return null;
    for (final at in e.attributes) {
      if (at.localName == local) return at.value;
    }
    return null;
  }

  static XmlElement? c(XmlElement? e, String local) {
    if (e == null) return null;
    for (final ch in e.childElements) {
      if (ch.localName == local) return ch;
    }
    return null;
  }

  /// Lengths in points ("2.5cm", "0.4in", "12pt").
  static double? len(String? v) {
    if (v == null) return null;
    final m = RegExp(
      r'^(-?[\d.]+)\s*(cm|mm|in|pt|pc|px)?',
    ).firstMatch(v.trim());
    if (m == null) return null;
    final n = double.tryParse(m[1]!) ?? 0;
    return switch (m[2]) {
      'cm' => n * 72 / 2.54,
      'mm' => n * 72 / 25.4,
      'in' => n * 72,
      'pc' => n * 12,
      'px' => n * 0.75,
      _ => n,
    };
  }

  static int? hex(String? v) {
    if (v == null || !v.startsWith('#') || v.length != 7) return null;
    return int.tryParse(v.substring(1), radix: 16);
  }

  /// Style chain of [name] in [family], base first (default, parents, it).
  List<XmlElement> chain(String? name, String family) {
    final out = <XmlElement>[];
    final seen = <String>{};
    var cur = name;
    while (cur != null && seen.add(cur)) {
      final s = _named['$family:$cur'];
      if (s == null) break;
      out.insert(0, s);
      cur = a(s, 'parent-style-name');
    }
    final def = _named['$family:__default'];
    if (def != null) out.insert(0, def);
    return out;
  }

  /// Last value of [attr] in the [props] element along [chain].
  static String? prop(List<XmlElement> chain, String props, String attr) {
    String? v;
    for (final s in chain) {
      final p = c(s, props);
      final x = a(p, attr);
      if (x != null) v = x;
    }
    return v;
  }
}

/// OpenDocument spreadsheet (.ods) -> [Workbook]: cell texts as shown,
/// merged cells, column widths, row heights and bold cells, so ODS -> PDF
/// prints real tables instead of plain text (v1.0.15).
class OdsReader {
  OdsReader._();

  static Workbook read(List<int> bytes) {
    final odf = _Odf(bytes);
    final sheets = <SheetData>[];
    for (final t in odf.content!.findAllElements('table', namespaceUri: '*')) {
      if (t.parentElement?.localName != 'spreadsheet') continue;
      sheets.add(_sheet(odf, t));
    }
    if (sheets.isEmpty) throw const FormatException('No sheets in this file');
    return Workbook(sheets);
  }

  static bool _bold(_Odf odf, String? style) {
    final w = _Odf.prop(
      odf.chain(style, 'table-cell'),
      'text-properties',
      'font-weight',
    );
    return w != null && (w == 'bold' || (int.tryParse(w) ?? 400) >= 600);
  }

  static SheetData _sheet(_Odf odf, XmlElement t) {
    final cells = <int, String>{};
    final bold = <int>{};
    final widths = <int, double>{};
    final heights = <int, double>{};
    final merges = <SheetMerge>[];
    var col = 0;
    // Columns (also inside table:table-header-columns / table-columns).
    for (final c in t.descendantElements.where(
      (e) => e.localName == 'table-column',
    )) {
      final rep = (int.tryParse(_Odf.a(c, 'number-columns-repeated') ?? '') ??
              1)
          .clamp(1, SheetData.maxCols);
      final w = _Odf.len(
        _Odf.prop(
          odf.chain(_Odf.a(c, 'style-name'), 'table-column'),
          'table-column-properties',
          'column-width',
        ),
      );
      for (var k = 0; k < rep && col < SheetData.maxCols; k++) {
        if (w != null) widths[col] = w * 96 / 72;
        col++;
      }
    }
    var r = 0;
    for (final row in t.descendantElements.where(
      (e) => e.localName == 'table-row',
    )) {
      if (r >= SheetData.maxRows) break;
      final rep = int.tryParse(_Odf.a(row, 'number-rows-repeated') ?? '') ?? 1;
      final h = _Odf.len(
        _Odf.prop(
          odf.chain(_Odf.a(row, 'style-name'), 'table-row'),
          'table-row-properties',
          'row-height',
        ),
      );
      final rowCells = <int, String>{};
      final rowBold = <int>{};
      final rowMerges = <(int, int, int)>[]; // col, colSpan, rowSpan
      var c = 0;
      for (final cell in row.childElements) {
        if (cell.localName != 'table-cell' &&
            cell.localName != 'covered-table-cell') {
          continue;
        }
        final crep =
            int.tryParse(_Odf.a(cell, 'number-columns-repeated') ?? '') ?? 1;
        final text = cell.childElements
            .where((e) => e.localName == 'p' || e.localName == 'h')
            .map(_text)
            .join('\n');
        final isBold = _bold(odf, _Odf.a(cell, 'style-name'));
        final cs =
            int.tryParse(_Odf.a(cell, 'number-columns-spanned') ?? '') ?? 1;
        final rs = int.tryParse(_Odf.a(cell, 'number-rows-spanned') ?? '') ?? 1;
        for (var k = 0; k < crep && c < SheetData.maxCols; k++) {
          if (cell.localName == 'table-cell' && text.isNotEmpty) {
            rowCells[c] = text;
            if (isBold) rowBold.add(c);
          }
          if (cell.localName == 'table-cell' && (cs > 1 || rs > 1)) {
            rowMerges.add((c, cs, rs));
          }
          c++;
        }
        if (c >= SheetData.maxCols) break;
      }
      if (rowCells.isEmpty && rowMerges.isEmpty) {
        // Empty rows (often repeated thousands of times at the end): only
        // move on; the used range comes from the cells.
        r += rep;
        continue;
      }
      final times = math.min(rep, SheetData.maxRows - r);
      for (var k = 0; k < times; k++) {
        rowCells.forEach((cc, v) => cells[SheetData.key(r, cc)] = v);
        for (final cc in rowBold) {
          bold.add(SheetData.key(r, cc));
        }
        for (final (cc, cs, rs) in rowMerges) {
          merges.add(SheetMerge(r, cc, r + rs - 1, cc + cs - 1));
        }
        if (h != null) heights[r] = h * 96 / 72;
        r++;
      }
    }
    return SheetData.build(
      name: _Odf.a(t, 'name') ?? 'Sheet',
      cells: cells,
      colWidths: widths,
      rowHeights: heights,
      merges: merges,
      bold: bold,
    );
  }

  static String _text(XmlElement p) {
    final b = StringBuffer();
    void walk(XmlNode n) {
      if (n is XmlText) {
        b.write(n.value);
      } else if (n is XmlElement) {
        switch (n.localName) {
          case 's':
            b.write(' ' * (int.tryParse(_Odf.a(n, 'c') ?? '') ?? 1));
          case 'tab':
            b.write('\t');
          case 'line-break':
            b.write('\n');
          case 'annotation':
            break; // comments are not cell text
          default:
            n.children.forEach(walk);
        }
      }
    }

    p.children.forEach(walk);
    return b.toString();
  }
}

/// OpenDocument presentation (.odp) -> [SlideDeck]: slide size, background
/// colour, text frames with their fonts, sizes, bold / italic / underline,
/// colours, alignment and bullets, filled / outlined shapes, pictures and
/// tables, so ODP -> PDF keeps the slides' look (v1.0.15).
class OdpReader {
  OdpReader._(this._odf);
  final _Odf _odf;

  static SlideDeck read(List<int> bytes) => OdpReader._(_Odf(bytes))._read();

  SlideDeck _read() {
    var w = 792.0, h = 612.0; // 11 x 8.5 in (LibreOffice 4:3 default)
    final layout =
        _odf.styles
            ?.findAllElements('page-layout-properties', namespaceUri: '*')
            .where((e) => _Odf.a(e, 'page-width') != null)
            .firstOrNull;
    if (layout != null) {
      w = _Odf.len(_Odf.a(layout, 'page-width')) ?? w;
      h = _Odf.len(_Odf.a(layout, 'page-height')) ?? h;
    }
    final slides = <SlideData>[];
    final pres =
        _odf.content!
            .findAllElements('presentation', namespaceUri: '*')
            .firstOrNull;
    for (final page in (pres?.childElements ?? const <XmlElement>[]).where(
      (e) => e.localName == 'page',
    )) {
      final shapes = <SlideShape>[];
      _shapes(page, shapes);
      slides.add(SlideData(background: _background(page), shapes: shapes));
    }
    if (slides.isEmpty) throw const FormatException('No slides in this file');
    return SlideDeck(width: w, height: h, slides: slides);
  }

  int? _background(XmlElement page) {
    for (final name in [
      _Odf.a(page, 'style-name'),
      // Master page background.
      _masterStyle(_Odf.a(page, 'master-page-name')),
    ]) {
      final ch = _odf.chain(name, 'drawing-page');
      if (_Odf.prop(ch, 'drawing-page-properties', 'fill') == 'solid') {
        final c = _Odf.hex(
          _Odf.prop(ch, 'drawing-page-properties', 'fill-color'),
        );
        if (c != null) return 0xFF000000 | c;
      }
    }
    return null;
  }

  String? _masterStyle(String? master) {
    if (master == null) return null;
    final m =
        _odf.styles
            ?.findAllElements('master-page', namespaceUri: '*')
            .where((e) => _Odf.a(e, 'name') == master)
            .firstOrNull;
    return _Odf.a(m, 'style-name');
  }

  void _shapes(XmlElement parent, List<SlideShape> out) {
    for (final e in parent.childElements) {
      switch (e.localName) {
        case 'g':
          _shapes(e, out);
        case 'frame':
          final s = _frame(e);
          if (s != null) out.add(s);
        case 'custom-shape' || 'rect' || 'ellipse' || 'circle':
          out.add(_shape(e));
        default:
          break;
      }
    }
  }

  (double, double, double, double) _box(XmlElement e) => (
    _Odf.len(_Odf.a(e, 'x')) ?? 0,
    _Odf.len(_Odf.a(e, 'y')) ?? 0,
    _Odf.len(_Odf.a(e, 'width')) ?? 0,
    _Odf.len(_Odf.a(e, 'height')) ?? 0,
  );

  /// Graphic / presentation style chain of a shape.
  List<XmlElement> _graphic(XmlElement e) {
    final ps = _Odf.a(e, 'style-name');
    final ch = _odf.chain(ps, 'graphic');
    final pres =
        e.attributes
            .where(
              (at) =>
                  at.localName == 'style-name' &&
                  at.namespacePrefix == 'presentation',
            )
            .firstOrNull
            ?.value;
    return [..._odf.chain(pres, 'presentation'), ...ch];
  }

  SlideShape? _frame(XmlElement e) {
    final (x, y, w, h) = _box(e);
    final img = _Odf.c(e, 'image');
    final tb = _Odf.c(e, 'text-box');
    final table = _Odf.c(e, 'table');
    final gch = _graphic(e);
    final cls =
        e.attributes.where((at) => at.localName == 'class').firstOrNull?.value;
    if (table != null) return _table(table, x, y, w, h);
    if (tb != null) {
      return SlideShape(
        kind: SlideShapeKind.text,
        x: x,
        y: y,
        w: w,
        h: h,
        fill: _fill(gch),
        line: _line(gch),
        anchor: _anchor(gch),
        paragraphs: _paras(
          tb,
          gch,
          defaultSize: cls == 'title' ? 44 : (cls == 'subtitle' ? 32 : 18),
        ),
      );
    }
    if (img != null) {
      final href = _Odf.a(img, 'href') ?? '';
      final bytes = _odf.files[href.replaceFirst(RegExp(r'^\./'), '')];
      if (bytes != null && bytes.isNotEmpty) {
        return SlideShape(
          kind: SlideShapeKind.picture,
          x: x,
          y: y,
          w: w,
          h: h,
          image: bytes,
        );
      }
      // A picture in a format we can't place: keep its text, if any.
      final paras = _paras(img, gch);
      if (paras.isNotEmpty) {
        return SlideShape(
          kind: SlideShapeKind.text,
          x: x,
          y: y,
          w: w,
          h: h,
          paragraphs: paras,
        );
      }
    }
    return null;
  }

  SlideShape _shape(XmlElement e) {
    final (x, y, w, h) = _box(e);
    final gch = _graphic(e);
    final geo = _Odf.c(e, 'enhanced-geometry');
    final type = _Odf.a(geo, 'type') ?? '';
    final ellipse =
        e.localName == 'ellipse' ||
        e.localName == 'circle' ||
        type == 'ellipse';
    return SlideShape(
      kind: SlideShapeKind.shape,
      x: x,
      y: y,
      w: w,
      h: h,
      fill:
          _fill(gch) ??
          (_Odf.prop(gch, 'graphic-properties', 'fill') == 'none'
              ? null
              : 0xFF729FCF),
      line:
          _line(gch) ??
          (_Odf.prop(gch, 'graphic-properties', 'stroke') == 'none'
              ? null
              : 0xFF3465A4),
      ellipse: ellipse,
      geom:
          ellipse
              ? 'ellipse'
              : (type == 'round-rectangle' ? 'roundRect' : null),
      anchor: _anchor(gch, fallback: 'ctr'),
      paragraphs: _paras(e, gch, align: 'ctr'),
    );
  }

  int? _fill(List<XmlElement> ch) {
    if (_Odf.prop(ch, 'graphic-properties', 'fill') != 'solid') return null;
    final c = _Odf.hex(_Odf.prop(ch, 'graphic-properties', 'fill-color'));
    return c == null ? null : 0xFF000000 | c;
  }

  int? _line(List<XmlElement> ch) {
    final s = _Odf.prop(ch, 'graphic-properties', 'stroke');
    if (s == null || s == 'none') return null;
    final c = _Odf.hex(_Odf.prop(ch, 'graphic-properties', 'stroke-color'));
    return c == null ? null : 0xFF000000 | c;
  }

  String _anchor(List<XmlElement> ch, {String fallback = 't'}) =>
      switch (_Odf.prop(ch, 'graphic-properties', 'textarea-vertical-align')) {
        'middle' => 'ctr',
        'bottom' => 'b',
        'top' => 't',
        _ => fallback,
      };

  SlideShape _table(XmlElement t, double x, double y, double w, double h) {
    final rows = <List<SlideCell>>[];
    for (final r in t.descendantElements.where(
      (e) => e.localName == 'table-row',
    )) {
      final cells = <SlideCell>[];
      for (final c in r.childElements) {
        if (c.localName != 'table-cell' &&
            c.localName != 'covered-table-cell') {
          continue;
        }
        final cch = _odf.chain(_Odf.a(c, 'style-name'), 'table-cell');
        final fillHex = _Odf.hex(
          _Odf.prop(cch, 'graphic-properties', 'fill-color') ??
              _Odf.prop(cch, 'table-cell-properties', 'background-color'),
        );
        cells.add(
          SlideCell(
            _paras(c, const [], defaultSize: 14),
            fill: fillHex == null ? null : 0xFF000000 | fillHex,
            gridSpan:
                int.tryParse(_Odf.a(c, 'number-columns-spanned') ?? '') ?? 1,
            rowSpan: int.tryParse(_Odf.a(c, 'number-rows-spanned') ?? '') ?? 1,
            hMerge: c.localName == 'covered-table-cell',
            borderColors: const [
              0xFF808080,
              0xFF808080,
              0xFF808080,
              0xFF808080,
            ],
            borderWidths: const [0.5, 0.5, 0.5, 0.5],
          ),
        );
      }
      rows.add(cells);
    }
    final cols = rows.fold<int>(0, (m, r) => math.max(m, r.length));
    return SlideShape(
      kind: SlideShapeKind.table,
      x: x,
      y: y,
      w: w,
      h: h,
      cells: rows,
      table: [
        for (final r in rows) [for (final c in r) c.text],
      ],
      colWidths: cols == 0 ? const [] : List.filled(cols, w / cols),
      rowHeights:
          rows.isEmpty ? const [] : List.filled(rows.length, h / rows.length),
    );
  }

  /// Paragraphs (text:p, text:h, lists) inside [e].
  List<SlideParagraph> _paras(
    XmlElement e,
    List<XmlElement> shapeChain, {
    double defaultSize = 18,
    String align = 'l',
  }) {
    final out = <SlideParagraph>[];
    void block(XmlElement el, int level, bool bullet) {
      for (final ch in el.childElements) {
        switch (ch.localName) {
          case 'p' || 'h':
            out.add(_para(ch, shapeChain, defaultSize, align, level, bullet));
          case 'list':
            for (final item in ch.childElements.where(
              (x) => x.localName == 'list-item' || x.localName == 'list-header',
            )) {
              block(
                item,
                bullet ? level + 1 : level,
                item.localName == 'list-item',
              );
            }
          default:
            break;
        }
      }
    }

    block(e, 0, false);
    return out;
  }

  SlideParagraph _para(
    XmlElement p,
    List<XmlElement> shapeChain,
    double defaultSize,
    String defaultAlign,
    int level,
    bool bullet,
  ) {
    final pch = [
      ...shapeChain,
      ..._odf.chain(_Odf.a(p, 'style-name'), 'paragraph'),
    ];
    final base = _style(pch, _RunStyle(size: defaultSize));
    final runs = <SlideRun>[];
    void walk(XmlNode n, _RunStyle st) {
      if (n is XmlText) {
        if (n.value.isNotEmpty) runs.add(st.run(n.value));
      } else if (n is XmlElement) {
        switch (n.localName) {
          case 'span':
            final s2 = _style(_odf.chain(_Odf.a(n, 'style-name'), 'text'), st);
            for (final c in n.children) {
              walk(c, s2);
            }
          case 's':
            runs.add(st.run(' ' * (int.tryParse(_Odf.a(n, 'c') ?? '') ?? 1)));
          case 'tab':
            runs.add(st.run('\t'));
          case 'line-break':
            runs.add(st.run('\n'));
          case 'a':
            for (final c in n.children) {
              walk(c, st);
            }
          default:
            break;
        }
      }
    }

    for (final c in p.children) {
      walk(c, base);
    }
    final ta = _Odf.prop(pch, 'paragraph-properties', 'text-align');
    return SlideParagraph(
      runs.isEmpty ? [base.run('')] : runs,
      align: switch (ta) {
        'center' => 'ctr',
        'end' || 'right' => 'r',
        'justify' => 'just',
        'start' || 'left' => 'l',
        _ => defaultAlign,
      },
      bullet: bullet,
      level: level,
      spaceBefore:
          _Odf.len(_Odf.prop(pch, 'paragraph-properties', 'margin-top')) ?? 0,
      spaceAfter:
          _Odf.len(_Odf.prop(pch, 'paragraph-properties', 'margin-bottom')) ??
          0,
    );
  }

  _RunStyle _style(List<XmlElement> chain, _RunStyle base) {
    var st = base;
    for (final s in chain) {
      final tp = _Odf.c(s, 'text-properties');
      if (tp == null) continue;
      final size = _Odf.a(tp, 'font-size');
      final w = _Odf.a(tp, 'font-weight');
      final i = _Odf.a(tp, 'font-style');
      final u = _Odf.a(tp, 'text-underline-style');
      final lt = _Odf.a(tp, 'text-line-through-style');
      final color = _Odf.hex(_Odf.a(tp, 'color'));
      final font = (_Odf.a(tp, 'font-name') ?? _Odf.a(tp, 'font-family'))
          ?.replaceAll("'", '');
      st = _RunStyle(
        size:
            size == null
                ? st.size
                : (size.endsWith('%')
                    ? st.size *
                        (double.tryParse(size.replaceAll('%', '')) ?? 100) /
                        100
                    : (_Odf.len(size) ?? st.size)),
        bold:
            w == null
                ? st.bold
                : (w == 'bold' || (int.tryParse(w) ?? 400) >= 600),
        italic: i == null ? st.italic : i != 'normal',
        underline: u == null ? st.underline : u != 'none',
        strike: lt == null ? st.strike : lt != 'none',
        color: color == null ? st.color : 0xFF000000 | color,
        font: font ?? st.font,
      );
    }
    return st;
  }
}

class _RunStyle {
  final double size;
  final bool bold, italic, underline, strike;
  final int? color;
  final String? font;
  const _RunStyle({
    this.size = 18,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color,
    this.font,
  });

  SlideRun run(String text) => SlideRun(
    text,
    size: size,
    bold: bold,
    italic: italic,
    underline: underline,
    strike: strike,
    color: color,
    font: font,
  );
}
