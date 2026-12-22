import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../office/docx_writer.dart';
import '../office/sheet_model.dart';
import '../office/slide_model.dart';
import '../office/xlsx_writer.dart';
import '../pdf_reader_service.dart' show openPdfDocument;

/// Runs [f] on [arg] in a background isolate. [f] must be a top-level or
/// static function: only [f] and [arg] are sent, never the caller's
/// surroundings (a closure written inside a controller or service method can
/// capture `this` and fail with "object is unsendable").
Future<R> runInBackground<A, R>(R Function(A) f, A arg) =>
    Isolate.run(() => f(arg));

/// Fonts for generated PDFs. [regular] must cover the text's script (the
/// standard PDF Helvetica is used when it is null: Latin only).
class PdfFonts {
  final Uint8List? regular;
  const PdfFonts([this.regular]);

  static final _cache = <String, PdfFont>{};

  PdfFont font(double size, {bool bold = false, bool italic = false}) {
    final styles = <PdfFontStyle>[
      if (bold) PdfFontStyle.bold,
      if (italic) PdfFontStyle.italic,
    ];
    final key = '${regular?.length ?? 0}|$size|$bold|$italic';
    return _cache[key] ??=
        regular != null
            ? PdfTrueTypeFont(regular!, size, multiStyle: styles)
            : PdfStandardFont(
              PdfFontFamily.helvetica,
              size,
              multiStyle: styles,
            );
  }

  /// Fonts are bound to the document that used them first: start fresh.
  static void reset() => _cache.clear();
}

/// The conversions themselves, as pure functions on bytes (no Flutter
/// bindings, no GetX), so they run in a background isolate and in tests.
/// Every function returns NEW bytes; sources are never modified.
class ConvertCore {
  ConvertCore._();

  static const _margin = 48.0;

  // ------------------------------------------------------------ Word -> PDF
  /// Paragraphs (with heading sizes and bold), tables and page breaks on A4
  /// pages. Pictures, fonts and colours of the original are not kept.
  static Uint8List blocksToPdf(
    List<DocBlock> blocks, {
    PdfFonts fonts = const PdfFonts(),
    String title = '',
  }) {
    PdfFonts.reset();
    final doc = PdfDocument();
    doc.pageSettings.size = PdfPageSize.a4;
    doc.pageSettings.margins.all = _margin;
    if (title.isNotEmpty) doc.documentInformation.title = title;
    var page = doc.pages.add();
    var top = 0.0;
    final width = page.getClientSize().width;
    double height() => page.getClientSize().height;

    void newPage() {
      page = doc.pages.add();
      top = 0;
    }

    final paginate = PdfLayoutFormat(
      layoutType: PdfLayoutType.paginate,
      breakType: PdfLayoutBreakType.fitPage,
    );
    for (final b in blocks) {
      switch (b) {
        case DocPageBreak _:
          if (top > 0) newPage();
        case DocPara p:
          final size = switch (p.heading) {
            1 => 18.0,
            2 => 15.0,
            3 => 13.0,
            _ => 11.0,
          };
          final rtl = _isRtl(p.text);
          final fmt = PdfStringFormat(
            textDirection:
                rtl ? PdfTextDirection.rightToLeft : PdfTextDirection.none,
            alignment: rtl ? PdfTextAlignment.right : PdfTextAlignment.left,
            lineSpacing: 2,
          );
          if (top > height() - size * 2) newPage();
          final r = PdfTextElement(
            text: p.text.replaceAll('\t', '    '),
            font: fonts.font(size, bold: p.bold || p.heading > 0),
            format: fmt,
          ).draw(
            page: page,
            bounds: Rect.fromLTWH(0, top, width, height() - top),
            format: paginate,
          );
          if (r != null) {
            page = r.page;
            top = r.bounds.bottom + (p.heading > 0 ? 8 : 6);
          }
        case DocTable t:
          if (t.rows.isEmpty) continue;
          final cols = t.rows.fold<int>(
            0,
            (m, r) => r.length > m ? r.length : m,
          );
          if (cols == 0) continue;
          final grid = PdfGrid();
          grid.style = PdfGridStyle(
            font: fonts.font(9.5),
            cellPadding: PdfPaddings(left: 4, right: 4, top: 3, bottom: 3),
          );
          grid.columns.add(count: cols);
          for (var ri = 0; ri < t.rows.length; ri++) {
            final row = grid.rows.add();
            for (var c = 0; c < cols; c++) {
              row.cells[c].value = c < t.rows[ri].length ? t.rows[ri][c] : '';
            }
            if (t.header && ri == 0) {
              row.style = PdfGridRowStyle(font: fonts.font(9.5, bold: true));
            }
          }
          if (top > height() - 40) newPage();
          final r = grid.draw(
            page: page,
            bounds: Rect.fromLTWH(0, top, width, 0),
            format: paginate,
          );
          if (r != null) {
            page = r.page;
            top = r.bounds.bottom + 10;
          }
      }
    }
    final out = Uint8List.fromList(doc.saveSync());
    doc.dispose();
    PdfFonts.reset();
    return out;
  }

  static final _rtlRe = RegExp(
    r'[\u0590-\u05FF\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]',
  );
  static bool _isRtl(String s) => _rtlRe.hasMatch(s);

  /// Plain text (TXT, legacy Word, RTF, ODT…) as paragraphs for
  /// [blocksToPdf] / [DocxWriter]. Blank lines separate paragraphs; single
  /// line breaks inside a paragraph are kept.
  static List<DocBlock> textToBlocks(String text) {
    final out = <DocBlock>[];
    for (final para in text
        .replaceAll('\r\n', '\n')
        .split(RegExp(r'\n\s*\n'))) {
      final t = para.trimRight();
      if (t.trim().isNotEmpty) out.add(DocPara(t));
    }
    return out;
  }

  // ------------------------------------------------------------ PDF -> Word
  /// One block list from PDF page texts: paragraphs rebuilt from lines (a
  /// line that ends a sentence or is followed by an indented / short line
  /// ends a paragraph), and a page break between pages. Text only.
  static List<DocBlock> pdfPagesToBlocks(List<String> pages) {
    final out = <DocBlock>[];
    for (var i = 0; i < pages.length; i++) {
      if (i > 0) out.add(const DocPageBreak());
      final lines =
          pages[i].replaceAll('\r\n', '\n').split('\n').map((l) {
            return l.trimRight();
          }).toList();
      final buf = StringBuffer();
      void flush() {
        final s = buf.toString().trim();
        if (s.isNotEmpty) out.add(DocPara(s));
        buf.clear();
      }

      for (var j = 0; j < lines.length; j++) {
        final l = lines[j].trim();
        if (l.isEmpty) {
          flush();
          continue;
        }
        if (buf.isNotEmpty) buf.write(' ');
        buf.write(l);
        final ends = RegExp(r'[.!?:;)"”’۔]$').hasMatch(l);
        final next = j + 1 < lines.length ? lines[j + 1] : '';
        final nextStartsNew =
            next.trim().isEmpty ||
            RegExp(r'^\s*([•\-–*]|\d+[.)])\s').hasMatch(next) ||
            (next.startsWith('  ') && !lines[j].startsWith('  '));
        if ((ends && l.length < 90) || nextStartsNew || l.length < 40) {
          flush();
        }
      }
      flush();
    }
    if (out.isEmpty) out.add(const DocPara(''));
    return out;
  }

  // ------------------------------------------------------------ PDF text
  /// Page texts of a PDF (empty strings for scanned pages).
  static List<String> pdfText(Uint8List bytes) {
    final doc = openPdfDocument(bytes);
    try {
      final ex = PdfTextExtractor(doc);
      return [
        for (var i = 0; i < doc.pages.count; i++)
          ex.extractText(startPageIndex: i, endPageIndex: i),
      ];
    } finally {
      doc.dispose();
    }
  }

  /// Size of each page in points.
  static List<Size> pdfPageSizes(Uint8List bytes) {
    final doc = openPdfDocument(bytes);
    try {
      return [for (var i = 0; i < doc.pages.count; i++) doc.pages[i].size];
    } finally {
      doc.dispose();
    }
  }

  // ------------------------------------------------------------ PDF -> Excel
  /// Rows of cells per page. Words on one text line are split into cells
  /// where the horizontal gap is wider than about a character, so tables
  /// and aligned columns land in separate columns.
  static List<List<List<String>>> pdfRows(Uint8List bytes) {
    final doc = openPdfDocument(bytes);
    try {
      final ex = PdfTextExtractor(doc);
      final pages = <List<List<String>>>[];
      for (var i = 0; i < doc.pages.count; i++) {
        final lines = ex.extractTextLines(startPageIndex: i, endPageIndex: i)
          ..sort((a, b) {
            final dy = a.bounds.top - b.bounds.top;
            if (dy.abs() > 2) return dy.sign.toInt();
            return (a.bounds.left - b.bounds.left).sign.toInt();
          });
        // Lines at the same height (two text runs) are merged.
        final merged = <List<(Rect, String, double)>>[];
        double? lastTop;
        for (final l in lines) {
          final words = [
            for (final w in l.wordCollection)
              if (w.text.trim().isNotEmpty)
                (w.bounds, w.text.trim(), w.fontSize),
          ];
          if (words.isEmpty) {
            if (l.text.trim().isEmpty) continue;
            words.add((l.bounds, l.text.trim(), l.fontSize));
          }
          if (lastTop != null &&
              (l.bounds.top - lastTop).abs() <= 2 &&
              merged.isNotEmpty) {
            merged.last.addAll(words);
          } else {
            merged.add(words);
          }
          lastTop = l.bounds.top;
        }
        final rows = <List<String>>[];
        for (final words in merged) {
          words.sort((a, b) => a.$1.left.compareTo(b.$1.left));
          final cells = <String>[];
          final cur = StringBuffer();
          Rect? prev;
          for (final (r, t, fs) in words) {
            final gap = prev == null ? 0 : r.left - prev.right;
            final limit = (fs > 0 ? fs : 10) * 1.2;
            if (prev != null && gap > limit) {
              cells.add(cur.toString().trim());
              cur.clear();
            } else if (prev != null && gap > 0.5) {
              cur.write(' ');
            }
            cur.write(t);
            prev = r;
          }
          if (cur.isNotEmpty) cells.add(cur.toString().trim());
          if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
        }
        // Fallback: plain text split on runs of spaces / tabs.
        if (rows.isEmpty) {
          final t = ex.extractText(startPageIndex: i, endPageIndex: i);
          for (final l in t.split('\n')) {
            if (l.trim().isEmpty) continue;
            rows.add(l.trim().split(RegExp(r'\t|\s{2,}')));
          }
        }
        pages.add(rows);
      }
      return pages;
    } finally {
      doc.dispose();
    }
  }

  /// Workbook for [pdfRows]: one sheet per page (up to 50 pages), or one
  /// sheet with a page column for longer documents.
  static Uint8List pdfRowsToXlsx(List<List<List<String>>> pages) {
    final sheets = <XSheet>[];
    if (pages.length <= 50) {
      for (var i = 0; i < pages.length; i++) {
        sheets.add(
          XSheet.fromText(
            'Page ${i + 1}',
            pages[i].isEmpty
                ? [
                  const ['(no text on this page)'],
                ]
                : pages[i],
          ),
        );
      }
    } else {
      final rows = <List<String>>[
        ['Page', 'Text'],
      ];
      for (var i = 0; i < pages.length; i++) {
        for (final r in pages[i]) {
          rows.add(['${i + 1}', ...r]);
        }
      }
      sheets.add(XSheet.fromText('PDF', rows, boldFirstRow: true));
    }
    return XlsxWriter.build(sheets);
  }

  // ------------------------------------------------------------ Excel -> PDF
  /// Each sheet as a table: the first row bold (as a header), wide sheets
  /// on landscape pages and split into column groups that fit, long sheets
  /// continue on more pages with the header repeated.
  static Uint8List workbookToPdf(
    Workbook wb, {
    PdfFonts fonts = const PdfFonts(),
    int maxRows = 5000,
  }) {
    PdfFonts.reset();
    final doc = PdfDocument();
    doc.pageSettings.margins.all = 32;
    var any = false;
    for (final s in wb.sheets) {
      if (s.isEmpty) continue;
      any = true;
      final rows = s.rowCount.clamp(0, maxRows);
      const perPage = 8;
      for (var c0 = 0; c0 < s.colCount; c0 += perPage) {
        final c1 = (c0 + perPage).clamp(0, s.colCount);
        final cols = c1 - c0;
        final section = doc.sections!.add();
        section.pageSettings.size = PdfPageSize.a4;
        section.pageSettings.orientation =
            cols > 5
                ? PdfPageOrientation.landscape
                : PdfPageOrientation.portrait;
        final page = section.pages.add();
        final w = page.getClientSize().width;
        final head = PdfTextElement(
          text:
              s.colCount > perPage
                  ? '${s.name}  (columns ${columnLetters(c0)}-${columnLetters(c1 - 1)})'
                  : s.name,
          font: fonts.font(13, bold: true),
        ).draw(page: page, bounds: Rect.fromLTWH(0, 0, w, 24));
        final grid = PdfGrid();
        grid.style = PdfGridStyle(
          font: fonts.font(9),
          cellPadding: PdfPaddings(left: 3, right: 3, top: 2, bottom: 2),
        );
        grid.columns.add(count: cols);
        grid.headers.add(1);
        final h = grid.headers[0];
        for (var c = 0; c < cols; c++) {
          h.cells[c].value = s.cell(0, c0 + c);
        }
        h.style = PdfGridRowStyle(
          font: fonts.font(9, bold: true),
          backgroundBrush: PdfSolidBrush(PdfColor(238, 237, 252)),
        );
        grid.repeatHeader = true;
        for (var r = 1; r < rows; r++) {
          final row = grid.rows.add();
          for (var c = 0; c < cols; c++) {
            final v = s.cell(r, c0 + c);
            row.cells[c].value = v;
            if (_looksNumeric(v)) {
              row.cells[c].stringFormat = PdfStringFormat(
                alignment: PdfTextAlignment.right,
              );
            }
            if (s.bold.contains(SheetData.key(r, c0 + c))) {
              row.cells[c].style = PdfGridCellStyle(
                font: fonts.font(9, bold: true),
              );
            }
          }
        }
        grid.draw(
          page: page,
          bounds: Rect.fromLTWH(0, (head?.bounds.bottom ?? 0) + 6, w, 0),
          format: PdfLayoutFormat(layoutType: PdfLayoutType.paginate),
        );
      }
    }
    if (!any) {
      final page = doc.pages.add();
      PdfTextElement(
        text: 'This workbook is empty.',
        font: fonts.font(12),
      ).draw(page: page, bounds: const Rect.fromLTWH(0, 0, 400, 40));
    }
    final out = Uint8List.fromList(doc.saveSync());
    doc.dispose();
    PdfFonts.reset();
    return out;
  }

  static bool _looksNumeric(String v) =>
      RegExp(r'^[-+]?[\d,]*\.?\d+%?$').hasMatch(v.trim());

  // ------------------------------------------------------------ Slides -> PDF
  /// One PDF page per slide at the slide's size: backgrounds, shape fills
  /// and outlines, pictures, text boxes with their sizes, bold / italic,
  /// colours and alignment, and simple tables. Effects, gradients, charts
  /// and SmartArt are not drawn (same limits as the slide viewer).
  static Uint8List deckToPdf(
    SlideDeck deck, {
    PdfFonts fonts = const PdfFonts(),
  }) {
    PdfFonts.reset();
    final doc = PdfDocument();
    final size = Size(
      deck.width <= 0 ? 720 : deck.width,
      deck.height <= 0 ? 405 : deck.height,
    );
    final slides = [
      ...deck.slides,
      for (final img in deck.looseImages)
        SlideData(
          shapes: [
            SlideShape(
              kind: SlideShapeKind.picture,
              x: 0,
              y: 0,
              w: size.width,
              h: size.height,
              image: img,
            ),
          ],
        ),
    ];
    if (slides.isEmpty) throw const FormatException('This deck has no slides');
    for (final s in slides) {
      final section = doc.sections!.add();
      section.pageSettings.margins.all = 0;
      section.pageSettings.size = size;
      section.pageSettings.orientation =
          size.width > size.height
              ? PdfPageOrientation.landscape
              : PdfPageOrientation.portrait;
      final page = section.pages.add();
      final g = page.graphics;
      final area = Rect.fromLTWH(0, 0, size.width, size.height);
      g.drawRectangle(
        brush: PdfSolidBrush(_color(s.background ?? 0xFFFFFFFF)),
        bounds: area,
      );
      if (s.backgroundImage != null) _image(g, s.backgroundImage!, area);
      for (final sh in s.shapes) {
        final box = Rect.fromLTWH(sh.x, sh.y, sh.w, sh.h);
        if (sh.fill != null || sh.line != null) {
          final brush =
              sh.fill == null ? null : PdfSolidBrush(_color(sh.fill!));
          final pen = sh.line == null ? null : PdfPen(_color(sh.line!));
          if (sh.ellipse) {
            g.drawEllipse(box, brush: brush, pen: pen);
          } else {
            g.drawRectangle(brush: brush, pen: pen, bounds: box);
          }
        }
        switch (sh.kind) {
          case SlideShapeKind.picture:
            if (sh.image != null) _image(g, sh.image!, box);
          case SlideShapeKind.table:
            if (sh.table.isNotEmpty) _slideTable(page, sh, box, fonts);
          case SlideShapeKind.text:
          case SlideShapeKind.shape:
            _slideText(page, sh, box, fonts);
        }
      }
    }
    final out = Uint8List.fromList(doc.saveSync());
    doc.dispose();
    PdfFonts.reset();
    return out;
  }

  static PdfColor _color(int argb) => PdfColor(
    (argb >> 16) & 0xFF,
    (argb >> 8) & 0xFF,
    argb & 0xFF,
    (argb >> 24) & 0xFF,
  );

  static void _image(PdfGraphics g, Uint8List bytes, Rect box) {
    try {
      g.drawImage(PdfBitmap(bytes), box);
    } catch (_) {
      // EMF/WMF/TIFF pictures can't be drawn; skip them.
    }
  }

  static void _slideText(
    PdfPage page,
    SlideShape sh,
    Rect box,
    PdfFonts fonts,
  ) {
    final paras = sh.paragraphs.where((p) => p.text.trim().isNotEmpty);
    if (paras.isEmpty) return;
    const pad = 7.2; // PowerPoint's default text inset (0.1 inch)
    final inner = Rect.fromLTRB(
      box.left + pad,
      box.top + 3.6,
      (box.right - pad).clamp(box.left + pad + 10, double.infinity),
      box.bottom,
    );
    // Total height first, for vertical anchoring.
    final items = <(PdfTextElement, double)>[];
    for (final p in sh.paragraphs) {
      final text = p.text;
      final first = p.runs.isEmpty ? const SlideRun('') : p.runs.first;
      final size = first.size <= 0 ? 18.0 : first.size.clamp(4.0, 120.0);
      if (text.trim().isEmpty) {
        items.add((PdfTextElement(text: ' ', font: fonts.font(size)), size));
        continue;
      }
      final rtl = _isRtl(text);
      final el = PdfTextElement(
        text: (p.bullet ? '•  ' : '') + text,
        font: fonts.font(size, bold: first.bold, italic: first.italic),
        brush: PdfSolidBrush(_color(first.color ?? 0xFF000000)),
        format: PdfStringFormat(
          alignment:
              rtl
                  ? PdfTextAlignment.right
                  : switch (p.align) {
                    'ctr' => PdfTextAlignment.center,
                    'r' => PdfTextAlignment.right,
                    'just' => PdfTextAlignment.justify,
                    _ => PdfTextAlignment.left,
                  },
          textDirection:
              rtl ? PdfTextDirection.rightToLeft : PdfTextDirection.none,
        ),
      );
      items.add((el, size));
    }
    var total = 0.0;
    final heights = <double>[];
    for (final (el, size) in items) {
      final indent = 0.0;
      final w = inner.width - indent;
      final measured = el.font.measureString(
        el.text,
        layoutArea: Size(w <= 0 ? 10 : w, 0),
        format: el.stringFormat,
      );
      final h = measured.height <= 0 ? size * 1.2 : measured.height;
      heights.add(h);
      total += h + size * 0.15;
    }
    var y = switch (sh.anchor) {
      'ctr' => inner.top + (inner.height - total) / 2,
      'b' => inner.bottom - total,
      _ => inner.top,
    };
    if (y < box.top) y = box.top;
    for (var i = 0; i < items.length; i++) {
      final (el, size) = items[i];
      final p = sh.paragraphs[i];
      final indent = p.level * 18.0;
      el.draw(
        page: page,
        bounds: Rect.fromLTWH(
          inner.left + indent,
          y,
          (inner.width - indent).clamp(10, double.infinity),
          heights[i] + 2,
        ),
      );
      y += heights[i] + size * 0.15;
    }
  }

  static void _slideTable(
    PdfPage page,
    SlideShape sh,
    Rect box,
    PdfFonts fonts,
  ) {
    final cols = sh.table.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    if (cols == 0) return;
    final grid = PdfGrid();
    grid.style = PdfGridStyle(
      font: fonts.font(10),
      cellPadding: PdfPaddings(left: 3, right: 3, top: 2, bottom: 2),
    );
    grid.columns.add(count: cols);
    for (var r = 0; r < sh.table.length; r++) {
      final row = grid.rows.add();
      for (var c = 0; c < cols; c++) {
        row.cells[c].value = c < sh.table[r].length ? sh.table[r][c] : '';
      }
      if (r == 0) row.style = PdfGridRowStyle(font: fonts.font(10, bold: true));
    }
    // Drawn at the origin of a translated canvas: PdfGrid lays columns out
    // wrongly when its bounds start away from the page's left edge.
    final g = page.graphics;
    g.save();
    g.translateTransform(box.left, box.top);
    grid.draw(graphics: g, bounds: Rect.fromLTWH(0, 0, box.width, 0));
    g.restore();
  }

  // ------------------------------------------------------------ text <-> sheets
  /// CSV text for one sheet (RFC 4180 quoting).
  static String sheetToCsv(SheetData s) {
    String q(String v) =>
        RegExp(r'[",\r\n]').hasMatch(v) ? '"${v.replaceAll('"', '""')}"' : v;
    final b = StringBuffer();
    for (var r = 0; r < s.rowCount; r++) {
      b.write([for (var c = 0; c < s.colCount; c++) q(s.cell(r, c))].join(','));
      b.write('\r\n');
    }
    return b.toString();
  }

  /// UTF-8 with a byte order mark, so Excel opens accented and non-Latin
  /// text correctly.
  static Uint8List csvBytes(String csv) =>
      Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)]);

  /// A workbook (e.g. read from CSV) as a real .xlsx, numbers as numbers and
  /// the first row bold.
  static Uint8List workbookToXlsx(Workbook wb, {bool boldFirstRow = true}) =>
      XlsxWriter.build([
        for (final s in wb.sheets)
          XSheet.fromText(
            s.name,
            XSheet.textRows(s),
            boldFirstRow: boldFirstRow,
          ),
      ]);
}
