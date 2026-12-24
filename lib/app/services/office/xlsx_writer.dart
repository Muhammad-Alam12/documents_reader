import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'sheet_model.dart';

/// The look of a cell beyond bold (PDF -> Excel keeps fonts, sizes,
/// colours, fills, alignment and number formats).
class XFmt {
  final String? font;
  final double? size;
  final bool bold, italic, underline, strike;
  final int? color, fill; // 0xRRGGBB

  /// left, center, right (null: general).
  final String? align;
  final bool wrap;

  /// Thin borders on all four sides.
  final bool border;

  /// Excel number format code, e.g. `#,##0.00` or `0.0%`.
  final String? numFmt;

  const XFmt({
    this.font,
    this.size,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color,
    this.fill,
    this.align,
    this.wrap = false,
    this.border = false,
    this.numFmt,
  });

  String get key =>
      '$font|$size|$bold|$italic|$underline|$strike|$color|$fill|$align|$wrap|$border|$numFmt';
}

/// A picture placed on a sheet (PDF -> Excel keeps the page's pictures):
/// its top-left corner is in cell ([row], [col]) plus an offset, size in
/// points.
class XImage {
  final Uint8List bytes;

  /// 'png' or 'jpeg'.
  final String ext;
  final int row, col;
  final double widthPt, heightPt;
  final double dxPt, dyPt;
  const XImage(
    this.bytes, {
    this.ext = 'png',
    required this.row,
    required this.col,
    required this.widthPt,
    required this.heightPt,
    this.dxPt = 0,
    this.dyPt = 0,
  });
}

/// One cell for [XlsxWriter]: text, a number or a formula (with its cached
/// value, so viewers that don't calculate still show the result).
class XCell {
  final String? text;
  final num? number;
  final String? formula;
  final bool bold;

  /// Shows numbers as "1,234.50" instead of Excel's General format.
  final bool money;

  /// Full formatting (overrides [bold] / [money] when set).
  final XFmt? fmt;

  const XCell.text(String this.text, {this.bold = false, this.fmt})
    : number = null,
      formula = null,
      money = false;
  const XCell.number(
    num this.number, {
    this.bold = false,
    this.money = false,
    this.fmt,
  }) : text = null,
       formula = null;

  /// [formula] without the leading "=", e.g. `SUM(D7:D12)`.
  const XCell.formula(
    String this.formula, {
    this.number,
    this.bold = false,
    this.money = false,
  }) : text = null,
       fmt = null;

  /// Text that looks like a plain number ("12", "1,250.50", "-3.5") becomes
  /// a numeric cell; anything else stays text.
  factory XCell.auto(String v, {bool bold = false}) {
    final n = parseNumber(v);
    return n == null ? XCell.text(v, bold: bold) : XCell.number(n, bold: bold);
  }

  static final _numRe = RegExp(r'^[-+]?(\d{1,3}(,\d{3})+|\d+)(\.\d+)?$');

  /// "1,234.50" -> 1234.5; null for anything that is not just a number.
  static num? parseNumber(String v) {
    final s = v.trim();
    if (s.isEmpty || s.length > 20 || !_numRe.hasMatch(s)) return null;
    // Keep codes with leading zeros (phone numbers, invoice numbers) as text.
    if (RegExp(r'^[-+]?0\d').hasMatch(s)) return null;
    return num.tryParse(s.replaceAll(',', ''));
  }
}

/// One worksheet: rows of cells (null = empty) and optional column widths
/// in characters.
class XSheet {
  final String name;
  final List<List<XCell?>> rows;
  final Map<int, double> colWidths;

  /// Merged ranges and row heights (points).
  final List<SheetMerge> merges;
  final Map<int, double> rowHeights;

  /// Freeze the first row when it looks like a header (default).
  final bool freezeHeader;

  /// Pictures on the sheet.
  final List<XImage> images;
  const XSheet(
    this.name,
    this.rows, {
    this.colWidths = const {},
    this.merges = const [],
    this.rowHeights = const {},
    this.freezeHeader = true,
    this.images = const [],
  });

  /// Plain text rows, numbers detected; [boldFirstRow] marks a header.
  factory XSheet.fromText(
    String name,
    List<List<String>> rows, {
    bool boldFirstRow = false,
  }) => XSheet(name, [
    for (var r = 0; r < rows.length; r++)
      [
        for (final v in rows[r])
          v.isEmpty
              ? null
              : (r == 0 && boldFirstRow
                  ? XCell.text(v, bold: true)
                  : XCell.auto(v)),
      ],
  ], colWidths: autoWidths(rows));

  /// Column widths (in characters) from the longest text per column.
  static Map<int, double> autoWidths(List<List<String>> rows) {
    final w = <int, double>{};
    for (final row in rows) {
      for (var c = 0; c < row.length; c++) {
        final len = row[c].length.clamp(6, 60).toDouble() + 2;
        if ((w[c] ?? 0) < len) w[c] = len;
      }
    }
    return w;
  }

  /// A [SheetData] from the viewer as rows of text.
  static List<List<String>> textRows(SheetData s) => [
    for (var r = 0; r < s.rowCount; r++)
      [for (var c = 0; c < s.colCount; c++) s.cell(r, c)],
  ];
}

/// Writes real Office Open XML workbooks (.xlsx) in pure Dart: shared
/// styles with a bold font and a money format, numeric cells as numbers,
/// formulas with cached values, column widths and several sheets. Opens in
/// Excel, Google Sheets, LibreOffice and DocuAI's own grid viewer.
class XlsxWriter {
  XlsxWriter._();

  // Cell style indexes in styles.xml (cellXfs).
  static const _sBold = 1, _sMoney = 2, _sBoldMoney = 3;

  static Uint8List build(List<XSheet> sheets) {
    if (sheets.isEmpty) sheets = [const XSheet('Sheet1', [])];
    final names = _uniqueNames(sheets.map((s) => s.name).toList());
    final drawings = <int>[
      for (var i = 0; i < sheets.length; i++)
        if (sheets[i].images.isNotEmpty) i,
    ];
    final files = <String, String>{
      '[Content_Types].xml': _contentTypes(sheets.length, drawings.length),
      '_rels/.rels': _rootRels,
      'docProps/app.xml': _app,
      'docProps/core.xml': _core(),
      'xl/workbook.xml': _workbook(names),
      'xl/_rels/workbook.xml.rels': _workbookRels(sheets.length),
      'xl/styles.xml': '',
    };
    final styles = _StyleBook();
    for (final sh in sheets) {
      for (final row in sh.rows) {
        for (final c in row) {
          if (c?.fmt != null) styles.index(c!.fmt!);
        }
      }
    }
    files['xl/styles.xml'] = styles.isEmpty ? _styles : styles.xml();
    _book = styles;
    final media = <String, Uint8List>{};
    var picNo = 0;
    for (var i = 0; i < sheets.length; i++) {
      final d = drawings.indexOf(i);
      files['xl/worksheets/sheet${i + 1}.xml'] = _sheet(
        sheets[i],
        drawing: d >= 0,
      );
      if (d < 0) continue;
      final n = d + 1;
      files['xl/worksheets/_rels/sheet${i + 1}.xml.rels'] =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rIdDr1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing$n.xml"/>'
          '</Relationships>';
      final rels = StringBuffer(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
      );
      final dr = StringBuffer(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
      );
      final imgs = sheets[i].images;
      for (var k = 0; k < imgs.length; k++) {
        final im = imgs[k];
        picNo++;
        final ext = im.ext == 'jpeg' || im.ext == 'jpg' ? 'jpeg' : 'png';
        media['xl/media/image$picNo.$ext'] = im.bytes;
        rels.write(
          '<Relationship Id="rId${k + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image$picNo.$ext"/>',
        );
        int emu(double pt) => (pt * 12700).round();
        final cx = emu(im.widthPt), cy = emu(im.heightPt);
        dr.write(
          '<xdr:oneCellAnchor><xdr:from><xdr:col>${im.col}</xdr:col><xdr:colOff>${emu(im.dxPt)}</xdr:colOff>'
          '<xdr:row>${im.row}</xdr:row><xdr:rowOff>${emu(im.dyPt)}</xdr:rowOff></xdr:from>'
          '<xdr:ext cx="$cx" cy="$cy"/>'
          '<xdr:pic><xdr:nvPicPr><xdr:cNvPr id="${k + 2}" name="Picture ${k + 1}"/>'
          '<xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr></xdr:nvPicPr>'
          '<xdr:blipFill><a:blip r:embed="rId${k + 1}"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>'
          '<xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
          '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic>'
          '<xdr:clientData/></xdr:oneCellAnchor>',
        );
      }
      rels.write('</Relationships>');
      dr.write('</xdr:wsDr>');
      files['xl/drawings/drawing$n.xml'] = dr.toString();
      files['xl/drawings/_rels/drawing$n.xml.rels'] = rels.toString();
    }
    final arc = Archive();
    files.forEach((name, content) {
      final data = utf8.encode(content);
      arc.addFile(ArchiveFile(name, data.length, data));
    });
    media.forEach((name, data) {
      arc.addFile(ArchiveFile(name, data.length, data));
    });
    return Uint8List.fromList(ZipEncoder().encode(arc));
  }

  /// Excel rules: 1-31 characters, none of []:*?/\ and unique (ignoring case).
  static List<String> _uniqueNames(List<String> raw) {
    final out = <String>[];
    for (var i = 0; i < raw.length; i++) {
      var n = raw[i].replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ').trim();
      n = n.replaceAll(RegExp(r"^'+|'+$"), '');
      if (n.isEmpty) n = 'Sheet${i + 1}';
      if (n.length > 31) n = n.substring(0, 31);
      var candidate = n;
      var k = 2;
      while (out.any((o) => o.toLowerCase() == candidate.toLowerCase())) {
        final suffix = ' ($k)';
        candidate =
            (n.length + suffix.length > 31
                ? n.substring(0, 31 - suffix.length)
                : n) +
            suffix;
        k++;
      }
      out.add(candidate);
    }
    return out;
  }

  /// XML text: escaped, without the control characters XML 1.0 forbids.
  static String esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _num(num n) {
    if (n is int) return '$n';
    final d = n.toDouble();
    if (d.isNaN || d.isInfinite) return '0';
    if (d == d.roundToDouble() && d.abs() < 1e15) return '${d.toInt()}';
    return '$d';
  }

  static _StyleBook? _book;

  static String _sheet(XSheet s, {bool drawing = false}) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">',
    );
    final hasHeader =
        s.rows.isNotEmpty &&
        s.rows.first.isNotEmpty &&
        s.rows.first.every((c) => c == null || c.bold);
    if (hasHeader && s.freezeHeader) {
      // Keep the header row visible while scrolling.
      b.write(
        '<sheetViews><sheetView workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>',
      );
    }
    b.write('<sheetFormatPr defaultRowHeight="15"/>');
    if (s.colWidths.isNotEmpty) {
      b.write('<cols>');
      final keys = s.colWidths.keys.toList()..sort();
      for (final c in keys) {
        final w = s.colWidths[c]!.clamp(1, 255);
        b.write(
          '<col min="${c + 1}" max="${c + 1}" width="${w.toStringAsFixed(1)}" customWidth="1"/>',
        );
      }
      b.write('</cols>');
    }
    b.write('<sheetData>');
    for (var r = 0; r < s.rows.length; r++) {
      final row = s.rows[r];
      if (row.every((c) => c == null) && !s.rowHeights.containsKey(r)) continue;
      final ht = s.rowHeights[r];
      b.write(
        ht == null
            ? '<row r="${r + 1}">'
            : '<row r="${r + 1}" ht="${ht.toStringAsFixed(1)}" customHeight="1">',
      );
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        if (cell == null) continue;
        final ref = '${columnLetters(c)}${r + 1}';
        final style =
            cell.fmt != null && _book != null
                ? _book!.index(cell.fmt!)
                : cell.bold
                ? (cell.money ? _sBoldMoney : _sBold)
                : (cell.money ? _sMoney : 0);
        final sAttr = style == 0 ? '' : ' s="$style"';
        if (cell.formula != null) {
          final v = cell.number == null ? '' : '<v>${_num(cell.number!)}</v>';
          b.write('<c r="$ref"$sAttr><f>${esc(cell.formula!)}</f>$v</c>');
        } else if (cell.number != null) {
          b.write('<c r="$ref"$sAttr><v>${_num(cell.number!)}</v></c>');
        } else {
          final t = cell.text ?? '';
          if (t.isEmpty) continue;
          b.write(
            '<c r="$ref"$sAttr t="inlineStr"><is><t xml:space="preserve">${esc(t)}</t></is></c>',
          );
        }
      }
      b.write('</row>');
    }
    b.write('</sheetData>');
    if (s.merges.isNotEmpty) {
      b.write('<mergeCells count="${s.merges.length}">');
      for (final m in s.merges) {
        b.write(
          '<mergeCell ref="${columnLetters(m.firstCol)}${m.firstRow + 1}:'
          '${columnLetters(m.lastCol)}${m.lastRow + 1}"/>',
        );
      }
      b.write('</mergeCells>');
    }
    b.write(
      '<pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" header="0.3" footer="0.3"/>',
    );
    if (drawing) b.write('<drawing r:id="rIdDr1"/>');
    b.write('</worksheet>');
    return b.toString();
  }

  static String _contentTypes(int n, [int drawings = 0]) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '${drawings > 0 ? '<Default Extension="png" ContentType="image/png"/><Default Extension="jpeg" ContentType="image/jpeg"/>' : ''}'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
      '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>',
    );
    for (var i = 1; i <= n; i++) {
      b.write(
        '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
      );
    }
    for (var i = 1; i <= drawings; i++) {
      b.write(
        '<Override PartName="/xl/drawings/drawing$i.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>',
      );
    }
    b.write('</Types>');
    return b.toString();
  }

  static const _rootRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
      '</Relationships>';

  static const _app =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">'
      '<Application>DocuAI</Application></Properties>';

  static String _core() {
    final now = DateTime.now().toUtc().toIso8601String().split('.').first;
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
        '<dc:creator>DocuAI</dc:creator>'
        '<dcterms:created xsi:type="dcterms:W3CDTF">${now}Z</dcterms:created>'
        '<dcterms:modified xsi:type="dcterms:W3CDTF">${now}Z</dcterms:modified>'
        '</cp:coreProperties>';
  }

  static String _workbook(List<String> names) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<bookViews><workbookView/></bookViews><sheets>',
    );
    for (var i = 0; i < names.length; i++) {
      b.write(
        '<sheet name="${esc(names[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>',
      );
    }
    // Recalculate formulas when the file is opened.
    b.write('</sheets><calcPr calcId="191029" fullCalcOnLoad="1"/></workbook>');
    return b.toString();
  }

  static String _workbookRels(int n) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">',
    );
    for (var i = 1; i <= n; i++) {
      b.write(
        '<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$i.xml"/>',
      );
    }
    b.write(
      '<Relationship Id="rId${n + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
    );
    b.write('</Relationships>');
    return b.toString();
  }

  static const _styles =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.00"/></numFmts>'
      '<fonts count="2">'
      '<font><sz val="11"/><name val="Calibri"/><family val="2"/></font>'
      '<font><b/><sz val="11"/><name val="Calibri"/><family val="2"/></font>'
      '</fonts>'
      '<fills count="2"><fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill></fills>'
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="4">'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
      '<xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyNumberFormat="1"/>'
      '</cellXfs>'
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
      '</styleSheet>';
}

/// Cell formats for [XlsxWriter]: the four built-in styles first, then one
/// per distinct [XFmt].
class _StyleBook {
  final _keys = <String, int>{};
  final _fmts = <XFmt>[];
  bool get isEmpty => _fmts.isEmpty;

  int index(XFmt f) => _keys.putIfAbsent(f.key, () {
    _fmts.add(f);
    return 3 + _fmts.length;
  });

  static String _hex(int c) =>
      'FF${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  String xml() {
    final numFmts = <String, int>{'#,##0.00': 164};
    final fonts = <String>[
      '<font><sz val="11"/><name val="Calibri"/><family val="2"/></font>',
      '<font><b/><sz val="11"/><name val="Calibri"/><family val="2"/></font>',
    ];
    final fontIdx = <String, int>{};
    final fills = <String>[
      '<fill><patternFill patternType="none"/></fill>',
      '<fill><patternFill patternType="gray125"/></fill>',
    ];
    final fillIdx = <int, int>{};
    final borders = <String>[
      '<border><left/><right/><top/><bottom/><diagonal/></border>',
    ];
    final xfs = <String>[
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>',
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>',
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>',
      '<xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyNumberFormat="1"/>',
    ];
    for (final f in _fmts) {
      final font =
          '<font>${f.bold ? '<b/>' : ''}${f.italic ? '<i/>' : ''}${f.strike ? '<strike/>' : ''}'
          '${f.underline ? '<u/>' : ''}<sz val="${(f.size ?? 11).toStringAsFixed(1)}"/>'
          '${f.color != null ? '<color rgb="${_hex(f.color!)}"/>' : ''}'
          '<name val="${XlsxWriter.esc(f.font ?? 'Calibri')}"/></font>';
      final fi = fontIdx.putIfAbsent(font, () {
        fonts.add(font);
        return fonts.length - 1;
      });
      var fill = 0;
      if (f.fill != null) {
        fill = fillIdx.putIfAbsent(f.fill!, () {
          fills.add(
            '<fill><patternFill patternType="solid"><fgColor rgb="${_hex(f.fill!)}"/><bgColor indexed="64"/></patternFill></fill>',
          );
          return fills.length - 1;
        });
      }
      var border = 0;
      if (f.border) {
        if (borders.length == 1) {
          borders.add(
            '<border><left style="thin"><color auto="1"/></left><right style="thin"><color auto="1"/></right>'
            '<top style="thin"><color auto="1"/></top><bottom style="thin"><color auto="1"/></bottom><diagonal/></border>',
          );
        }
        border = 1;
      }
      var nf = 0;
      if (f.numFmt != null) {
        nf = switch (f.numFmt) {
          '0' => 1,
          '0.00' => 2,
          '#,##0' => 3,
          '#,##0.00' => 4,
          '0%' => 9,
          '0.00%' => 10,
          _ => numFmts.putIfAbsent(f.numFmt!, () => 164 + numFmts.length),
        };
      }
      final align =
          f.align != null || f.wrap
              ? '<alignment${f.align != null ? ' horizontal="${f.align}"' : ''}${f.wrap ? ' wrapText="1"' : ''} vertical="top"/>'
              : '';
      xfs.add(
        '<xf numFmtId="$nf" fontId="$fi" fillId="$fill" borderId="$border" xfId="0"'
        ' applyFont="1"${fill > 0 ? ' applyFill="1"' : ''}${border > 0 ? ' applyBorder="1"' : ''}'
        '${nf > 0 ? ' applyNumberFormat="1"' : ''}${align.isEmpty ? '/>' : ' applyAlignment="1">$align</xf>'}',
      );
    }
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
    );
    b.write('<numFmts count="${numFmts.length}">');
    numFmts.forEach(
      (code, id) => b.write(
        '<numFmt numFmtId="$id" formatCode="${XlsxWriter.esc(code)}"/>',
      ),
    );
    b.write('</numFmts><fonts count="${fonts.length}">${fonts.join()}</fonts>');
    b.write('<fills count="${fills.length}">${fills.join()}</fills>');
    b.write('<borders count="${borders.length}">${borders.join()}</borders>');
    b.write(
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>',
    );
    b.write('<cellXfs count="${xfs.length}">${xfs.join()}</cellXfs>');
    b.write(
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>',
    );
    return b.toString();
  }
}
