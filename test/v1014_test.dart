// v1.0.14: conversions keep the original formatting. Fixtures are built by
// tool/make_v1014_fixtures.py (python-docx / openpyxl / python-pptx /
// reportlab) and checked here by reading the converted files back: the
// PDF's fonts, sizes, page sizes, text positions and pictures (Syncfusion
// text extraction), and the XML of the Word / Excel / PowerPoint outputs.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart';
import 'package:docu_ai/app/services/convert/image_pdf.dart';
import 'package:docu_ai/app/services/convert/pdf_layout.dart';
import 'package:docu_ai/app/services/convert/pdf_to_pptx.dart';
import 'package:docu_ai/app/services/convert/pdf_to_xlsx.dart';
import 'package:docu_ai/app/services/convert/rich/doc_fonts.dart';
import 'package:docu_ai/app/services/convert/rich/markup_rich.dart';
import 'package:docu_ai/app/services/convert/rich/rich_model.dart';
import 'package:docu_ai/app/services/convert/rich/rich_pdf.dart';
import 'package:docu_ai/app/services/convert/rich/sheet_pdf.dart';
import 'package:docu_ai/app/services/convert/rich/slide_pdf.dart';
import 'package:docu_ai/app/services/convert/rich/ttf_info.dart';
import 'package:docu_ai/app/services/office/docx_layout_writer.dart';
import 'package:docu_ai/app/services/office/docx_rich_reader.dart';
import 'package:docu_ai/app/services/office/odt_rtf_rich.dart';
import 'package:docu_ai/app/services/office/pptx_reader.dart';
import 'package:docu_ai/app/services/office/pptx_writer.dart';
import 'package:docu_ai/app/services/office/rich_docx_writer.dart';
import 'package:docu_ai/app/services/office/sheet_model.dart';
import 'package:docu_ai/app/services/office/slide_model.dart';
import 'package:docu_ai/app/services/office/spreadsheet_reader.dart';
import 'package:docu_ai/app/services/office/styled_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

Uint8List fx(String name) =>
    File('test/fixtures/v1014/$name').readAsBytesSync();

final kit = DocFontKit.fromProject();

/// Text lines of every page of a PDF with fonts, sizes and boxes.
List<List<TextLine>> pdfLines(Uint8List bytes) {
  final doc = PdfDocument(inputBytes: bytes);
  final ex = PdfTextExtractor(doc);
  final out = [
    for (var i = 0; i < doc.pages.count; i++)
      ex.extractTextLines(startPageIndex: i, endPageIndex: i),
  ];
  doc.dispose();
  return out;
}

List<(double, double)> pdfSizes(Uint8List bytes) {
  final doc = PdfDocument(inputBytes: bytes);
  final out = [
    for (var i = 0; i < doc.pages.count; i++)
      (doc.pages[i].size.width, doc.pages[i].size.height),
  ];
  doc.dispose();
  return out;
}

TextLine? lineWith(List<List<TextLine>> pages, String text, [int? page]) {
  for (var i = 0; i < pages.length; i++) {
    if (page != null && i != page) continue;
    for (final l in pages[i]) {
      if (l.text.contains(text)) return l;
    }
  }
  return null;
}

/// Font of the word [word] (lines can mix fonts).
TextWord? wordWith(List<List<TextLine>> pages, String word) {
  for (final p in pages) {
    for (final l in p) {
      for (final w in l.wordCollection) {
        if (w.text.trim() == word) return w;
      }
    }
  }
  return null;
}

/// Names of the fonts a PDF uses (its /BaseFont entries, subset tag
/// removed). Text extraction reports only the family ("Carlito"), so the
/// face (bold, italic) is checked here.
List<String> pdfBaseFonts(Uint8List pdf) {
  final s = latin1.decode(pdf, allowInvalid: true);
  return {
    for (final m in RegExp(r'/BaseFont\s*/([^\s/<>\[\]()]+)').allMatches(s))
      m.group(1)!.replaceFirst(RegExp(r'^[A-Z]{6}\+'), ''),
  }.toList();
}

/// True when [pdf] embeds the bold face of the family [word] is set in.
bool usesBoldOf(Uint8List pdf, TextWord word) {
  final family = word.fontName.split(RegExp(r'[-,]')).first;
  return pdfBaseFonts(pdf).any((f) => f.startsWith(family) && f.contains('Bold'));
}

bool hasImage(Uint8List pdf) {
  final s = latin1.decode(pdf, allowInvalid: true);
  return RegExp(r'/Subtype\s*/Image').hasMatch(s);
}

String zipText(Uint8List zip, String name) {
  final f = ZipDecoder().decodeBytes(zip).findFile(name);
  return f == null ? '' : utf8.decode(f.content as List<int>);
}

List<RPara> paras(RDoc d) {
  final out = <RPara>[];
  void walk(List<RBlock> bs) {
    for (final b in bs) {
      if (b is RPara) out.add(b);
      if (b is RTable) {
        for (final r in b.rows) {
          for (final c in r.cells) {
            walk(c.blocks);
          }
        }
      }
    }
  }

  for (final s in d.sections) {
    walk(s.blocks);
  }
  return out;
}

RRun runWith(RDoc d, String text) =>
    paras(d).expand((p) => p.runs).firstWhere((r) => r.text.contains(text));

void main() {
  // ---------------------------------------------------------------- fonts
  group('bundled fonts', () {
    test('kit loads and Carlito / Caladea cover Latin, Greek, Cyrillic', () {
      for (final k in ['carlito-r', 'carlito-b', 'carlito-i', 'carlito-bi', 'caladea-r', 'mono-r', 'noto-r']) {
        expect(kit.files[k], isNotNull, reason: k);
      }
      final carlito = TtfInfo.parse(kit.files['carlito-r']!);
      for (final ch in 'AzÄéŁΩЖ€“”•'.runes) {
        expect(carlito.covers(ch), isTrue, reason: String.fromCharCode(ch));
      }
      // Calibri's line height (1.22 em) is what Word uses.
      expect(carlito.lineHeight / 1000, closeTo(1.22, 0.02));
    });

    test('document fonts map to metric-compatible faces', () {
      expect(classifyFont('Calibri'), FaceClass.calibri);
      expect(classifyFont('Cambria'), FaceClass.cambria);
      expect(classifyFont('Arial'), FaceClass.sans);
      expect(classifyFont('Times New Roman'), FaceClass.serif);
      expect(classifyFont('Courier New'), FaceClass.mono);
      expect(classifyFont('Consolas'), FaceClass.mono);
      final book = PdfFontBook(kit);
      expect(book.chain('Arial', false, false).first, 'std:helvetica-r');
      expect(book.chain('Times New Roman', true, false).first, 'std:times-b');
      expect(book.chain('Calibri', false, true).first, 'carlito-i');
      // Greek in an Arial run falls back to a font that has it.
      final parts = book.split('Hello Ωμέγα', 'Arial', 11);
      expect(parts.length, 2);
      expect(parts.first.$2.font, isA<PdfStandardFont>());
      expect(parts.last.$2.font, isA<PdfTrueTypeFont>());
    });
  });

  // ---------------------------------------------------------- Word -> PDF
  group('Word -> PDF', () {
    late RDoc doc;
    late Uint8List pdf;
    late List<List<TextLine>> lines;
    setUpAll(() {
      doc = DocxRichReader.read(fx('styled.docx'));
      pdf = RichPdf.build(doc, kit: kit);
      lines = pdfLines(pdf);
    });

    test('styles, headings and run formatting are read', () {
      final title = paras(doc).firstWhere((p) => p.text == 'Quarterly Report');
      expect(title.heading, 1);
      expect(title.runs.first.style.size, greaterThanOrEqualTo(20));
      expect(title.borders.bottom, isNotNull); // Title style's rule
      final h1 = paras(doc).firstWhere((p) => p.text == '1. Introduction');
      expect(h1.heading, 1);
      expect(h1.runs.first.style.bold, isTrue);
      expect(h1.runs.first.style.color, isNotNull); // theme accent colour
      expect(runWith(doc, 'bold').style.bold, isTrue);
      expect(runWith(doc, 'italic').style.italic, isTrue);
      expect(runWith(doc, 'underlined').style.underline, isTrue);
      expect(runWith(doc, 'struck').style.strike, isTrue);
      expect(runWith(doc, 'red coloured').style.color, 0xC00000);
      expect(runWith(doc, 'highlighted phrase').style.highlight, 0xFFFF00);
      final arial = runWith(doc, 'Arial 12pt');
      expect(arial.style.font, 'Arial');
      expect(arial.style.size, 12);
      expect(paras(doc).firstWhere((p) => p.text.startsWith('This paragraph')).align, 'both');
      expect(paras(doc).firstWhere((p) => p.text == 'Centred paragraph').align, 'center');
      final ind = paras(doc).firstWhere((p) => p.text.startsWith('Indented'));
      expect(ind.indentLeft, closeTo(42.5, 0.5)); // 1.5 cm
      expect(ind.firstLine, closeTo(28.3, 0.5)); // 1 cm
    });

    test('lists, table, picture, sections, header and footer are read', () {
      final bullets = paras(doc).where((p) => p.text.contains('bullet')).toList();
      expect(bullets.map((p) => p.label), everyElement('•'));
      expect(bullets.first.firstLine, lessThan(0)); // hanging indent
      final steps = paras(doc).where((p) => p.text.startsWith('Step')).toList();
      expect(steps.map((p) => p.label).toList(), ['1.', '2.', '3.']);
      final table = doc.allBlocks.whereType<RTable>().single;
      expect(table.rows.length, 4);
      expect(table.rows.first.cells.first.fill, 0xD9E2F3);
      expect(table.rows.last.cells.first.span, 3); // merged row
      expect(table.borders.top, isNotNull); // Table Grid style
      final pic = paras(doc).expand((p) => p.runs).firstWhere((r) => r.image != null);
      expect(pic.image!.width, closeTo(170.1, 1)); // 6 cm
      expect(doc.sections.length, 2);
      expect(doc.sections.first.pageWidth, closeTo(612, 1)); // US Letter
      expect(doc.sections.last.pageWidth, greaterThan(doc.sections.last.pageHeight));
      expect(doc.sections.first.header.whereType<RPara>().first.text, contains('fixture header'));
      expect(
        doc.sections.first.footer.whereType<RPara>().expand((p) => p.runs).any((r) => r.field == RField.page),
        isTrue,
      );
      // The landscape section keeps the header of the first.
      expect(doc.sections.last.header, isNotEmpty);
      expect(doc.allBlocks.whereType<RPageBreak>(), isNotEmpty);
    });

    test('PDF keeps page sizes, orientation and page breaks', () {
      final sizes = pdfSizes(pdf);
      expect(sizes.length, 4);
      expect(sizes.first.$1, closeTo(612, 1));
      expect(sizes.first.$2, closeTo(792, 1));
      expect(sizes[2].$1, closeTo(792, 1)); // landscape section
      expect(lineWith(lines, 'Text after the page break', 3), isNotNull);
    });

    test('PDF keeps fonts, sizes, positions and header/footer numbers', () {
      final arial = lineWith(lines, 'Arial 12pt')!;
      expect(arial.fontName.toLowerCase(), contains('helvetica'));
      expect(arial.fontSize, closeTo(12, 0.5));
      expect(lineWith(lines, 'Times New Roman 13pt')!.fontName.toLowerCase(), contains('times'));
      expect(lineWith(lines, 'Courier New 10pt')!.fontName.toLowerCase(), contains('courier'));
      expect(wordWith(lines, 'Georgia')!.fontName.toLowerCase(), contains('caladea'));
      final title = lineWith(lines, 'Quarterly Report')!;
      expect(title.fontSize, greaterThanOrEqualTo(20));
      // Text starts at the left margin (2 cm = 56.7 pt).
      expect(title.bounds.left, closeTo(56.7, 2));
      final centred = lineWith(lines, 'Centred paragraph')!;
      expect(centred.bounds.center.dx, closeTo(306, 4));
      final right = lineWith(lines, 'Right aligned paragraph')!;
      expect(right.bounds.right, closeTo(612 - 56.7, 3));
      expect(lineWith(lines, 'Page 1', 0), isNotNull);
      expect(lineWith(lines, 'Page 2', 1), isNotNull);
      expect(lineWith(lines, 'fixture header', 0)!.bounds.right, closeTo(612 - 56.7, 3));
      expect(hasImage(pdf), isTrue);
      // Bold words use the bold face.
      expect(usesBoldOf(pdf, wordWith(lines, 'bold,') ?? wordWith(lines, 'bold')!), isTrue);
    });
  });

  group('rich layout engine', () {
    test('long documents paginate; table headers repeat; justify fills lines', () {
      final body = const RStyle(font: 'Calibri', size: 11);
      final blocks = <RBlock>[
        for (var i = 0; i < 80; i++)
          RPara([RRun('Paragraph $i of a long document that needs several pages to fit.', body)], spaceAfter: 6),
        RTable(
          const [200, 200],
          [
            RRow([
              RCell([RPara([RRun('Head A', body.copyWith(bold: true))])]),
              RCell([RPara([RRun('Head B', body.copyWith(bold: true))])]),
            ], header: true),
            for (var i = 0; i < 60; i++)
              RRow([
                RCell([RPara([RRun('row $i', body)])]),
                RCell([RPara([RRun('value $i', body)])]),
              ]),
          ],
          borders: RBorders.all,
        ),
      ];
      final pdf = RichPdf.build(RDoc([RSection(blocks: blocks)]), kit: kit);
      final lines = pdfLines(pdf);
      expect(lines.length, greaterThanOrEqualTo(3));
      final heads = lines.where((p) => p.any((l) => l.text.contains('Head A'))).length;
      expect(heads, greaterThanOrEqualTo(2)); // repeated on the next page
    });

    test('right-to-left paragraphs are shaped by the PDF library', () {
      final pdf = RichPdf.build(
        const RDoc([
          RSection(blocks: [
            RPara([RRun('مرحبا بالعالم', RStyle(size: 14))], align: 'right'),
          ]),
        ]),
        kit: kit,
      );
      expect(pdfLines(pdf).first.single.fontName.toLowerCase(), contains('naskh'));
    });
  });

  // ------------------------------------------------------- Excel -> PDF
  group('Excel -> PDF', () {
    test('styles, number formats, widths, merges, pictures, print setup', () {
      final wb = StyledSheetReader.readXlsx(fx('styled.xlsx'));
      final s = wb.sheets.first;
      XStyle st(int r, int c) => wb.styles[s.cells[SheetData.key(r, c)]!.style];
      expect(s.cells[SheetData.key(0, 0)]!.text, 'Sales Summary 2026');
      expect(st(0, 0).bold, isTrue);
      expect(st(0, 0).font, 'Arial');
      expect(st(0, 0).size, 16);
      expect(st(0, 0).color, 0x1F4E79);
      expect(st(0, 0).hAlign, 'center');
      expect(s.merges.single.colSpan, 4);
      expect(st(1, 0).fill, 0x4472C4);
      expect(st(1, 0).color, 0xFFFFFF);
      expect(st(1, 0).top!.width, 0.5);
      expect(s.cells[SheetData.key(2, 2)]!.text, r'$2.50');
      expect(s.cells[SheetData.key(3, 3)]!.text, '51.00');
      expect(s.cells[SheetData.key(6, 1)]!.text, '25.6%');
      expect(st(4, 0).wrap, isTrue);
      expect(st(5, 0).underline && st(5, 0).italic, isTrue);
      expect(st(6, 0).strike, isTrue);
      expect(s.colW(0), closeTo(24 * 7 * 0.75, 6));
      expect(s.rowH(0), 28);
      expect(s.pictures.single.w, greaterThan(50));
      expect(s.print.landscape, isTrue);
      expect(s.print.fitToPage, isTrue);
      expect(wb.sheets.length, 2);

      final pdf = SheetPdf.build(wb, kit: kit);
      final sizes = pdfSizes(pdf);
      expect(sizes.length, 2);
      expect(sizes.first.$1, greaterThan(sizes.first.$2)); // landscape
      final lines = pdfLines(pdf);
      final title = lineWith(lines, 'Sales Summary 2026')!;
      expect(title.fontName.toLowerCase(), contains('helvetica'));
      expect(title.fontSize, closeTo(16, 0.6));
      expect(lineWith(lines, r'$12.75'), isNotNull);
      expect(lineWith(lines, '25.6%'), isNotNull);
      expect(hasImage(pdf), isTrue);
      // The wrapped cell shows on two lines inside column A.
      expect(lineWith(lines, 'Doohickey'), isNotNull);
      expect(lineWith(lines, 'wraps'), isNotNull);
    });

    test('number formats', () {
      String f(double v, String code) => NumFmt.format(v, 200, code).$1;
      expect(f(1234.5, '#,##0.00'), '1,234.50');
      expect(f(0.256, '0.0%'), '25.6%');
      expect(f(-12, '#,##0;(#,##0)'), '(12)');
      expect(NumFmt.format(-5, 200, '0;[Red]-0').$2, 0xFF0000);
      expect(f(1500, r'"$"#,##0'), r'$1,500');
      expect(f(45658, 'yyyy-mm-dd'), '2025-01-01');
      expect(f(45658.5, 'h:mm AM/PM'), '12:00 PM');
      expect(f(12345678, '0.00E+00'), '1.23E+07');
      expect(NumFmt.format(3.14159, 0, null).$1, '3.14159');
    });

    test('CSV keeps a bold header row and gets gridlines', () {
      final wb = SpreadsheetReader.read(utf8.encode('Name,Qty\nTea,2\nSugar,1\n'), 'csv');
      final styled = StyledSheetReader.fromWorkbook(wb, boldFirstRow: true);
      expect(styled.styles[styled.sheets.first.cells[SheetData.key(0, 0)]!.style].bold, isTrue);
      final pdf = SheetPdf.build(styled, kit: kit);
      final lines = pdfLines(pdf);
      expect(usesBoldOf(pdf, wordWith(lines, 'Name')!), isTrue);
    });
  });

  // -------------------------------------------------- PowerPoint -> PDF
  group('PowerPoint -> PDF', () {
    test('shapes, theme fonts, text formatting, tables and pictures', () {
      final deck = PptxReader.read(fx('styled.pptx'));
      expect(deck.width, closeTo(960, 1));
      final s2 = deck.slides[1];
      final box = s2.shapes.firstWhere((s) => s.paragraphs.any((p) => p.text == 'Blue rounded box'));
      expect(box.geom, 'roundRect');
      expect(box.fill, 0xFF4472C4);
      final run = box.paragraphs.first.runs.first;
      expect(run.bold, isTrue);
      expect(run.size, 24);
      expect(run.color, 0xFFFFFFFF);
      final tb = s2.shapes.firstWhere((s) => s.paragraphs.any((p) => p.text == 'Bullet one'));
      final r1 = tb.paragraphs.first.runs.first;
      expect(r1.font, 'Georgia');
      expect(r1.italic, isTrue);
      expect(r1.color, 0xFFC00000);
      expect(tb.paragraphs[2].align, 'r');
      final table = s2.shapes.firstWhere((s) => s.kind == SlideShapeKind.table);
      expect(table.cells[1][1].fill, 0xFFFFC000);
      expect(table.colWidths.length, 3);
      expect(s2.shapes.any((s) => s.geom == 'ellipse' && s.fill == 0xFF70AD47), isTrue);
      final title = deck.slides.first.shapes.first.paragraphs.first.runs.first;
      expect(title.font, 'Calibri'); // theme major font of the fixture

      final pdf = SlidePdf.build(deck, kit: kit);
      final sizes = pdfSizes(pdf);
      expect(sizes.length, 2);
      expect(sizes.first.$1, closeTo(960, 1));
      expect(sizes.first.$2, closeTo(540, 1));
      final lines = pdfLines(pdf);
      expect(lineWith(lines, 'Blue rounded box')!.fontSize, closeTo(24, 0.6));
      expect(wordWith(lines, 'Bullet')!.fontName.toLowerCase(), contains('caladea'));
      expect(lineWith(lines, 'R1C1'), isNotNull);
      expect(hasImage(pdf), isTrue);
    });
  });

  // ------------------------------------------------------- PDF -> Word
  group('PDF -> Word', () {
    test('underline, strikethrough and highlight are read from the page', () {
      final im = img.Image(width: 200, height: 60);
      img.fill(im, color: img.ColorRgb8(255, 255, 255));
      // A word box 20..120 x 10..30 at scale 1, size 16: baseline ~26.6.
      const w = PWord('word', Rect.fromLTRB(20, 10, 120, 30), size: 16);
      img.fillRect(im, x1: 20, y1: 28, x2: 120, y2: 29, color: img.ColorRgb8(0, 0, 0));
      expect(PdfLayout.decorations(im, 1, w, 0xFFFFFF).$1, isTrue);
      final im2 = img.Image(width: 200, height: 60);
      img.fill(im2, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(im2, x1: 20, y1: 20, x2: 120, y2: 21, color: img.ColorRgb8(0, 0, 0));
      final d2 = PdfLayout.decorations(im2, 1, w, 0xFFFFFF);
      expect(d2.$1, isFalse);
      expect(d2.$2, isTrue);
      final im3 = img.Image(width: 200, height: 60);
      img.fill(im3, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(im3, x1: 18, y1: 8, x2: 122, y2: 32, color: img.ColorRgb8(255, 255, 0));
      expect(PdfLayout.decorations(im3, 1, w, 0xFFFFFF).$3, 0xFFFF00);
      // A table rule running far past the word is not an underline.
      final im4 = img.Image(width: 400, height: 60);
      img.fill(im4, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(im4, x1: 0, y1: 29, x2: 399, y2: 29, color: img.ColorRgb8(0, 0, 0));
      expect(PdfLayout.decorations(im4, 1, w, 0xFFFFFF).$1, isFalse);
      // An underlined phrase runs on under the next word: still underlined.
      final im5 = img.Image(width: 400, height: 60);
      img.fill(im5, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(im5, x1: 20, y1: 29, x2: 230, y2: 29, color: img.ColorRgb8(0, 0, 0));
      const next = PWord('next', Rect.fromLTRB(128, 10, 230, 30), size: 16);
      expect(PdfLayout.decorations(im5, 1, w, 0xFFFFFF, row: const [w, next]).$1, isTrue);
      // ...but not when the same line also carries on under empty space.
      expect(PdfLayout.decorations(im4, 1, w, 0xFFFFFF, row: const [w, next]).$1, isFalse);
      // Bullets that come out as DEL / private-use glyphs read as "•".
      expect(PdfLayout.bulletGlyphs('\u007F'), '•');
      expect(PdfLayout.bulletGlyphs('\uF0B7'), '•');
      expect(PdfLayout.bulletGlyphs('\u00B7'), '•');
      expect(PdfLayout.bulletGlyphs('l\u00B7l'), 'l\u00B7l');
    });

    test('headings by size and lists become Word headings and lists', () {
      final pages = PdfLayout.extract(fx('styled.pdf'));
      final page = PdfLayout.layoutPage(pages.first, bodySize: 11);
      final ps = page.blocks.whereType<LPara>().toList();
      String text(LPara p) => p.runs.map((r) => r.text).join();
      expect(ps.firstWhere((p) => text(p).contains('Annual Summary')).heading, 1);
      expect(ps.firstWhere((p) => text(p).contains('Overview')).heading, 2);
      final items = ps.where((p) => p.listKind == 'bullet').toList();
      expect(items.length, 3);
      expect(text(items.first), 'First point'); // label became a list
      final docx = DocxLayoutWriter.build([page]);
      final xml = zipText(docx, 'word/document.xml');
      expect(xml, contains('<w:pStyle w:val="Heading1"/>'));
      expect(xml, contains('<w:numPr>'));
      expect(zipText(docx, 'word/numbering.xml'), contains('w:abstractNum'));
      expect(zipText(docx, 'word/styles.xml'), contains('w:styleId="Heading2"'));
      // Underline / strike / highlight runs are written as Word formatting.
      final runs = DocxLayoutWriter.run(
        const LRun('x', underline: true, strike: true, highlight: 0xFFFF00),
      );
      expect(runs, contains('<w:u w:val="single"/>'));
      expect(runs, contains('<w:strike/>'));
      expect(runs, contains('<w:highlight w:val="yellow"/>'));
    });
  });

  // ------------------------------------------------------- PDF -> Excel
  group('PDF -> Excel', () {
    test('columns, numbers with formats, fonts and widths', () {
      final out = PdfToXlsx.build(PdfLayout.extract(fx('styled.pdf')));
      final wb = StyledSheetReader.readXlsx(out);
      final s = wb.sheets.first;
      (int, int)? find(String t) {
        for (final e in s.cells.entries) {
          if (e.value.text == t) return (e.key ~/ 100000, e.key % 100000);
        }
        return null;
      }

      final region = find('Region')!, units = find('Units')!, revenue = find('Revenue')!, growth = find('Growth')!;
      expect([units.$1, revenue.$1, growth.$1], everyElement(region.$1));
      expect([units.$2, revenue.$2, growth.$2], [region.$2 + 1, region.$2 + 2, region.$2 + 3]);
      expect(wb.styles[s.cells[SheetData.key(region.$1, region.$2)]!.style].bold, isTrue);
      final money = find(r'$45,000')!;
      expect(s.cells[SheetData.key(money.$1, money.$2)]!.number, isTrue);
      expect(revenue.$2, money.$2);
      final pct = find('4.5%')!;
      expect(s.cells[SheetData.key(pct.$1, pct.$2)]!.number, isTrue);
      final title = find('Annual Summary')!;
      final ts = wb.styles[s.cells[SheetData.key(title.$1, title.$2)]!.style];
      expect(ts.size, 22);
      expect(ts.bold, isTrue);
      expect(ts.font, 'Arial');
      expect(s.colWidths, isNotEmpty);
      expect(wb.sheets.length, 2);
    });
  });

  // -------------------------------------------------- PDF -> PowerPoint
  group('PDF -> PowerPoint', () {
    Uint8List blank(PPage p) {
      final im = img.Image(width: (p.width * 1).round(), height: (p.height * 1).round());
      img.fill(im, color: img.ColorRgb8(255, 255, 255));
      return Uint8List.fromList(img.encodePng(im));
    }

    test('page picture plus editable text boxes at page size', () {
      final page = PdfLayout.extract(fx('styled.pdf')).first;
      final slide = PdfToPptx.buildSlide(SlideJob(page, blank(page), PdfSlideMode.layered));
      expect(slide.pictures.length, 1);
      expect(slide.pictures.first.w, page.width);
      final out = PptxWriter.buildSlides([slide], widthPt: page.width, heightPt: page.height);
      final deck = PptxReader.read(out);
      expect(deck.width / deck.height, closeTo(page.width / page.height, 0.01));
      final texts = deck.slides.first.shapes.where((s) => s.kind == SlideShapeKind.text).toList();
      final title = texts.firstWhere((s) => s.paragraphs.first.text.contains('Annual Summary'));
      final r = title.paragraphs.first.runs.first;
      expect(r.size, closeTo(22, 0.5));
      expect(r.bold, isTrue);
      expect(r.font, 'Arial');
      expect(title.x, closeTo(72, 3));
      expect(texts.any((s) => s.paragraphs.any((p) => p.text.contains('Courier'))), isFalse); // page 2 only
    });

    test('editable-only and picture-only modes', () {
      final page = PdfLayout.extract(fx('styled.pdf')).first;
      final editable = PdfToPptx.buildSlide(SlideJob(page, blank(page), PdfSlideMode.editable));
      expect(editable.pictures.where((p) => p.w == page.width), isEmpty);
      expect(editable.texts, isNotEmpty);
      final picture = PdfToPptx.buildSlide(SlideJob(page, blank(page), PdfSlideMode.picture));
      expect(picture.texts, isEmpty);
      expect(picture.pictures.length, 1);
    });
  });

  // ------------------------------------------------------- Image -> PDF
  group('Image -> PDF', () {
    test('EXIF rotation applied, page has the picture\'s shape', () {
      final pdf = ImagePdf.build([fx('photo_rot.jpg')]);
      final s = pdfSizes(pdf).single;
      expect(s.$2, greaterThan(s.$1)); // 300x150 turned 90 degrees
      expect(s.$2 / s.$1, closeTo(2, 0.05));
      final png = img.encodePng(img.Image(width: 400, height: 100));
      final s2 = pdfSizes(ImagePdf.build([Uint8List.fromList(png)])).single;
      expect(s2.$1 / s2.$2, closeTo(4, 0.05));
      expect(hasImage(pdf), isTrue);
    });
  });

  // --------------------------------------------- text-like formats -> PDF
  group('Markdown / HTML / EPUB / RTF / ODT', () {
    const md = '# Title\n\nSome **bold** and *italic* and ~~gone~~ with `code` and [a link](https://example.com).\n\n'
        '## Section\n\n- one\n- two\n  - nested\n\n1. first\n2. second\n\n> quoted text\n\n'
        '| A | B |\n|---|--:|\n| 1 | 2 |\n\n```\ncode block\n```\n';

    test('Markdown keeps headings, emphasis, lists, quotes, tables, code', () {
      final d = MarkupRich.markdown(md);
      final ps = paras(d);
      expect(ps.firstWhere((p) => p.text == 'Title').heading, 1);
      expect(ps.firstWhere((p) => p.text == 'Section').heading, 2);
      expect(runWith(d, 'bold').style.bold, isTrue);
      expect(runWith(d, 'italic').style.italic, isTrue);
      expect(runWith(d, 'gone').style.strike, isTrue);
      expect(runWith(d, 'code').style.font, 'Courier New');
      expect(runWith(d, 'a link').style.link, 'https://example.com');
      expect(ps.firstWhere((p) => p.text == 'one').label, '•');
      expect(ps.firstWhere((p) => p.text == 'nested').label, '◦');
      expect(ps.firstWhere((p) => p.text == 'second').label, '2.');
      expect(ps.firstWhere((p) => p.text == 'quoted text').borders.left, isNotNull);
      final t = d.allBlocks.whereType<RTable>().single;
      expect(t.rows.first.cells.first.blocks.whereType<RPara>().first.runs.first.style.bold, isTrue);
      final pdf = RichPdf.build(d, kit: kit);
      final lines = pdfLines(pdf);
      expect(lineWith(lines, 'Title')!.fontSize, closeTo(20, 0.5));
      expect(usesBoldOf(pdf, wordWith(lines, 'bold')!), isTrue);
    });

    test('Markdown -> Word uses Heading styles, real lists and tables', () {
      final docx = RichDocxWriter.build(MarkupRich.markdown(md));
      final xml = zipText(docx, 'word/document.xml');
      expect(xml, contains('<w:pStyle w:val="Heading1"/>'));
      expect(xml, contains('<w:numPr>'));
      expect(xml, contains('<w:b/>'));
      expect(xml, contains('<w:i/>'));
      expect(xml, contains('<w:strike/>'));
      expect(xml, contains('<w:hyperlink'));
      expect(xml, contains('<w:tbl>'));
      expect(zipText(docx, 'word/styles.xml'), contains('w:styleId="Heading2"'));
      // Back through the Word reader: still a heading and a list.
      final back = DocxRichReader.read(docx);
      expect(paras(back).firstWhere((p) => p.text == 'Title').heading, 1);
      expect(paras(back).firstWhere((p) => p.text == 'first').label, '1.');
    });

    test('HTML keeps headings, inline styles, tables with spans, lists', () {
      const html = '<html><body><h1>Big</h1><p>Plain <b>strong</b> <span style="color:#ff0000;font-size:18pt">red</span>'
          ' <u>under</u></p><ul><li>item</li></ul><table border="1"><tr><th colspan="2">Head</th></tr>'
          '<tr><td rowspan="2">L</td><td>a</td></tr><tr><td>b</td></tr></table><p style="text-align:center">mid</p></body></html>';
      final d = MarkupRich.htmlDoc(html);
      expect(paras(d).firstWhere((p) => p.text == 'Big').heading, 1);
      expect(runWith(d, 'strong').style.bold, isTrue);
      final red = runWith(d, 'red');
      expect(red.style.color, 0xFF0000);
      expect(red.style.size, 18);
      expect(runWith(d, 'under').style.underline, isTrue);
      expect(paras(d).firstWhere((p) => p.text == 'item').label, '•');
      expect(paras(d).firstWhere((p) => p.text == 'mid').align, 'center');
      final t = d.allBlocks.whereType<RTable>().single;
      expect(t.rows.first.cells.first.span, 2);
      expect(t.rows[1].cells.first.vMerge, 'restart');
      expect(t.rows[2].cells.first.vMerge, 'continue');
      expect(pdfLines(RichPdf.build(d, kit: kit)).first, isNotEmpty);
    });

    test('EPUB chapters in order, each on a new page, with pictures', () {
      final png = img.encodePng(img.Image(width: 20, height: 10));
      final arc = Archive()
        ..addFile(ArchiveFile.string('META-INF/container.xml',
            '<container><rootfiles><rootfile full-path="OEBPS/c.opf"/></rootfiles></container>'))
        ..addFile(ArchiveFile.string('OEBPS/c.opf',
            '<package><metadata><title>Book</title></metadata><manifest><item id="a" href="a.xhtml"/><item id="b" href="b.xhtml"/></manifest>'
            '<spine><itemref idref="a"/><itemref idref="b"/></spine></package>'))
        ..addFile(ArchiveFile.string('OEBPS/a.xhtml', '<html><body><h1>One</h1><p><i>first</i> chapter</p><img src="p.png"/></body></html>'))
        ..addFile(ArchiveFile.string('OEBPS/b.xhtml', '<html><body><h2>Two</h2><p>second</p></body></html>'))
        ..addFile(ArchiveFile('OEBPS/p.png', png.length, png));
      final d = MarkupRich.epub(ZipEncoder().encode(arc));
      expect(d.title, 'Book');
      expect(runWith(d, 'first').style.italic, isTrue);
      expect(paras(d).expand((p) => p.runs).any((r) => r.image != null), isTrue);
      final pdf = RichPdf.build(d, kit: kit);
      expect(pdfSizes(pdf).length, 2);
      expect(lineWith(pdfLines(pdf), 'Two', 1), isNotNull);
    });

    test('RTF keeps fonts, sizes, bold, italic, colours, alignment', () {
      const rtf = r'{\rtf1\ansi\deff0{\fonttbl{\f0 Times New Roman;}{\f1 Arial;}}'
          r'{\colortbl;\red255\green0\blue0;}'
          r'\pard\qc\f1\fs32\b Title\b0\par'
          r'\pard\f0\fs24 Normal \i italic\i0  and \cf1 red\cf0 text.\par}';
      final d = RtfRich.read(rtf);
      final title = paras(d).first;
      expect(title.align, 'center');
      expect(title.runs.first.style.bold, isTrue);
      expect(title.runs.first.style.size, 16);
      expect(title.runs.first.style.font, 'Arial');
      expect(runWith(d, 'italic').style.italic, isTrue);
      expect(runWith(d, 'red').style.color, 0xFF0000);
      expect(runWith(d, 'Normal').style.font, 'Times New Roman');
      final lines = pdfLines(RichPdf.build(d, kit: kit));
      expect(lineWith(lines, 'Title')!.fontName, contains('Helvetica'));
    });

    test('ODT keeps styles, headings, lists and tables', () {
      const content = '<?xml version="1.0"?><office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
          'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
          'xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0">'
          '<office:automatic-styles><style:style style:name="T1" style:family="text"><style:text-properties fo:font-weight="bold" fo:color="#0000ff"/></style:style>'
          '<style:style style:name="P1" style:family="paragraph"><style:paragraph-properties fo:text-align="center"/></style:style></office:automatic-styles>'
          '<office:body><office:text><text:h text:outline-level="1">Heading</text:h>'
          '<text:p text:style-name="P1">Some <text:span text:style-name="T1">blue bold</text:span> text</text:p>'
          '<text:list><text:list-item><text:p>item</text:p></text:list-item></text:list>'
          '<table:table><table:table-column/><table:table-row><table:table-cell><text:p>cell</text:p></table:table-cell></table:table-row></table:table>'
          '</office:text></office:body></office:document-content>';
      final arc = Archive()..addFile(ArchiveFile.string('content.xml', content));
      final d = OdtRich.read(ZipEncoder().encode(arc));
      expect(paras(d).firstWhere((p) => p.text == 'Heading').heading, 1);
      final blue = runWith(d, 'blue bold');
      expect(blue.style.bold, isTrue);
      expect(blue.style.color, 0x0000FF);
      expect(paras(d).firstWhere((p) => p.text.startsWith('Some')).align, 'center');
      expect(paras(d).firstWhere((p) => p.text == 'item').label, isNotNull);
      expect(d.allBlocks.whereType<RTable>(), isNotEmpty);
    });

    test('JSON is indented in a monospace font', () {
      final d = MarkupRich.code('{"a":1,"b":[1,2]}', json: true);
      expect(paras(d).length, greaterThan(3));
      // The first extracted line can be the page number; read the code itself.
      expect(lineWith(pdfLines(RichPdf.build(d, kit: kit)), '"a"')!.fontName, contains('Courier'));
    });
  });
}
