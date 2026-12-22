/// A spreadsheet as the grid viewer needs it: per sheet, the cell texts,
/// column widths, row heights and merged ranges. Pure Dart (runs in an
/// isolate), no Flutter imports.
class SheetMerge {
  /// 0-based, inclusive.
  final int firstRow, firstCol, lastRow, lastCol;
  const SheetMerge(this.firstRow, this.firstCol, this.lastRow, this.lastCol);

  int get rowSpan => lastRow - firstRow + 1;
  int get colSpan => lastCol - firstCol + 1;
  bool contains(int r, int c) =>
      r >= firstRow && r <= lastRow && c >= firstCol && c <= lastCol;
}

class SheetData {
  final String name;

  /// Sparse cells keyed by [key]. Empty cells are absent.
  final Map<int, String> cells;

  /// Number of used rows / columns (max index + 1), already capped.
  final int rowCount, colCount;

  /// Column widths in logical pixels (missing = default).
  final Map<int, double> colWidths;

  /// Row heights in logical pixels (missing = default).
  final Map<int, double> rowHeights;
  final List<SheetMerge> merges;

  /// Cells marked bold in the file (key set), for headers.
  final Set<int> bold;

  /// True when the sheet was larger than the viewer's limits.
  final bool truncated;

  const SheetData({
    required this.name,
    required this.cells,
    required this.rowCount,
    required this.colCount,
    this.colWidths = const {},
    this.rowHeights = const {},
    this.merges = const [],
    this.bold = const {},
    this.truncated = false,
  });

  static const maxRows = 20000;
  static const maxCols = 512;

  static int key(int r, int c) => r * 100000 + c;
  String cell(int r, int c) => cells[key(r, c)] ?? '';

  bool get isEmpty => cells.isEmpty;

  /// Plain text of the sheet (tab separated), for search and AI features.
  String toText() {
    final b = StringBuffer();
    for (var r = 0; r < rowCount; r++) {
      final row = [for (var c = 0; c < colCount; c++) cell(r, c)];
      final line = row.join('\t').trimRight();
      if (line.isNotEmpty) b.writeln(line);
    }
    return b.toString().trimRight();
  }

  /// Builds a sheet from a sparse map, computing the used range and
  /// applying the viewer limits.
  factory SheetData.build({
    required String name,
    required Map<int, String> cells,
    Map<int, double> colWidths = const {},
    Map<int, double> rowHeights = const {},
    List<SheetMerge> merges = const [],
    Set<int> bold = const {},
  }) {
    var rows = 0, cols = 0;
    var truncated = false;
    final kept = <int, String>{};
    cells.forEach((k, v) {
      if (v.isEmpty) return;
      final r = k ~/ 100000, c = k % 100000;
      if (r >= maxRows || c >= maxCols) {
        truncated = true;
        return;
      }
      kept[k] = v;
      if (r + 1 > rows) rows = r + 1;
      if (c + 1 > cols) cols = c + 1;
    });
    for (final m in merges) {
      if (m.lastRow < maxRows && m.lastRow + 1 > rows) rows = m.lastRow + 1;
      if (m.lastCol < maxCols && m.lastCol + 1 > cols) cols = m.lastCol + 1;
    }
    return SheetData(
      name: name,
      cells: kept,
      rowCount: rows,
      colCount: cols,
      colWidths: colWidths,
      rowHeights: rowHeights,
      merges: [
        for (final m in merges)
          if (m.lastRow < maxRows &&
              m.lastCol < maxCols &&
              (m.rowSpan > 1 || m.colSpan > 1))
            m,
      ],
      bold: bold,
      truncated: truncated,
    );
  }
}

class Workbook {
  final List<SheetData> sheets;
  const Workbook(this.sheets);

  /// One text section per sheet (same shape the text extractor returns).
  List<String> toSections() => [
    for (final s in sheets) 'Sheet: ${s.name}\n${s.toText()}',
  ];
}

/// "A", "B", … "Z", "AA", "AB", … for a 0-based column.
String columnLetters(int c) {
  var n = c + 1;
  final out = StringBuffer();
  final chars = <int>[];
  while (n > 0) {
    final m = (n - 1) % 26;
    chars.insert(0, 65 + m);
    n = (n - 1) ~/ 26;
  }
  out.writeCharCode(chars.first);
  for (final ch in chars.skip(1)) {
    out.writeCharCode(ch);
  }
  return out.toString();
}

/// Parses "B12" into (row 11, col 1). Returns null for anything else.
(int, int)? parseCellRef(String ref) {
  final m = RegExp(r'^\$?([A-Za-z]{1,3})\$?(\d+)$').firstMatch(ref.trim());
  if (m == null) return null;
  var col = 0;
  for (final ch in m[1]!.toUpperCase().codeUnits) {
    col = col * 26 + (ch - 64);
  }
  return (int.parse(m[2]!) - 1, col - 1);
}

/// Excel stores dates as days since 1899-12-30 (1900 date system).
String excelDate(
  double serial, {
  bool withTime = false,
  bool date1904 = false,
}) {
  final base = date1904 ? DateTime.utc(1904, 1, 1) : DateTime.utc(1899, 12, 30);
  final ms = (serial * 86400000).round();
  final d = base.add(Duration(milliseconds: ms));
  String two(int v) => v.toString().padLeft(2, '0');
  final date = '${d.year}-${two(d.month)}-${two(d.day)}';
  if (!withTime) return date;
  final time = '${two(d.hour)}:${two(d.minute)}';
  return serial < 1 ? time : '$date $time';
}

/// Number text without float noise ("0.30000000000000004" -> "0.3").
String formatNumber(double v) {
  if (v.isNaN || v.isInfinite) return v.toString();
  if (v == v.roundToDouble() && v.abs() < 1e15) return v.toInt().toString();
  var s = v.toStringAsPrecision(15);
  if (s.contains('e')) return v.toString();
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s;
}

/// True when a number format code shows a date or time.
bool isDateFormat(int id, String? code) {
  if ((id >= 14 && id <= 22) || (id >= 45 && id <= 47)) return true;
  if (code == null) return false;
  // Drop quoted text, escapes and colour/condition brackets.
  final c =
      code
          .replaceAll(RegExp(r'"[^"]*"'), '')
          .replaceAll(RegExp(r'\\.'), '')
          .replaceAll(RegExp(r'\[[^\]]*\]'), '')
          .toLowerCase();
  return RegExp(r'[dmyhs]').hasMatch(c) &&
      !c.contains('#') &&
      !c.contains('0.');
}
