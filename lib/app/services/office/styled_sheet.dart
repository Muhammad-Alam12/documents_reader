import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../convert/rich/rich_model.dart' show RBorder;
import 'office_zip.dart';
import 'sheet_model.dart';

/// A spreadsheet with its look, for Excel -> PDF: cell fonts, colours,
/// fills, borders, alignment, wrapping, number formats, column widths and
/// row heights (points), merged cells, pictures and the print settings.
class XStyle {
  final String font;
  final double size;
  final bool bold, italic, underline, strike;
  final int? color, fill;
  final RBorder? top, left, bottom, right;

  /// general, left, center, right, fill, justify, centerContinuous,
  /// distributed.
  final String hAlign;

  /// top, center, bottom.
  final String vAlign;
  final bool wrap, shrink;
  final int indent;
  final int rotation;

  const XStyle({
    this.font = 'Calibri',
    this.size = 11,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color,
    this.fill,
    this.top,
    this.left,
    this.bottom,
    this.right,
    this.hAlign = 'general',
    this.vAlign = 'bottom',
    this.wrap = false,
    this.shrink = false,
    this.indent = 0,
    this.rotation = 0,
  });

  bool get hasBorder =>
      (top?.width ?? 0) > 0 ||
      (left?.width ?? 0) > 0 ||
      (bottom?.width ?? 0) > 0 ||
      (right?.width ?? 0) > 0;
}

class XCellV {
  final String text;
  final int style;

  /// Numbers (and dates) align right under "general".
  final bool number;
  final bool boolean;

  /// Colour from the number format ([Red]…).
  final int? fmtColor;
  const XCellV(
    this.text,
    this.style, {
    this.number = false,
    this.boolean = false,
    this.fmtColor,
  });
}

class XPicture {
  final Uint8List bytes;

  /// Points from the sheet's top-left corner.
  final double x, y, w, h;
  final String alt;
  const XPicture(this.bytes, this.x, this.y, this.w, this.h, {this.alt = ''});
}

class XPrint {
  /// null: not set in the file.
  final bool? landscape;
  final bool fitToPage;
  final int fitWidth, fitHeight;
  final int scale;

  /// Paper in points (null: A4 / Letter by locale -> A4).
  final double? paperW, paperH;

  /// Inches -> points.
  final double left, right, top, bottom, header, footer;
  final bool gridLines, hCentered, vCentered;
  final String headerText, footerText;

  /// 0-based inclusive print area (null: used range).
  final (int, int, int, int)? area;

  const XPrint({
    this.landscape,
    this.fitToPage = false,
    this.fitWidth = 1,
    this.fitHeight = 1,
    this.scale = 100,
    this.paperW,
    this.paperH,
    this.left = 50.4,
    this.right = 50.4,
    this.top = 54,
    this.bottom = 54,
    this.header = 21.6,
    this.footer = 21.6,
    this.gridLines = false,
    this.hCentered = false,
    this.vCentered = false,
    this.headerText = '',
    this.footerText = '',
    this.area,
  });
}

class XSheetStyled {
  final String name;
  final Map<int, XCellV> cells; // SheetData.key(r, c)
  final Map<int, int> rowStyles, colStyles; // fill of empty cells
  final Map<int, double> colWidths, rowHeights; // points
  final double defaultColWidth, defaultRowHeight;
  final List<SheetMerge> merges;
  final List<XPicture> pictures;
  final XPrint print;
  final bool showGrid;

  const XSheetStyled({
    required this.name,
    required this.cells,
    this.rowStyles = const {},
    this.colStyles = const {},
    this.colWidths = const {},
    this.rowHeights = const {},
    this.defaultColWidth = 48,
    this.defaultRowHeight = 15,
    this.merges = const [],
    this.pictures = const [],
    this.print = const XPrint(),
    this.showGrid = true,
  });

  double colW(int c) => colWidths[c] ?? defaultColWidth;
  double rowH(int r) => rowHeights[r] ?? defaultRowHeight;

  /// Used range: rows and columns with content, fills, merges or pictures.
  (int, int) usedSize(List<XStyle> styles) {
    var rows = 0, cols = 0;
    cells.forEach((k, v) {
      final r = k ~/ 100000, c = k % 100000;
      final st = v.style < styles.length ? styles[v.style] : null;
      if (v.text.isEmpty && st?.fill == null && !(st?.hasBorder ?? false)) {
        return;
      }
      rows = math.max(rows, r + 1);
      cols = math.max(cols, c + 1);
    });
    for (final m in merges) {
      rows = math.max(rows, m.lastRow + 1);
      cols = math.max(cols, m.lastCol + 1);
    }
    for (final p in pictures) {
      var y = 0.0, r = 0;
      while (y < p.y + p.h && r < 5000) {
        y += rowH(r);
        r++;
      }
      var x = 0.0, c = 0;
      while (x < p.x + p.w && c < 500) {
        x += colW(c);
        c++;
      }
      rows = math.max(rows, r);
      cols = math.max(cols, c);
    }
    return (rows, cols);
  }
}

class XWorkbook {
  final List<XSheetStyled> sheets;
  final List<XStyle> styles;
  const XWorkbook(this.sheets, this.styles);
}

/// Reads .xlsx files with their styles; other workbooks (XLS, CSV, HTML,
/// SpreadsheetML) come in through [fromWorkbook] with the default look.
class StyledSheetReader {
  StyledSheetReader._(this._arc);
  final Archive _arc;

  static const _emu = 12700.0;

  static XWorkbook readXlsx(List<int> bytes) =>
      StyledSheetReader._(OfficeArchive.decode(bytes))._read();

  /// A workbook read without styles (CSV, XLS…): text, merged cells,
  /// column widths and bold cells kept; columns without a width are sized
  /// to their text.
  static XWorkbook fromWorkbook(
    Workbook wb, {
    bool boldFirstRow = false,
    double Function(String text, bool bold)? measure,
  }) {
    const plain = XStyle();
    const bold = XStyle(bold: true);
    final sheets = <XSheetStyled>[];
    for (final s in wb.sheets) {
      final cells = <int, XCellV>{};
      s.cells.forEach((k, v) {
        final b = s.bold.contains(k) || (boldFirstRow && k ~/ 100000 == 0);
        final num = RegExp(
          r'^[-+]?[\d,]*\.?\d+(E[-+]?\d+)?%?$',
        ).hasMatch(v.trim());
        cells[k] = XCellV(v, b ? 1 : 0, number: num);
      });
      final widths = <int, double>{};
      for (var c = 0; c < s.colCount; c++) {
        final px = s.colWidths[c];
        if (px != null) {
          widths[c] = px * 0.75;
          continue;
        }
        var w = 0.0;
        for (var r = 0; r < math.min(s.rowCount, 400); r++) {
          final t = s.cell(r, c);
          if (t.isEmpty) continue;
          // Merged cells do not size their first column.
          if (s.merges.any(
            (m) => m.firstRow == r && m.firstCol == c && m.colSpan > 1,
          )) {
            continue;
          }
          final m =
              measure != null
                  ? measure(t, s.bold.contains(SheetData.key(r, c)))
                  : t.length * 5.5;
          w = math.max(w, m);
        }
        widths[c] = (w + 8).clamp(30.0, 260.0);
      }
      final heights = <int, double>{
        for (final e in s.rowHeights.entries) e.key: e.value * 0.75,
      };
      sheets.add(
        XSheetStyled(
          name: s.name,
          cells: cells,
          colWidths: widths,
          rowHeights: heights,
          merges: s.merges,
        ),
      );
    }
    return XWorkbook(sheets, const [plain, bold]);
  }

  // ------------------------------------------------------------ helpers
  XmlDocument? _xml(String path) {
    final f = _arc.findFile(path);
    if (f == null) return null;
    try {
      return XmlDocument.parse(
        utf8.decode(f.content as List<int>, allowMalformed: true),
      );
    } catch (_) {
      return null;
    }
  }

  Uint8List? _bytes(String path) {
    final f = _arc.findFile(path);
    return f == null ? null : Uint8List.fromList(f.content as List<int>);
  }

  static XmlElement? _c(XmlElement? e, String local) {
    if (e == null) return null;
    for (final c in e.childElements) {
      if (c.localName == local) return c;
    }
    return null;
  }

  static Iterable<XmlElement> _cs(XmlElement? e, String local) =>
      e == null ? const [] : e.childElements.where((c) => c.localName == local);

  static String? _a(XmlElement? e, String local) {
    if (e == null) return null;
    for (final a in e.attributes) {
      if (a.localName == local) return a.value;
    }
    return null;
  }

  Map<String, String> _rels(String part) {
    final dir =
        part.contains('/') ? part.substring(0, part.lastIndexOf('/')) : '';
    final name = part.split('/').last;
    final doc = _xml('$dir/_rels/$name.rels');
    final out = <String, String>{};
    if (doc == null) return out;
    for (final r in doc.findAllElements('Relationship', namespaceUri: '*')) {
      if (r.getAttribute('TargetMode') == 'External') continue;
      out[r.getAttribute('Id') ?? ''] = _resolve(
        dir,
        r.getAttribute('Target') ?? '',
      );
    }
    return out;
  }

  static String _resolve(String dir, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final parts = [...dir.split('/'), ...target.split('/')];
    final out = <String>[];
    for (final p in parts) {
      if (p == '..') {
        if (out.isNotEmpty) out.removeLast();
      } else if (p.isNotEmpty && p != '.') {
        out.add(p);
      }
    }
    return out.join('/');
  }

  final _theme = <int>[];

  static const _indexed = [
    0x000000,
    0xFFFFFF,
    0xFF0000,
    0x00FF00,
    0x0000FF,
    0xFFFF00,
    0xFF00FF,
    0x00FFFF, //
    0x000000,
    0xFFFFFF,
    0xFF0000,
    0x00FF00,
    0x0000FF,
    0xFFFF00,
    0xFF00FF,
    0x00FFFF,
    0x800000,
    0x008000,
    0x000080,
    0x808000,
    0x800080,
    0x008080,
    0xC0C0C0,
    0x808080,
    0x9999FF,
    0x993366,
    0xFFFFCC,
    0xCCFFFF,
    0x660066,
    0xFF8080,
    0x0066CC,
    0xCCCCFF,
    0x000080,
    0xFF00FF,
    0xFFFF00,
    0x00FFFF,
    0x800080,
    0x800000,
    0x008080,
    0x0000FF,
    0x00CCFF,
    0xCCFFFF,
    0xCCFFCC,
    0xFFFF99,
    0x99CCFF,
    0xFF99CC,
    0xCC99FF,
    0xFFCC99,
    0x3366FF,
    0x33CCCC,
    0x99CC00,
    0xFFCC00,
    0xFF9900,
    0xFF6600,
    0x666699,
    0x969696,
    0x003366,
    0x339966,
    0x003300,
    0x333300,
    0x993300,
    0x993366,
    0x333399,
    0x333333,
  ];

  int? _color(XmlElement? e) {
    if (e == null) return null;
    if (_a(e, 'auto') == '1') return null;
    int? base;
    final rgb = _a(e, 'rgb');
    if (rgb != null && rgb.length >= 6) {
      base = int.tryParse(rgb.substring(rgb.length - 6), radix: 16);
      if (rgb.length == 8 && rgb.startsWith('00') && base == 0) base = 0;
    }
    final th = int.tryParse(_a(e, 'theme') ?? '');
    if (base == null && th != null) {
      // Excel's theme indexes swap dark/light pairs of the scheme.
      const map = [1, 0, 3, 2, 4, 5, 6, 7, 8, 9, 10, 11];
      final i = th < map.length ? map[th] : th;
      if (i < _theme.length) base = _theme[i];
    }
    final ix = int.tryParse(_a(e, 'indexed') ?? '');
    if (base == null && ix != null) {
      if (ix == 64 || ix == 65) return null; // system fore/back
      if (ix < _indexed.length) base = _indexed[ix];
    }
    if (base == null) return null;
    final tint = double.tryParse(_a(e, 'tint') ?? '') ?? 0;
    if (tint != 0) {
      int ch(int v) => (tint > 0 ? v + (255 - v) * tint : v * (1 + tint))
          .round()
          .clamp(0, 255);
      base =
          (ch((base >> 16) & 0xFF) << 16) |
          (ch((base >> 8) & 0xFF) << 8) |
          ch(base & 0xFF);
    }
    return base;
  }

  // -------------------------------------------------------------- read
  final _numFmts = <int, String>{};
  final _xfFmt = <int>[];

  XWorkbook _read() {
    final theme = _xml('xl/theme/theme1.xml');
    final scheme =
        theme?.findAllElements('clrScheme', namespaceUri: '*').firstOrNull;
    for (final c in scheme?.childElements ?? const <XmlElement>[]) {
      for (final v in c.childElements) {
        final hex =
            v.localName == 'srgbClr'
                ? int.tryParse(v.getAttribute('val') ?? '', radix: 16)
                : v.localName == 'sysClr'
                ? int.tryParse(v.getAttribute('lastClr') ?? '', radix: 16)
                : null;
        if (hex != null) _theme.add(hex);
      }
    }
    final styles = _readStyles();
    final shared = <String>[];
    final sst = _xml('xl/sharedStrings.xml');
    for (final si in sst?.rootElement.childElements ?? const <XmlElement>[]) {
      if (si.localName == 'si') shared.add(_siText(si));
    }
    final wb = _xml('xl/workbook.xml');
    final pr = wb?.findAllElements('workbookPr', namespaceUri: '*').firstOrNull;
    final date1904 = _a(pr, 'date1904') == '1' || _a(pr, 'date1904') == 'true';
    final rels = _rels('xl/workbook.xml');
    final sheets = <XSheetStyled>[];
    final defNames = <String, String>{};
    for (final d
        in wb?.findAllElements('definedName', namespaceUri: '*') ??
            const <XmlElement>[]) {
      if (_a(d, 'name') == '_xlnm.Print_Area') {
        defNames[_a(d, 'localSheetId') ?? ''] = d.innerText;
      }
    }
    var idx = 0;
    for (final s
        in wb?.findAllElements('sheet', namespaceUri: '*') ??
            const <XmlElement>[]) {
      final id = _a(s, 'id');
      final path = rels[id];
      final state = _a(s, 'state');
      final local = '${idx++}';
      if (path == null || state == 'hidden' || state == 'veryHidden') continue;
      final doc = _xml(path);
      if (doc == null) continue;
      sheets.add(
        _sheet(
          _a(s, 'name') ?? 'Sheet',
          path,
          doc,
          shared,
          styles,
          date1904,
          defNames[local],
        ),
      );
    }
    if (sheets.isEmpty)
      throw const FormatException('This workbook has no worksheets');
    return XWorkbook(sheets, styles);
  }

  static String _siText(XmlElement si) {
    final b = StringBuffer();
    for (final e in si.childElements) {
      if (e.localName == 't') {
        b.write(e.innerText);
      } else if (e.localName == 'r') {
        for (final t in e.childElements) {
          if (t.localName == 't') b.write(t.innerText);
        }
      }
    }
    return b.toString();
  }

  List<XStyle> _readStyles() {
    final doc = _xml('xl/styles.xml');
    if (doc == null) return const [XStyle()];
    final root = doc.rootElement;
    for (final f in root.findAllElements('numFmt', namespaceUri: '*')) {
      final id = int.tryParse(_a(f, 'numFmtId') ?? '');
      if (id != null) _numFmts[id] = _a(f, 'formatCode') ?? '';
    }
    final fonts = <XmlElement>[..._cs(_c(root, 'fonts'), 'font')];
    final fills = <XmlElement>[..._cs(_c(root, 'fills'), 'fill')];
    final borders = <XmlElement>[..._cs(_c(root, 'borders'), 'border')];
    final out = <XStyle>[];
    for (final xf in _cs(_c(root, 'cellXfs'), 'xf')) {
      final fi = int.tryParse(_a(xf, 'fontId') ?? '') ?? 0;
      final fl = int.tryParse(_a(xf, 'fillId') ?? '') ?? 0;
      final bi = int.tryParse(_a(xf, 'borderId') ?? '') ?? 0;
      _xfFmt.add(int.tryParse(_a(xf, 'numFmtId') ?? '') ?? 0);
      final font = fi < fonts.length ? fonts[fi] : null;
      bool on(String n) {
        final e = _c(font, n);
        if (e == null) return false;
        final v = _a(e, 'val');
        return v == null || v == '1' || v == 'true';
      }

      int? fill;
      final f = fl < fills.length ? fills[fl] : null;
      final pf = _c(f, 'patternFill');
      if (pf != null) {
        final type =
            _a(pf, 'patternType') ??
            (_c(pf, 'fgColor') != null ? 'solid' : 'none');
        if (type != 'none') {
          fill = _color(_c(pf, 'fgColor')) ?? _color(_c(pf, 'bgColor'));
          if (type != 'solid' && fill != null) {
            // Patterns: a lighter mix of the colour.
            int ch(int v) => (v + (255 - v) * 0.5).round();
            fill =
                (ch((fill >> 16) & 0xFF) << 16) |
                (ch((fill >> 8) & 0xFF) << 8) |
                ch(fill & 0xFF);
          }
        }
      }
      final gf = _c(f, 'gradientFill');
      if (gf != null) {
        fill = _color(_c(_cs(gf, 'stop').firstOrNull, 'color'));
      }
      final b = bi < borders.length ? borders[bi] : null;
      RBorder? side(String n) {
        final e =
            _c(b, n) ??
            (n == 'left'
                ? _c(b, 'start')
                : n == 'right'
                ? _c(b, 'end')
                : null);
        final st = _a(e, 'style');
        if (e == null || st == null || st == 'none') return null;
        final w = switch (st) {
          'hair' => 0.25,
          'thin' || 'dashed' || 'dotted' || 'dashDot' || 'dashDotDot' => 0.5,
          'medium' ||
          'mediumDashed' ||
          'mediumDashDot' ||
          'mediumDashDotDot' ||
          'slantDashDot' => 1.0,
          'thick' => 1.5,
          'double' => 0.5,
          _ => 0.5,
        };
        return RBorder(
          width: w,
          color: _color(_c(e, 'color')) ?? 0x000000,
          style:
              st == 'double'
                  ? 'double'
                  : st.contains('ash')
                  ? 'dashed'
                  : (st == 'dotted' || st == 'hair' ? 'dotted' : 'single'),
        );
      }

      final al = _c(xf, 'alignment');
      final u = _c(font, 'u');
      out.add(
        XStyle(
          font: _a(_c(font, 'name'), 'val') ?? 'Calibri',
          size: double.tryParse(_a(_c(font, 'sz'), 'val') ?? '') ?? 11,
          bold: on('b'),
          italic: on('i'),
          underline: u != null && _a(u, 'val') != 'none',
          strike: on('strike'),
          color: _color(_c(font, 'color')),
          fill: fill,
          top: side('top'),
          left: side('left'),
          bottom: side('bottom'),
          right: side('right'),
          hAlign: _a(al, 'horizontal') ?? 'general',
          vAlign: switch (_a(al, 'vertical')) {
            'top' => 'top',
            'center' || 'distributed' || 'justify' => 'center',
            _ => 'bottom',
          },
          wrap: _a(al, 'wrapText') == '1' || _a(al, 'wrapText') == 'true',
          shrink: _a(al, 'shrinkToFit') == '1',
          indent: int.tryParse(_a(al, 'indent') ?? '') ?? 0,
          rotation: int.tryParse(_a(al, 'textRotation') ?? '') ?? 0,
        ),
      );
    }
    if (out.isEmpty) out.add(const XStyle());
    return out;
  }

  XSheetStyled _sheet(
    String name,
    String path,
    XmlDocument doc,
    List<String> shared,
    List<XStyle> styles,
    bool date1904,
    String? printArea,
  ) {
    final root = doc.rootElement;
    final fmt = _c(root, 'sheetFormatPr');
    final baseW = double.tryParse(_a(fmt, 'baseColWidth') ?? '') ?? 8;
    final defW = double.tryParse(_a(fmt, 'defaultColWidth') ?? '');
    // Stored widths are characters of the default font including the
    // cell padding (Calibri 11: 7 px per character), 96 px per inch.
    double chars(double w) => (w * 7).roundToDouble() * 0.75;
    final defaultColWidth = defW != null ? chars(defW) : (baseW * 7 + 8) * 0.75;
    final defaultRowHeight =
        double.tryParse(_a(fmt, 'defaultRowHeight') ?? '') ?? 15;
    final colWidths = <int, double>{};
    final colStyles = <int, int>{};
    for (final col in root.findAllElements('col', namespaceUri: '*')) {
      final min = int.tryParse(_a(col, 'min') ?? '') ?? 0;
      final max = int.tryParse(_a(col, 'max') ?? '') ?? 0;
      final w = double.tryParse(_a(col, 'width') ?? '');
      final hidden = _a(col, 'hidden') == '1' || _a(col, 'hidden') == 'true';
      final st = int.tryParse(_a(col, 'style') ?? '');
      if (min < 1) continue;
      for (var c = min; c <= max && c <= 1024; c++) {
        if (hidden) {
          colWidths[c - 1] = 0;
        } else if (w != null) {
          colWidths[c - 1] = chars(w);
        }
        if (st != null && st > 0) colStyles[c - 1] = st;
      }
    }
    final rowHeights = <int, double>{};
    final rowStyles = <int, int>{};
    final cells = <int, XCellV>{};
    var ri = -1;
    final data = _c(root, 'sheetData');
    for (final row in _cs(data, 'row')) {
      ri = (int.tryParse(_a(row, 'r') ?? '') ?? ri + 2) - 1;
      if (ri >= 20000) break;
      final ht = double.tryParse(_a(row, 'ht') ?? '');
      if (_a(row, 'hidden') == '1' || _a(row, 'hidden') == 'true') {
        rowHeights[ri] = 0;
      } else if (ht != null) {
        rowHeights[ri] = ht;
      }
      final rs = int.tryParse(_a(row, 's') ?? '');
      if (rs != null && _a(row, 'customFormat') == '1') rowStyles[ri] = rs;
      var ci = -1;
      for (final c in _cs(row, 'c')) {
        final ref = _a(c, 'r');
        final pos = ref == null ? null : parseCellRef(ref);
        ci = pos?.$2 ?? ci + 1;
        final r = pos?.$1 ?? ri;
        final t = _a(c, 't');
        final s = int.tryParse(_a(c, 's') ?? '') ?? 0;
        String? v;
        String? inline;
        for (final e in c.childElements) {
          if (e.localName == 'v') v = e.innerText;
          if (e.localName == 'is') inline = _siText(e);
        }
        String text;
        var number = false, boolean = false;
        int? fcol;
        switch (t) {
          case 's':
            text = shared.elementAtOrNull(int.tryParse(v ?? '') ?? -1) ?? '';
          case 'inlineStr':
            text = inline ?? '';
          case 'b':
            text = v == '1' ? 'TRUE' : (v == null ? '' : 'FALSE');
            boolean = true;
          case 'str':
          case 'e':
            text = v ?? '';
            if (t == 'e') boolean = true;
          case 'd':
            text = (v ?? '').replaceFirst('T', ' ');
            number = true;
          default:
            final n = double.tryParse(v ?? '');
            if (n == null) {
              text = v ?? '';
            } else {
              final id = s < _xfFmt.length ? _xfFmt[s] : 0;
              final r = NumFmt.format(n, id, _numFmts[id], date1904: date1904);
              text = r.$1;
              fcol = r.$2;
              number = true;
            }
        }
        if (text.isEmpty && s == 0) continue;
        cells[SheetData.key(r, ci)] = XCellV(
          text,
          s,
          number: number,
          boolean: boolean,
          fmtColor: fcol,
        );
      }
    }
    final merges = <SheetMerge>[];
    for (final m in root.findAllElements('mergeCell', namespaceUri: '*')) {
      final ref = (_a(m, 'ref') ?? '').split(':');
      if (ref.length != 2) continue;
      final a = parseCellRef(ref[0]), b = parseCellRef(ref[1]);
      if (a == null || b == null) continue;
      merges.add(SheetMerge(a.$1, a.$2, b.$1, b.$2));
    }
    // Print settings.
    final ps = _c(root, 'pageSetup');
    final pm = _c(root, 'pageMargins');
    final po = _c(root, 'printOptions');
    final spr = _c(_c(root, 'sheetPr'), 'pageSetUpPr');
    final hf = _c(root, 'headerFooter');
    final paper = int.tryParse(_a(ps, 'paperSize') ?? '');
    final (pw, ph) = switch (paper) {
      1 => (612.0, 792.0),
      5 => (612.0, 1008.0),
      8 => (841.9, 1190.6),
      9 => (595.3, 841.9),
      11 => (419.5, 595.3),
      _ => (595.3, 841.9),
    };
    double inch(String k, double d) =>
        (double.tryParse(_a(pm, k) ?? '') ?? d) * 72;
    bool yes(XmlElement? e, String k) => _a(e, k) == '1' || _a(e, k) == 'true';
    (int, int, int, int)? area;
    if (printArea != null) {
      final part = printArea
          .split(',')
          .first
          .split('!')
          .last
          .replaceAll(r'$', '');
      final ab = part.split(':');
      if (ab.length == 2) {
        final a = parseCellRef(ab[0]), b = parseCellRef(ab[1]);
        if (a != null && b != null) area = (a.$1, a.$2, b.$1, b.$2);
      }
    }
    final orient = _a(ps, 'orientation');
    final view =
        root.findAllElements('sheetView', namespaceUri: '*').firstOrNull;
    final sheet = XSheetStyled(
      name: name,
      cells: cells,
      rowStyles: rowStyles,
      colStyles: colStyles,
      colWidths: colWidths,
      rowHeights: rowHeights,
      defaultColWidth: defaultColWidth,
      defaultRowHeight: defaultRowHeight,
      merges: merges,
      print: XPrint(
        landscape:
            orient == null || orient == 'default'
                ? null
                : orient == 'landscape',
        fitToPage: yes(spr, 'fitToPage'),
        fitWidth: int.tryParse(_a(ps, 'fitToWidth') ?? '') ?? 1,
        fitHeight: int.tryParse(_a(ps, 'fitToHeight') ?? '') ?? 1,
        scale: int.tryParse(_a(ps, 'scale') ?? '') ?? 100,
        paperW: paper == null ? null : pw,
        paperH: paper == null ? null : ph,
        left: inch('left', 0.7),
        right: inch('right', 0.7),
        top: inch('top', 0.75),
        bottom: inch('bottom', 0.75),
        header: inch('header', 0.3),
        footer: inch('footer', 0.3),
        gridLines: yes(po, 'gridLines'),
        hCentered: yes(po, 'horizontalCentered'),
        vCentered: yes(po, 'verticalCentered'),
        headerText: _c(hf, 'oddHeader')?.innerText ?? '',
        footerText: _c(hf, 'oddFooter')?.innerText ?? '',
        area: area,
      ),
      showGrid: _a(view, 'showGridLines') != '0',
    );
    final pics = _pictures(path, root, sheet);
    if (pics.isEmpty) return sheet;
    return XSheetStyled(
      name: sheet.name,
      cells: sheet.cells,
      rowStyles: sheet.rowStyles,
      colStyles: sheet.colStyles,
      colWidths: sheet.colWidths,
      rowHeights: sheet.rowHeights,
      defaultColWidth: sheet.defaultColWidth,
      defaultRowHeight: sheet.defaultRowHeight,
      merges: sheet.merges,
      pictures: pics,
      print: sheet.print,
      showGrid: sheet.showGrid,
    );
  }

  List<XPicture> _pictures(String path, XmlElement root, XSheetStyled s) {
    final out = <XPicture>[];
    final dr = _c(root, 'drawing');
    final rid = _a(dr, 'id');
    if (rid == null) return out;
    final dpath = _rels(path)[rid];
    if (dpath == null) return out;
    final d = _xml(dpath);
    if (d == null) return out;
    final drels = _rels(dpath);
    double colX(int c, double offEmu) {
      var x = 0.0;
      for (var i = 0; i < c; i++) {
        x += s.colW(i);
      }
      return x + offEmu / _emu;
    }

    double rowY(int r, double offEmu) {
      var y = 0.0;
      for (var i = 0; i < r; i++) {
        y += s.rowH(i);
      }
      return y + offEmu / _emu;
    }

    (double, double)? point(XmlElement? m) {
      if (m == null) return null;
      int iv(String n) => int.tryParse(_c(m, n)?.innerText ?? '') ?? 0;
      double dv(String n) => double.tryParse(_c(m, n)?.innerText ?? '') ?? 0;
      return (colX(iv('col'), dv('colOff')), rowY(iv('row'), dv('rowOff')));
    }

    for (final a in d.rootElement.childElements) {
      double x, y, w, h;
      final from = point(_c(a, 'from'));
      switch (a.localName) {
        case 'twoCellAnchor':
          final to = point(_c(a, 'to'));
          if (from == null || to == null) continue;
          x = from.$1;
          y = from.$2;
          w = to.$1 - x;
          h = to.$2 - y;
        case 'oneCellAnchor':
          final ext = _c(a, 'ext');
          if (from == null || ext == null) continue;
          x = from.$1;
          y = from.$2;
          w = (double.tryParse(_a(ext, 'cx') ?? '') ?? 0) / _emu;
          h = (double.tryParse(_a(ext, 'cy') ?? '') ?? 0) / _emu;
        case 'absoluteAnchor':
          final pos = _c(a, 'pos'), ext = _c(a, 'ext');
          x = (double.tryParse(_a(pos, 'x') ?? '') ?? 0) / _emu;
          y = (double.tryParse(_a(pos, 'y') ?? '') ?? 0) / _emu;
          w = (double.tryParse(_a(ext, 'cx') ?? '') ?? 0) / _emu;
          h = (double.tryParse(_a(ext, 'cy') ?? '') ?? 0) / _emu;
        default:
          continue;
      }
      if (w <= 0 || h <= 0) continue;
      final blip =
          a.descendants
              .whereType<XmlElement>()
              .where((e) => e.localName == 'blip')
              .firstOrNull;
      if (blip != null) {
        final target = drels[_a(blip, 'embed')];
        final b = target == null ? null : _bytes(target);
        if (b != null) out.add(XPicture(b, x, y, w, h));
        continue;
      }
      final chart = a.descendants.whereType<XmlElement>().any(
        (e) => e.localName == 'chart',
      );
      if (chart) out.add(XPicture(Uint8List(0), x, y, w, h, alt: 'Chart'));
    }
    return out;
  }
}

/// Excel number formats for display (the common built-in and custom
/// codes: decimals, thousands, percent, currency, scientific, fractions,
/// dates and times, [Red] sections). Returns the text and the colour.
class NumFmt {
  NumFmt._();

  static const builtIn = {
    1: '0',
    2: '0.00',
    3: '#,##0',
    4: '#,##0.00',
    5: r'"$"#,##0_);("$"#,##0)',
    6: r'"$"#,##0_);[Red]("$"#,##0)',
    7: r'"$"#,##0.00_);("$"#,##0.00)',
    8: r'"$"#,##0.00_);[Red]("$"#,##0.00)',
    9: '0%',
    10: '0.00%',
    11: '0.00E+00',
    12: '# ?/?',
    13: '# ??/??',
    14: 'm/d/yyyy',
    15: 'd-mmm-yy',
    16: 'd-mmm',
    17: 'mmm-yy',
    18: 'h:mm AM/PM',
    19: 'h:mm:ss AM/PM',
    20: 'h:mm',
    21: 'h:mm:ss',
    22: 'm/d/yyyy h:mm',
    37: '#,##0_);(#,##0)',
    38: '#,##0_);[Red](#,##0)',
    39: '#,##0.00_);(#,##0.00)',
    40: '#,##0.00_);[Red](#,##0.00)',
    44: r'_("$"* #,##0.00_);_("$"* \(#,##0.00\);_("$"* "-"??_);_(@_)',
    45: 'mm:ss',
    46: '[h]:mm:ss',
    47: 'mm:ss.0',
    48: '##0.0E+0',
    49: '@',
  };

  static (String, int?) format(
    double v,
    int id,
    String? custom, {
    bool date1904 = false,
  }) {
    final code = custom ?? builtIn[id];
    if (code == null || code.isEmpty || code.toLowerCase() == 'general') {
      return (_general(v), null);
    }
    try {
      return _apply(v, code, date1904);
    } catch (_) {
      return (_general(v), null);
    }
  }

  static String _general(double v) {
    if (v.abs() >= 1e11 || (v != 0 && v.abs() < 1e-9)) {
      return v
          .toStringAsExponential(5)
          .replaceFirst(RegExp(r'\.?0+e'), 'E')
          .replaceFirst('E', 'E+')
          .replaceFirst('E+-', 'E-');
    }
    final s = formatNumber(double.parse(v.toStringAsPrecision(11)));
    return s;
  }

  static (String, int?) _apply(double v, String code, bool date1904) {
    final sections = _split(code);
    var sec = sections[0];
    var value = v;
    var negSection = false;
    if (sections.length >= 2 && v < 0) {
      sec = sections[1];
      value = -v;
      negSection = true;
    } else if (sections.length >= 3 && v == 0) {
      sec = sections[2];
    }
    int? color;
    final cm = RegExp(
      r'\[(Red|Blue|Green|Black|White|Yellow|Magenta|Cyan)\]',
      caseSensitive: false,
    ).firstMatch(sec);
    if (cm != null) {
      color = switch (cm[1]!.toLowerCase()) {
        'red' => 0xFF0000,
        'blue' => 0x0000FF,
        'green' => 0x008000,
        'white' => 0xFFFFFF,
        'yellow' => 0xFFFF00,
        'magenta' => 0xFF00FF,
        'cyan' => 0x00FFFF,
        _ => 0x000000,
      };
    }
    // Drop colours, conditions and locale tags.
    sec = sec.replaceAll(
      RegExp(r'\[(?!h\]|hh\]|m\]|mm\]|s\]|ss\])[^\]]*\]', caseSensitive: false),
      '',
    );
    final bare = sec
        .replaceAll(RegExp(r'"[^"]*"'), '')
        .replaceAll(RegExp(r'\\.'), '');
    final isDate =
        RegExp(r'[dmyhs]', caseSensitive: false).hasMatch(bare) &&
        !RegExp(r'[0#?]').hasMatch(bare.replaceAll(RegExp(r'ss\.0+'), 'ss'));
    if (isDate) return (_date(value, sec, date1904), color);
    if (bare.trim() == '@') return (_general(v), color);
    var s = _number(value, sec);
    if (v < 0 && !negSection) s = '-$s';
    return (s, color);
  }

  static List<String> _split(String code) {
    final out = <String>[];
    final b = StringBuffer();
    var quote = false;
    for (var i = 0; i < code.length; i++) {
      final ch = code[i];
      if (ch == '"') quote = !quote;
      if (ch == '\\' && i + 1 < code.length) {
        b.write(ch);
        b.write(code[++i]);
        continue;
      }
      if (ch == ';' && !quote) {
        out.add(b.toString());
        b.clear();
      } else {
        b.write(ch);
      }
    }
    out.add(b.toString());
    return out;
  }

  /// Literal text of a format piece ("$", " kg", \( …), with _x padding
  /// and *x fill dropped.
  static String _lit(String s) {
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == '"') {
        final end = s.indexOf('"', i + 1);
        if (end < 0) break;
        b.write(s.substring(i + 1, end));
        i = end;
      } else if (ch == '\\' && i + 1 < s.length) {
        b.write(s[++i]);
      } else if (ch == '_' && i + 1 < s.length) {
        i++;
        b.write(' ');
      } else if (ch == '*' && i + 1 < s.length) {
        i++;
      } else {
        b.write(ch);
      }
    }
    return b.toString();
  }

  static String _number(double v, String sec) {
    // Split into prefix, numeric pattern and suffix.
    String pat;
    String pre, post;
    final masked = _maskQuotes(sec);
    final mm = RegExp(
      r'[0#?][0#?,.\s]*(?:/[0#?]+)?(?:[eE][+-][0#]+)?',
    ).firstMatch(masked);
    if (mm == null) return _lit(sec).replaceAll('@', _general(v));
    pat = sec.substring(mm.start, mm.end).trimRight();
    pre = _lit(sec.substring(0, mm.start));
    post = _lit(sec.substring(mm.start + pat.length));
    var percent = 0;
    for (final ch in (pre + post).split('')) {
      if (ch == '%') percent++;
    }
    var x = v * math.pow(100, percent);
    // Trailing commas scale by thousands.
    while (pat.endsWith(',')) {
      x /= 1000;
      pat = pat.substring(0, pat.length - 1);
    }
    String body;
    final eIdx = pat.toLowerCase().indexOf('e');
    if (eIdx >= 0) {
      final mant = pat.substring(0, eIdx);
      final dec = mant.contains('.') ? mant.split('.')[1].length : 0;
      var e = 0;
      var mv = x;
      if (mv != 0) {
        e = (math.log(mv.abs()) / math.ln10).floor();
        mv = mv / math.pow(10, e);
      }
      final ed = pat.substring(eIdx + 2).length;
      body =
          '${mv.toStringAsFixed(dec)}E${e < 0 ? '-' : '+'}${e.abs().toString().padLeft(ed, '0')}';
    } else if (pat.contains('/')) {
      final whole = x.truncate();
      final frac = x - whole;
      final denDigits =
          pat.split('/').last.replaceAll(RegExp(r'[^0#?]'), '').length;
      final maxDen = math.pow(10, denDigits).toInt() - 1;
      var bestN = 0, bestD = 1;
      var bestErr = 1.0;
      for (var d = 1; d <= maxDen; d++) {
        final n = (frac * d).round();
        final err = (frac - n / d).abs();
        if (err < bestErr - 1e-12) {
          bestErr = err;
          bestN = n;
          bestD = d;
        }
      }
      body =
          bestN == 0
              ? '$whole'
              : (whole == 0 ? '$bestN/$bestD' : '$whole $bestN/$bestD');
    } else {
      final parts = pat.split('.');
      final intPat = parts[0];
      final decPat = parts.length > 1 ? parts[1] : '';
      final minDec = decPat.replaceAll(RegExp(r'[^0]'), '').length;
      final maxDec = decPat.replaceAll(RegExp(r'[^0#?]'), '').length;
      var s = x.abs().toStringAsFixed(maxDec);
      if (maxDec > minDec && s.contains('.')) {
        var cut = s.length;
        while (cut > 0 &&
            s[cut - 1] == '0' &&
            s.length - cut < maxDec - minDec) {
          cut--;
        }
        s = s.substring(0, cut);
        if (s.endsWith('.')) s = s.substring(0, s.length - 1);
      }
      var ip = s.split('.')[0];
      final dp = s.contains('.') ? s.split('.')[1] : '';
      final minInt = intPat.replaceAll(RegExp(r'[^0]'), '').length;
      ip = ip.padLeft(minInt, '0');
      if (minInt == 0 && ip == '0' && (dp.isNotEmpty || maxDec > 0)) ip = '';
      if (minInt == 0 && ip == '0' && maxDec == 0 && x.abs() < 0.5)
        ip = intPat.contains('#') ? '' : ip;
      if (intPat.contains(',')) {
        ip = ip.replaceAllMapped(
          RegExp(r'(\d)(?=(\d{3})+$)'),
          (m) => '${m[1]},',
        );
      }
      body = dp.isEmpty ? ip : '$ip.$dp';
      if (body.isEmpty) body = '0';
      if (x < 0 && body.replaceAll(RegExp(r'[0.,]'), '').isNotEmpty)
        body = '-$body';
    }
    return '$pre$body$post'.trimRight();
  }

  static String _maskQuotes(String s) {
    final b = StringBuffer();
    var q = false;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == '"') {
        q = !q;
        b.write('\u0001');
      } else if (q) {
        b.write('\u0001');
      } else if (ch == '\\' && i + 1 < s.length) {
        b.write('\u0001\u0001');
        i++;
      } else if ((ch == '_' || ch == '*') && i + 1 < s.length) {
        b.write('\u0001\u0001');
        i++;
      } else {
        b.write(ch);
      }
    }
    return b.toString();
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ];
  static const _days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static String _date(double v, String sec, bool date1904) {
    final base =
        date1904 ? DateTime.utc(1904, 1, 1) : DateTime.utc(1899, 12, 30);
    final d = base.add(Duration(milliseconds: (v * 86400000).round()));
    final ampm = RegExp(r'AM/PM|A/P', caseSensitive: false).hasMatch(sec);
    final out = StringBuffer();
    var i = 0;
    final s = sec;
    String two(int x) => x.toString().padLeft(2, '0');
    bool prevWasHour = false;
    while (i < s.length) {
      final rest = s.substring(i);
      final lower = rest.toLowerCase();
      RegExpMatch? m;
      if (rest.startsWith('"')) {
        final end = s.indexOf('"', i + 1);
        out.write(s.substring(i + 1, end < 0 ? s.length : end));
        i = end < 0 ? s.length : end + 1;
        continue;
      }
      if (rest.startsWith('\\') && rest.length > 1) {
        out.write(rest[1]);
        i += 2;
        continue;
      }
      if (lower.startsWith('am/pm')) {
        out.write(d.hour < 12 ? 'AM' : 'PM');
        i += 5;
        continue;
      }
      if (lower.startsWith('a/p')) {
        out.write(d.hour < 12 ? 'A' : 'P');
        i += 3;
        continue;
      }
      if ((m = RegExp(r'^\[h+\]', caseSensitive: false).firstMatch(rest)) !=
          null) {
        out.write((v * 24).floor());
        i += m!.end;
        prevWasHour = true;
        continue;
      }
      if ((m = RegExp(r'^\[m+\]', caseSensitive: false).firstMatch(rest)) !=
          null) {
        out.write((v * 1440).floor());
        i += m!.end;
        continue;
      }
      if ((m = RegExp(r'^y+', caseSensitive: false).firstMatch(rest)) != null) {
        out.write(m!.end <= 2 ? two(d.year % 100) : '${d.year}');
        i += m.end;
        continue;
      }
      if ((m = RegExp(r'^d+', caseSensitive: false).firstMatch(rest)) != null) {
        final n = m!.end;
        out.write(switch (n) {
          1 => '${d.day}',
          2 => two(d.day),
          3 => _days[d.weekday - 1].substring(0, 3),
          _ => _days[d.weekday - 1],
        });
        i += n;
        continue;
      }
      if ((m = RegExp(r'^h+', caseSensitive: false).firstMatch(rest)) != null) {
        var h = d.hour;
        if (ampm) h = h % 12 == 0 ? 12 : h % 12;
        out.write(m!.end >= 2 ? two(h) : '$h');
        i += m.end;
        prevWasHour = true;
        continue;
      }
      if ((m = RegExp(r'^m+', caseSensitive: false).firstMatch(rest)) != null) {
        final n = m!.end;
        // m after h or before s is minutes.
        final after = s.substring(i + n).replaceAll(RegExp(r'[^a-zA-Z]'), '');
        final minutes = prevWasHour || after.toLowerCase().startsWith('s');
        if (minutes && n <= 2) {
          out.write(n == 2 ? two(d.minute) : '${d.minute}');
        } else {
          out.write(switch (n) {
            1 => '${d.month}',
            2 => two(d.month),
            3 => _months[d.month - 1].substring(0, 3),
            5 => _months[d.month - 1][0],
            _ => _months[d.month - 1],
          });
        }
        prevWasHour = false;
        i += n;
        continue;
      }
      if ((m = RegExp(r'^s+(\.0+)?', caseSensitive: false).firstMatch(rest)) !=
          null) {
        final secs = d.second + d.millisecond / 1000;
        final dec = m!.group(1)?.length ?? 0;
        out.write(
          dec > 1
              ? secs.toStringAsFixed(dec - 1).padLeft(dec + 2, '0')
              : two(d.second),
        );
        i += m.end;
        continue;
      }
      out.write(s[i]);
      i++;
    }
    return out.toString();
  }
}
