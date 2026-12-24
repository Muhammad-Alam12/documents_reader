import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import 'cfb.dart';
import 'format_sniffer.dart';
import 'office_zip.dart';
import 'sheet_model.dart';

/// Reads spreadsheets into [Workbook]s for the grid viewer. Pure Dart; call
/// it inside `Isolate.run`.
class SpreadsheetReader {
  SpreadsheetReader._();

  /// Reads by content first, so a file whose extension lies still opens:
  /// an .xlsx saved as ".xls", an old binary workbook named ".xlsx", an
  /// Excel "web page" or bank statement saved as ".xls" (HTML), an Excel
  /// 2003 XML file, or a tab-separated export named ".xls".
  static Workbook read(List<int> bytes, String ext) {
    final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    ext = ext.toLowerCase();
    if (!const {'xlsx', 'xlsm', 'xls', 'csv', 'tsv'}.contains(ext)) {
      throw FormatException('.$ext is not a spreadsheet the grid can show');
    }
    if (b.isEmpty) throw const FormatException('This file is empty');
    if (FormatSniffer.isZip(b)) return readXlsx(b);
    if (FormatSniffer.isCfb(b)) return readXls(b);
    final head =
        latin1
            .decode(
              b.length > 4096 ? b.sublist(0, 4096) : b,
              allowInvalid: true,
            )
            .trimLeft()
            .toLowerCase();
    if (head.contains('urn:schemas-microsoft-com:office:spreadsheet') &&
        head.startsWith('<?xml')) {
      return readXml2003(b);
    }
    if (head.startsWith('<') && head.contains('<table') ||
        head.startsWith('<!doctype html') ||
        head.startsWith('<html')) {
      return readHtml(b);
    }
    return readCsv(b);
  }

  // ----------------------------------------------------- HTML tables
  /// Excel "web page" files and the HTML tables many banks and portals
  /// export with an .xls name. Each <table> becomes a sheet; colspan and
  /// rowspan become merged cells; <th> and <b> cells are bold.
  static Workbook readHtml(List<int> bytes) {
    final doc = html.parse(utf8.decode(bytes, allowMalformed: true));
    final sheets = <SheetData>[];
    final tables = doc.querySelectorAll('table');
    for (var ti = 0; ti < tables.length; ti++) {
      final table = tables[ti];
      // Nested tables are read as their own sheets, not twice.
      if (ti > 0 &&
          table.parent?.localName != 'body' &&
          tables.take(ti).any((o) => _contains(o, table))) {
        continue;
      }
      final cells = <int, String>{};
      final bold = <int>{};
      final merges = <SheetMerge>[];
      final taken = <int>{};
      var r = 0;
      for (final tr in table.querySelectorAll('tr')) {
        if (!identical(_ownerTable(tr), table)) continue;
        var c = 0;
        for (final td in tr.children) {
          if (td.localName != 'td' && td.localName != 'th') continue;
          while (taken.contains(SheetData.key(r, c))) {
            c++;
          }
          final cs = (int.tryParse(td.attributes['colspan'] ?? '') ?? 1).clamp(
            1,
            200,
          );
          final rs = (int.tryParse(td.attributes['rowspan'] ?? '') ?? 1).clamp(
            1,
            2000,
          );
          final text = td.text.replaceAll(RegExp(r'\s+'), ' ').trim();
          final k = SheetData.key(r, c);
          if (text.isNotEmpty) cells[k] = text;
          if (td.localName == 'th' || td.querySelector('b, strong') != null) {
            bold.add(k);
          }
          if (cs > 1 || rs > 1) {
            merges.add(SheetMerge(r, c, r + rs - 1, c + cs - 1));
            for (var dr = 0; dr < rs; dr++) {
              for (var dc = 0; dc < cs; dc++) {
                taken.add(SheetData.key(r + dr, c + dc));
              }
            }
          }
          c += cs;
        }
        r++;
        if (r >= SheetData.maxRows) break;
      }
      if (cells.isEmpty) continue;
      sheets.add(
        SheetData.build(
          name: tables.length == 1 ? 'Sheet1' : 'Table ${sheets.length + 1}',
          cells: cells,
          merges: merges,
          bold: bold,
        ),
      );
    }
    if (sheets.isEmpty) {
      throw const FormatException('No table found in this file');
    }
    return Workbook(sheets);
  }

  static dom.Element? _ownerTable(dom.Element e) {
    var p = e.parent;
    while (p != null && p.localName != 'table') {
      p = p.parent;
    }
    return p;
  }

  static bool _contains(dom.Element outer, dom.Element inner) {
    var p = inner.parent;
    while (p != null) {
      if (identical(p, outer)) return true;
      p = p.parent;
    }
    return false;
  }

  // ------------------------------------------- Excel 2003 XML (SpreadsheetML)
  static Workbook readXml2003(List<int> bytes) {
    final doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
    String? attr(XmlElement e, String local) =>
        e.attributes
            .where((a) => a.localName == local)
            .map((a) => a.value)
            .firstOrNull;
    final sheets = <SheetData>[];
    for (final ws in doc.findAllElements('Worksheet', namespaceUri: '*')) {
      final cells = <int, String>{};
      final merges = <SheetMerge>[];
      final table = ws.findElements('Table', namespaceUri: '*').firstOrNull;
      if (table == null) continue;
      var r = -1;
      for (final row in table.childElements.where(
        (e) => e.localName == 'Row',
      )) {
        r = (int.tryParse(attr(row, 'Index') ?? '') ?? r + 2) - 1;
        if (r >= SheetData.maxRows) break;
        var c = -1;
        for (final cell in row.childElements.where(
          (e) => e.localName == 'Cell',
        )) {
          c = (int.tryParse(attr(cell, 'Index') ?? '') ?? c + 2) - 1;
          final data =
              cell.childElements
                  .where((e) => e.localName == 'Data')
                  .firstOrNull;
          var text = data?.innerText.trim() ?? '';
          if (attr(data ?? cell, 'Type') == 'Number') {
            final n = double.tryParse(text);
            if (n != null) text = formatNumber(n);
          }
          if (text.isNotEmpty) cells[SheetData.key(r, c)] = text;
          final across = int.tryParse(attr(cell, 'MergeAcross') ?? '') ?? 0;
          final down = int.tryParse(attr(cell, 'MergeDown') ?? '') ?? 0;
          if (across > 0 || down > 0) {
            merges.add(SheetMerge(r, c, r + down, c + across));
          }
          c += across;
        }
      }
      sheets.add(
        SheetData.build(
          name: attr(ws, 'Name') ?? 'Sheet${sheets.length + 1}',
          cells: cells,
          merges: merges,
        ),
      );
    }
    if (sheets.isEmpty) {
      throw const FormatException('This workbook has no worksheets');
    }
    return Workbook(sheets);
  }

  // --------------------------------------------------------------- CSV
  static Workbook readCsv(List<int> bytes) {
    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    text = text.replaceAll('\r\n', '\n');
    // Semicolon CSVs (European Excel) when the first line has no commas.
    final first = text.split('\n').first;
    final delim =
        !first.contains(',') && first.contains(';')
            ? ';'
            : (!first.contains(',') && first.contains('\t') ? '\t' : ',');
    final rows = Csv(
      fieldDelimiter: delim,
      autoDetect: false,
      skipEmptyLines: false,
    ).decode(text);
    final cells = <int, String>{};
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        final v = '${row[c] ?? ''}';
        if (v.isNotEmpty) cells[SheetData.key(r, c)] = v;
      }
    }
    return Workbook([
      SheetData.build(
        name: 'Sheet1',
        cells: cells,
        bold: {for (var c = 0; c < (rows.firstOrNull?.length ?? 0); c++) c},
      ),
    ]);
  }

  // -------------------------------------------------------------- XLSX
  static Workbook readXlsx(List<int> bytes) {
    final arc = OfficeArchive.decode(bytes);
    String? read(String n) {
      final f = arc.findFile(n);
      return f == null
          ? null
          : utf8.decode(f.content as List<int>, allowMalformed: true);
    }

    XmlDocument? xml(String n) {
      final s = read(n);
      return s == null ? null : XmlDocument.parse(s);
    }

    // Shared strings (rich text runs joined, phonetic hints skipped).
    final shared = <String>[];
    final sst = xml('xl/sharedStrings.xml');
    if (sst != null) {
      for (final si in sst.rootElement.childElements) {
        if (si.localName != 'si') continue;
        shared.add(_siText(si));
      }
    }

    // Styles: which cell style shows a date, and which is bold.
    final dateStyles = <int>{};
    final boldStyles = <int>{};
    var date1904 = false;
    final styles = xml('xl/styles.xml');
    if (styles != null) {
      final customFmt = <int, String>{
        for (final f in styles.findAllElements('numFmt', namespaceUri: '*'))
          int.tryParse(f.getAttribute('numFmtId') ?? '') ?? -1:
              f.getAttribute('formatCode') ?? '',
      };
      final boldFonts = <int>{};
      final fonts =
          styles.findAllElements('fonts', namespaceUri: '*').firstOrNull;
      if (fonts != null) {
        var i = 0;
        for (final f in fonts.childElements) {
          if (f.localName != 'font') continue;
          if (f.childElements.any(
            (e) =>
                e.localName == 'b' &&
                e.getAttribute('val') != '0' &&
                e.getAttribute('val') != 'false',
          )) {
            boldFonts.add(i);
          }
          i++;
        }
      }
      final xfs =
          styles.findAllElements('cellXfs', namespaceUri: '*').firstOrNull;
      if (xfs != null) {
        var i = 0;
        for (final xf in xfs.childElements) {
          if (xf.localName != 'xf') continue;
          final id = int.tryParse(xf.getAttribute('numFmtId') ?? '') ?? 0;
          if (isDateFormat(id, customFmt[id])) dateStyles.add(i);
          final font = int.tryParse(xf.getAttribute('fontId') ?? '') ?? 0;
          if (boldFonts.contains(font)) boldStyles.add(i);
          i++;
        }
      }
    }

    // Sheet names and files in workbook order, via the relationships.
    final wb = xml('xl/workbook.xml');
    if (wb != null) {
      final pr =
          wb.findAllElements('workbookPr', namespaceUri: '*').firstOrNull;
      final d = pr?.getAttribute('date1904');
      date1904 = d == '1' || d == 'true';
    }
    final rels = <String, String>{};
    final relDoc = xml('xl/_rels/workbook.xml.rels');
    if (relDoc != null) {
      for (final r in relDoc.findAllElements(
        'Relationship',
        namespaceUri: '*',
      )) {
        var target = r.getAttribute('Target') ?? '';
        if (target.startsWith('/')) {
          target = target.substring(1);
        } else {
          target = 'xl/$target';
        }
        rels[r.getAttribute('Id') ?? ''] = _normalize(target);
      }
    }
    final order = <(String, String)>[];
    if (wb != null) {
      for (final s in wb.findAllElements('sheet', namespaceUri: '*')) {
        final id =
            s.getAttribute('r:id') ??
            s.attributes
                .where((a) => a.localName == 'id')
                .map((a) => a.value)
                .firstOrNull;
        final path = rels[id];
        if (path != null && arc.findFile(path) != null) {
          order.add((s.getAttribute('name') ?? 'Sheet', path));
        }
      }
    }
    if (order.isEmpty) {
      final files =
          arc.files
              .where(
                (f) =>
                    RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(f.name),
              )
              .map((f) => f.name)
              .toList()
            ..sort((a, b) => _num(a).compareTo(_num(b)));
      for (var i = 0; i < files.length; i++) {
        order.add(('Sheet${i + 1}', files[i]));
      }
    }

    final sheets = <SheetData>[];
    for (final (name, path) in order) {
      final doc = xml(path);
      if (doc == null) continue;
      sheets.add(
        _xlsxSheet(name, doc, shared, dateStyles, boldStyles, date1904),
      );
    }
    if (sheets.isEmpty) {
      throw const FormatException('This workbook has no worksheets');
    }
    return Workbook(sheets);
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

  static SheetData _xlsxSheet(
    String name,
    XmlDocument doc,
    List<String> shared,
    Set<int> dateStyles,
    Set<int> boldStyles,
    bool date1904,
  ) {
    final cells = <int, String>{};
    final bold = <int>{};
    final colWidths = <int, double>{};
    final rowHeights = <int, double>{};
    final merges = <SheetMerge>[];
    final root = doc.rootElement;

    for (final col in root.findAllElements('col', namespaceUri: '*')) {
      final min = int.tryParse(col.getAttribute('min') ?? '') ?? 0;
      final max = int.tryParse(col.getAttribute('max') ?? '') ?? 0;
      final w = double.tryParse(col.getAttribute('width') ?? '');
      final hidden = col.getAttribute('hidden') == '1';
      if (min < 1 || w == null) continue;
      for (var c = min; c <= max && c <= SheetData.maxCols; c++) {
        // Excel width is in characters of the default font (~7px + padding).
        colWidths[c - 1] = hidden ? 0 : (w * 7 + 5).clamp(24, 600).toDouble();
      }
    }

    var rowIndex = -1;
    for (final row in root.findAllElements('row', namespaceUri: '*')) {
      rowIndex =
          (int.tryParse(row.getAttribute('r') ?? '') ?? rowIndex + 2) - 1;
      if (rowIndex >= SheetData.maxRows) break;
      final ht = double.tryParse(row.getAttribute('ht') ?? '');
      if (ht != null && row.getAttribute('customHeight') == '1') {
        // Points to logical pixels.
        rowHeights[rowIndex] = (ht * 4 / 3).clamp(18, 300).toDouble();
      }
      var colIndex = -1;
      for (final c in row.childElements) {
        if (c.localName != 'c') continue;
        final ref = c.getAttribute('r');
        final pos = ref == null ? null : parseCellRef(ref);
        final r = pos?.$1 ?? rowIndex;
        colIndex = pos?.$2 ?? colIndex + 1;
        final t = c.getAttribute('t');
        final s = int.tryParse(c.getAttribute('s') ?? '') ?? 0;
        String? v;
        String? inline;
        for (final e in c.childElements) {
          if (e.localName == 'v') v = e.innerText;
          if (e.localName == 'is') inline = _siText(e);
        }
        final String text;
        switch (t) {
          case 's':
            text = shared.elementAtOrNull(int.tryParse(v ?? '') ?? -1) ?? '';
          case 'inlineStr':
            text = inline ?? '';
          case 'b':
            text = v == '1' ? 'TRUE' : (v == null ? '' : 'FALSE');
          case 'str':
          case 'e':
            text = v ?? '';
          default:
            final n = double.tryParse(v ?? '');
            if (n == null) {
              text = v ?? '';
            } else if (dateStyles.contains(s)) {
              text = excelDate(
                n,
                withTime: n != n.truncateToDouble(),
                date1904: date1904,
              );
            } else {
              text = formatNumber(n);
            }
        }
        if (text.isEmpty) continue;
        final k = SheetData.key(r, colIndex);
        cells[k] = text;
        if (boldStyles.contains(s)) bold.add(k);
      }
    }

    for (final m in root.findAllElements('mergeCell', namespaceUri: '*')) {
      final ref = (m.getAttribute('ref') ?? '').split(':');
      if (ref.length != 2) continue;
      final a = parseCellRef(ref[0]), b = parseCellRef(ref[1]);
      if (a == null || b == null) continue;
      merges.add(SheetMerge(a.$1, a.$2, b.$1, b.$2));
    }

    return SheetData.build(
      name: name,
      cells: cells,
      colWidths: colWidths,
      rowHeights: rowHeights,
      merges: merges,
      bold: bold,
    );
  }

  static String _normalize(String path) {
    final out = <String>[];
    for (final part in path.split('/')) {
      if (part == '..') {
        if (out.isNotEmpty) out.removeLast();
      } else if (part.isNotEmpty && part != '.') {
        out.add(part);
      }
    }
    return out.join('/');
  }

  static int _num(String s) =>
      int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(s)?.group(1) ?? '') ?? 0;

  // --------------------------------------------------------- XLS (BIFF8)
  /// Legacy Excel 97-2003 workbooks. Values, shared strings, numbers,
  /// booleans, cached formula results, dates, merged cells and column
  /// widths. Encrypted files and BIFF5 (Excel 95) are refused.
  static Workbook readXls(List<int> bytes) {
    final cfb = CfbFile.parse(bytes);
    final wb = cfb.stream('Workbook') ?? cfb.stream('Book');
    if (wb == null &&
        cfb.streamNames.any((n) => n.toLowerCase() == 'encryptedpackage')) {
      throw const FormatException('This workbook is password protected');
    }
    if (wb == null) {
      throw const FormatException('No workbook stream in this .xls file');
    }
    final recs = _biffRecords(wb);

    final sst = <String>[];
    final sheetsMeta = <(String, int)>[]; // name, BOF offset
    final formats = <int, String>{};
    final xfFormat = <int>[];
    final xfFont = <int>[];
    final boldFonts = <int>{};
    var fontIndex = 0;
    var date1904 = false;

    // Globals substream (until the first EOF).
    var i = 0;
    for (; i < recs.length; i++) {
      final r = recs[i];
      switch (r.type) {
        case 0x002F: // FILEPASS
          throw const FormatException('This .xls file is password protected');
        case 0x0022: // DATEMODE
          date1904 = r.data.length >= 2 && r.data[0] == 1;
        case 0x0031: // FONT
          if (fontIndex == 4) fontIndex++; // index 4 is never stored
          if (r.data.length >= 8) {
            final weight = r.data[6] | (r.data[7] << 8);
            if (weight >= 700) boldFonts.add(fontIndex);
          }
          fontIndex++;
        case 0x041E: // FORMAT
          if (r.data.length >= 5) {
            final id = r.data[0] | (r.data[1] << 8);
            formats[id] = _biffString(r.data, 2, lenBytes: 2).$1;
          }
        case 0x00E0: // XF
          if (r.data.length >= 4) {
            xfFont.add(r.data[0] | (r.data[1] << 8));
            xfFormat.add(r.data[2] | (r.data[3] << 8));
          }
        case 0x0085: // BOUNDSHEET
          if (r.data.length >= 8) {
            final pos = ByteData.sublistView(
              r.data,
            ).getUint32(0, Endian.little);
            final visibleType = r.data[5]; // 0 worksheet
            final name = _biffString(r.data, 6, lenBytes: 1).$1;
            if (visibleType == 0) sheetsMeta.add((name, pos));
          }
        case 0x00FC: // SST (+ CONTINUE records)
          final parts = <Uint8List>[r.data];
          var j = i + 1;
          while (j < recs.length && recs[j].type == 0x003C) {
            parts.add(recs[j].data);
            j++;
          }
          sst.addAll(_readSst(parts));
      }
      if (r.type == 0x000A) break; // EOF of globals
    }

    bool isDate(int xf) {
      if (xf < 0 || xf >= xfFormat.length) return false;
      final f = xfFormat[xf];
      return isDateFormat(f, formats[f]);
    }

    bool isBold(int xf) =>
        xf >= 0 && xf < xfFont.length && boldFonts.contains(xfFont[xf]);

    // Index records by stream offset so each sheet starts at its BOF.
    final byOffset = <int, int>{};
    for (var k = 0; k < recs.length; k++) {
      byOffset[recs[k].offset] = k;
    }

    final sheets = <SheetData>[];
    for (final (name, pos) in sheetsMeta) {
      final start = byOffset[pos];
      if (start == null) continue;
      final cells = <int, String>{};
      final bold = <int>{};
      final merges = <SheetMerge>[];
      final colWidths = <int, double>{};
      int? pendingFormula;
      void put(int r, int c, String v, int xf) {
        if (v.isEmpty) return;
        final k = SheetData.key(r, c);
        cells[k] = v;
        if (isBold(xf)) bold.add(k);
      }

      String num(double v, int xf) =>
          isDate(xf)
              ? excelDate(
                v,
                withTime: v != v.truncateToDouble(),
                date1904: date1904,
              )
              : formatNumber(v);

      for (var k = start + 1; k < recs.length; k++) {
        final r = recs[k];
        final d = r.data;
        final bd = ByteData.sublistView(d);
        if (r.type == 0x000A) break; // EOF
        if (d.length < 6 &&
            r.type != 0x0207 &&
            r.type != 0x00E5 &&
            r.type != 0x007D) {
          continue;
        }
        int row() => bd.getUint16(0, Endian.little);
        int col() => bd.getUint16(2, Endian.little);
        int xf() => bd.getUint16(4, Endian.little);
        switch (r.type) {
          case 0x00FD: // LABELSST
            if (d.length >= 10) {
              final idx = bd.getUint32(6, Endian.little);
              put(row(), col(), sst.elementAtOrNull(idx) ?? '', xf());
            }
          case 0x0204: // LABEL
            if (d.length >= 9) {
              put(row(), col(), _biffString(d, 6, lenBytes: 2).$1, xf());
            }
          case 0x0203: // NUMBER
            if (d.length >= 14) {
              put(
                row(),
                col(),
                num(bd.getFloat64(6, Endian.little), xf()),
                xf(),
              );
            }
          case 0x027E: // RK
            if (d.length >= 10) {
              put(
                row(),
                col(),
                num(_rk(bd.getUint32(6, Endian.little)), xf()),
                xf(),
              );
            }
          case 0x00BD: // MULRK
            final rw = row();
            final first = col();
            final n = (d.length - 6) ~/ 6;
            for (var q = 0; q < n; q++) {
              final off = 4 + q * 6;
              final x = bd.getUint16(off, Endian.little);
              final v = _rk(bd.getUint32(off + 2, Endian.little));
              put(rw, first + q, num(v, x), x);
            }
          case 0x0205: // BOOLERR
            if (d.length >= 8) {
              final v = d[6];
              final isErr = d[7] == 1;
              put(
                row(),
                col(),
                isErr ? _biffError(v) : (v == 1 ? 'TRUE' : 'FALSE'),
                xf(),
              );
            }
          case 0x0006: // FORMULA: cached result
            if (d.length >= 14) {
              final rw = row(), cl = col(), x = xf();
              if (d[12] == 0xFF && d[13] == 0xFF) {
                switch (d[6]) {
                  case 0: // string result follows in a STRING record
                    pendingFormula = SheetData.key(rw, cl);
                  case 1:
                    put(rw, cl, d[8] == 1 ? 'TRUE' : 'FALSE', x);
                  case 2:
                    put(rw, cl, _biffError(d[8]), x);
                }
              } else {
                put(rw, cl, num(bd.getFloat64(6, Endian.little), x), x);
              }
            }
          case 0x0207: // STRING (result of the previous formula)
            if (pendingFormula != null && d.length >= 3) {
              final v = _biffString(d, 0, lenBytes: 2).$1;
              if (v.isNotEmpty) cells[pendingFormula] = v;
            }
            pendingFormula = null;
          case 0x00E5: // MERGEDCELLS
            if (d.length >= 2) {
              final n = bd.getUint16(0, Endian.little);
              for (var q = 0; q < n && 2 + q * 8 + 8 <= d.length; q++) {
                final o = 2 + q * 8;
                merges.add(
                  SheetMerge(
                    bd.getUint16(o, Endian.little),
                    bd.getUint16(o + 4, Endian.little),
                    bd.getUint16(o + 2, Endian.little),
                    bd.getUint16(o + 6, Endian.little),
                  ),
                );
              }
            }
          case 0x007D: // COLINFO
            if (d.length >= 10) {
              final first = bd.getUint16(0, Endian.little);
              final last = bd.getUint16(2, Endian.little);
              final w = bd.getUint16(4, Endian.little) / 256.0; // chars
              final hidden = (bd.getUint16(8, Endian.little) & 1) == 1;
              for (var c = first; c <= last && c < SheetData.maxCols; c++) {
                colWidths[c] =
                    hidden ? 0 : (w * 7 + 5).clamp(24, 600).toDouble();
              }
            }
        }
      }
      sheets.add(
        SheetData.build(
          name: name,
          cells: cells,
          colWidths: colWidths,
          merges: merges,
          bold: bold,
        ),
      );
    }
    if (sheets.isEmpty) {
      throw const FormatException('No worksheets found in this .xls file');
    }
    return Workbook(sheets);
  }

  static List<_BiffRec> _biffRecords(Uint8List b) {
    final out = <_BiffRec>[];
    final bd = ByteData.sublistView(b);
    var off = 0;
    while (off + 4 <= b.length) {
      final type = bd.getUint16(off, Endian.little);
      final len = bd.getUint16(off + 2, Endian.little);
      final end = off + 4 + len;
      if (end > b.length) break;
      if (type == 0 && len == 0) break; // padding at the end of the stream
      out.add(_BiffRec(off, type, Uint8List.sublistView(b, off + 4, end)));
      off = end;
    }
    if (out.isEmpty || out.first.type != 0x0809) {
      throw const FormatException(
        'This .xls file uses an old Excel format (before Excel 97)',
      );
    }
    return out;
  }

  /// RK number: 30-bit int or the top 30 bits of a double, optionally / 100.
  static double _rk(int rk) {
    final div100 = (rk & 1) == 1;
    double v;
    if ((rk & 2) == 2) {
      v = (rk >> 2).toSigned(30).toDouble();
    } else {
      final bd = ByteData(8)..setUint32(4, rk & 0xFFFFFFFC, Endian.little);
      v = bd.getFloat64(0, Endian.little);
    }
    return div100 ? v / 100 : v;
  }

  static String _biffError(int code) => switch (code) {
    0x00 => '#NULL!',
    0x07 => '#DIV/0!',
    0x0F => '#VALUE!',
    0x17 => '#REF!',
    0x1D => '#NAME?',
    0x24 => '#NUM!',
    0x2A => '#N/A',
    _ => '#ERR',
  };

  /// XLUnicodeString at [off]: length (1 or 2 bytes), flags, chars.
  /// Returns the text and the offset after it.
  static (String, int) _biffString(
    Uint8List d,
    int off, {
    required int lenBytes,
  }) {
    if (off + lenBytes + 1 > d.length) return ('', d.length);
    final len = lenBytes == 1 ? d[off] : d[off] | (d[off + 1] << 8);
    var p = off + lenBytes;
    final flags = d[p++];
    final wide = (flags & 1) == 1;
    var runs = 0, ext = 0;
    if ((flags & 8) == 8 && p + 2 <= d.length) {
      runs = d[p] | (d[p + 1] << 8);
      p += 2;
    }
    if ((flags & 4) == 4 && p + 4 <= d.length) {
      ext = ByteData.sublistView(d).getUint32(p, Endian.little);
      p += 4;
    }
    final codes = <int>[];
    for (var i = 0; i < len; i++) {
      if (wide) {
        if (p + 2 > d.length) break;
        codes.add(d[p] | (d[p + 1] << 8));
        p += 2;
      } else {
        if (p >= d.length) break;
        codes.add(d[p++]);
      }
    }
    p += runs * 4 + ext;
    return (String.fromCharCodes(codes), p);
  }

  /// Shared string table spread over SST + CONTINUE records. A string can
  /// break across records; the continuation starts with a fresh flags byte.
  static List<String> _readSst(List<Uint8List> parts) {
    final out = <String>[];
    if (parts.isEmpty || parts.first.length < 8) return out;
    final total = ByteData.sublistView(parts.first).getUint32(4, Endian.little);
    var part = 0;
    var p = 8;
    Uint8List cur = parts[0];

    bool ensure(int n) {
      while (p + n > cur.length) {
        if (p < cur.length) return true; // partial read handled by caller
        part++;
        if (part >= parts.length) return false;
        cur = parts[part];
        p = 0;
      }
      return true;
    }

    int u8() {
      if (!ensure(1)) throw const FormatException('SST');
      return cur[p++];
    }

    int u16() => u8() | (u8() << 8);
    int u32() => u16() | (u16() << 16);

    try {
      while (out.length < total) {
        final len = u16();
        var flags = u8();
        var wide = (flags & 1) == 1;
        final runs = (flags & 8) == 8 ? u16() : 0;
        final ext = (flags & 4) == 4 ? u32() : 0;
        final codes = <int>[];
        while (codes.length < len) {
          if (p >= cur.length) {
            // String continues in the next CONTINUE record with new flags.
            part++;
            if (part >= parts.length) break;
            cur = parts[part];
            p = 0;
            flags = cur[p++];
            wide = (flags & 1) == 1;
            continue;
          }
          if (wide) {
            if (p + 1 >= cur.length) {
              codes.add(u16());
            } else {
              codes.add(cur[p] | (cur[p + 1] << 8));
              p += 2;
            }
          } else {
            codes.add(cur[p++]);
          }
        }
        out.add(String.fromCharCodes(codes));
        // Skip formatting runs and extended data (may cross records).
        var skip = runs * 4 + ext;
        while (skip > 0) {
          if (p >= cur.length) {
            part++;
            if (part >= parts.length) break;
            cur = parts[part];
            p = 0;
          }
          final step = (cur.length - p).clamp(0, skip);
          p += step;
          skip -= step;
        }
      }
    } on FormatException {
      // Truncated table: keep what was read.
    }
    return out;
  }
}

class _BiffRec {
  final int offset;
  final int type;
  final Uint8List data;
  const _BiffRec(this.offset, this.type, this.data);
}
