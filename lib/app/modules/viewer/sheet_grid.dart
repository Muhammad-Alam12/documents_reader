import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/ui_helpers.dart';
import '../../services/office/sheet_model.dart';

/// A spreadsheet the way Excel shows it: column letters on top and row
/// numbers on the left (both frozen), scrolling in both directions, merged
/// cells, the file's column widths, and one tab per sheet. Only the cells
/// on screen are built, so large sheets stay smooth.
class SheetGrid extends StatefulWidget {
  const SheetGrid({super.key, required this.workbook});
  final Workbook workbook;

  @override
  State<SheetGrid> createState() => _SheetGridState();
}

class _SheetGridState extends State<SheetGrid> {
  int _sheet = 0;
  double _zoom = 1;
  final _v = ScrollController();
  final _h = ScrollController();

  static const _defaultCol = 88.0;
  static const _defaultRow = 26.0;
  static const _headerRow = 26.0;

  @override
  void dispose() {
    _v.dispose();
    _h.dispose();
    super.dispose();
  }

  void _select(int i) {
    if (i == _sheet) return;
    setState(() => _sheet = i);
    if (_v.hasClients) _v.jumpTo(0);
    if (_h.hasClients) _h.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final sheets = widget.workbook.sheets;
    final s = sheets[_sheet.clamp(0, sheets.length - 1)];
    return Column(
      children: [
        Expanded(
          child:
              s.isEmpty && s.merges.isEmpty
                  ? Center(
                    child: Text(
                      'This sheet is empty',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  )
                  : _Grid(
                    key: ValueKey(_sheet),
                    sheet: s,
                    zoom: _zoom,
                    vertical: _v,
                    horizontal: _h,
                  ),
        ),
        _bottomBar(context, sheets, s),
      ],
    );
  }

  Widget _bottomBar(BuildContext context, List<SheetData> sheets, SheetData s) {
    final t = context.tokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.s,
                  vertical: AppSpace.s,
                ),
                itemCount: sheets.length,
                separatorBuilder: (_, _) => const SizedBox(width: AppSpace.xs),
                itemBuilder:
                    (_, i) => ChoiceChip(
                      label: Text(
                        sheets[i].name.isEmpty
                            ? 'Sheet ${i + 1}'
                            : sheets[i].name,
                      ),
                      selected: i == _sheet,
                      onSelected: (_) => _select(i),
                      visualDensity: VisualDensity.compact,
                    ),
              ),
            ),
          ),
          if (s.truncated)
            Tooltip(
              message:
                  'Showing the first ${SheetData.maxRows} rows and '
                  '${SheetData.maxCols} columns',
              child: Icon(Icons.info_outline_rounded, color: t.warning),
            ),
          IconButton(
            tooltip: 'Zoom out',
            onPressed:
                _zoom <= 0.6
                    ? null
                    : () =>
                        setState(() => _zoom = (_zoom - 0.2).clamp(0.6, 2.0)),
            icon: const Icon(Icons.zoom_out),
          ),
          IconButton(
            tooltip: 'Zoom in',
            onPressed:
                _zoom >= 2.0
                    ? null
                    : () =>
                        setState(() => _zoom = (_zoom + 0.2).clamp(0.6, 2.0)),
            icon: const Icon(Icons.zoom_in),
          ),
        ],
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({
    super.key,
    required this.sheet,
    required this.zoom,
    required this.vertical,
    required this.horizontal,
  });

  final SheetData sheet;
  final double zoom;
  final ScrollController vertical, horizontal;

  static final _number = RegExp(r'^[-+]?[\d,]*\.?\d+([eE][-+]?\d+)?%?$');

  /// Cell key -> the merged range covering it.
  Map<int, SheetMerge> _mergeIndex() {
    final out = <int, SheetMerge>{};
    var budget = 300000;
    for (final m in sheet.merges) {
      for (var r = m.firstRow; r <= m.lastRow && budget > 0; r++) {
        for (var c = m.firstCol; c <= m.lastCol && budget > 0; c++) {
          out[SheetData.key(r, c)] = m;
          budget--;
        }
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final merges = _mergeIndex();
    // Some empty rows/columns past the data, like a spreadsheet app.
    final rows = sheet.rowCount + 1 + 20;
    final cols = sheet.colCount + 1 + 5;
    final rowHeaderWidth =
        (28 + 8 * '${sheet.rowCount + 20}'.length).toDouble() * zoom;
    final line = BorderSide(color: t.border);
    final headerBg = t.subtle;
    // Tabular figures so numbers line up down a column.
    final cellStyle = tt.bodyMedium!.copyWith(
      fontSize: 13.5 * zoom,
      height: 1.25,
      color: t.ink,
      fontFeatures: AppType.tabular,
    );
    final headerStyle = tt.labelMedium!.copyWith(
      fontSize: 12 * zoom,
      color: t.secondary,
      fontWeight: FontWeight.w600,
      fontFeatures: AppType.tabular,
    );

    return ColoredBox(
      color: t.surface,
      child: TableView.builder(
        verticalDetails: ScrollableDetails.vertical(controller: vertical),
        horizontalDetails: ScrollableDetails.horizontal(controller: horizontal),
        diagonalDragBehavior: DiagonalDragBehavior.free,
        pinnedRowCount: 1,
        pinnedColumnCount: 1,
        rowCount: rows,
        columnCount: cols,
        columnBuilder: (c) {
          final w =
              c == 0
                  ? rowHeaderWidth
                  : (sheet.colWidths[c - 1] ?? _SheetGridState._defaultCol) *
                      zoom;
          return TableSpan(
            extent: FixedTableSpanExtent(w),
            backgroundDecoration: TableSpanDecoration(
              color: c == 0 ? headerBg : null,
              border: TableSpanBorder(trailing: line),
            ),
          );
        },
        rowBuilder: (r) {
          final h =
              r == 0
                  ? _SheetGridState._headerRow * zoom
                  : ((sheet.rowHeights[r - 1] ?? _SheetGridState._defaultRow) *
                          zoom)
                      .clamp(14.0, 600.0);
          return TableSpan(
            extent: FixedTableSpanExtent(h),
            backgroundDecoration: TableSpanDecoration(
              color: r == 0 ? headerBg : null,
              border: TableSpanBorder(trailing: line),
            ),
          );
        },
        cellBuilder: (context, v) {
          if (v.row == 0 && v.column == 0) {
            return const TableViewCell(child: SizedBox.shrink());
          }
          if (v.row == 0) {
            return TableViewCell(
              child: Center(
                child: Text(columnLetters(v.column - 1), style: headerStyle),
              ),
            );
          }
          if (v.column == 0) {
            return TableViewCell(
              child: Center(child: Text('${v.row}', style: headerStyle)),
            );
          }
          final r = v.row - 1, c = v.column - 1;
          final m = merges[SheetData.key(r, c)];
          final text =
              m == null ? sheet.cell(r, c) : sheet.cell(m.firstRow, m.firstCol);
          final bold = sheet.bold.contains(
            m == null
                ? SheetData.key(r, c)
                : SheetData.key(m.firstRow, m.firstCol),
          );
          final numeric = text.isNotEmpty && _number.hasMatch(text.trim());
          final child =
              text.isEmpty
                  ? const SizedBox.shrink()
                  : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onLongPress: () {
                      Clipboard.setData(ClipboardData(text: text));
                      Ui.toast('Cell copied');
                    },
                    child: _maybeTip(
                      text,
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6 * zoom),
                        child: Align(
                          alignment:
                              m != null
                                  ? Alignment.center
                                  : (numeric
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft),
                          child: Text(
                            text,
                            maxLines: m == null ? 1 : 4,
                            overflow: TextOverflow.ellipsis,
                            softWrap: m != null,
                            style:
                                bold
                                    ? cellStyle.copyWith(
                                      fontWeight: FontWeight.w700,
                                    )
                                    : cellStyle,
                          ),
                        ),
                      ),
                    ),
                  );
          if (m == null) return TableViewCell(child: child);
          return TableViewCell(
            rowMergeStart: m.firstRow + 1,
            rowMergeSpan: m.rowSpan,
            columnMergeStart: m.firstCol + 1,
            columnMergeSpan: m.colSpan,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.surface,
                border: Border(right: line, bottom: line),
              ),
              child: child,
            ),
          );
        },
      ),
    );
  }

  /// Long values can be read in full with a tap.
  static Widget _maybeTip(String text, Widget child) =>
      text.length <= 40
          ? child
          : Tooltip(
            message: text,
            triggerMode: TooltipTriggerMode.tap,
            child: child,
          );
}
