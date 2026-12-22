// v1.0.15: conversions that used to lose formatting now keep it.
//  - PDF -> Excel: text colours, cell shading, table borders and pictures
//    read from the rendered page (plus everything v1.0.14 kept).
//  - ODS -> PDF and ODP -> PDF: real tables and slides (were plain text).
//  - ODT / RTF / HTML / EPUB -> Word: a formatted .docx (new targets).
// Samples are generated here (OpenDocument / RTF / HTML) or come from
// test/fixtures/v1014 (made by tool/make_v1014_fixtures.py).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:docu_ai/app/services/convert/pdf_layout.dart';
import 'package:docu_ai/app/services/convert/pdf_to_xlsx.dart';
import 'package:docu_ai/app/services/convert/rich/doc_fonts.dart';
import 'package:docu_ai/app/services/convert/rich/markup_rich.dart';
import 'package:docu_ai/app/services/convert/rich/sheet_pdf.dart';
import 'package:docu_ai/app/services/convert/rich/slide_pdf.dart';
import 'package:docu_ai/app/services/converter_service.dart';
import 'package:docu_ai/app/services/file_manager_service.dart';
import 'package:docu_ai/app/services/office/docx_rich_reader.dart';
import 'package:docu_ai/app/services/office/odf_present.dart';
import 'package:docu_ai/app/services/office/odt_rtf_rich.dart';
import 'package:docu_ai/app/services/office/rich_docx_writer.dart';
import 'package:docu_ai/app/services/office/sheet_model.dart';
import 'package:docu_ai/app/services/office/slide_model.dart';
import 'package:docu_ai/app/services/office/styled_sheet.dart';
import 'package:docu_ai/app/services/office/xlsx_writer.dart';
import 'package:flutter/material.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'support/harness.dart';

Uint8List fx(String name) =>
    File('test/fixtures/v1014/$name').readAsBytesSync();

final kit = DocFontKit.fromProject();

String zipText(Uint8List zip, String name) {
  final f = ZipDecoder().decodeBytes(zip).findFile(name);
  return f == null ? '' : utf8.decode(f.content as List<int>);
}

List<String> zipNames(Uint8List zip) =>
    ZipDecoder().decodeBytes(zip).files.map((f) => f.name).toList();

Uint8List zipOf(Map<String, Object> files) {
  final arc = Archive();
  files.forEach((name, v) {
    final data = v is String ? utf8.encode(v) : v as List<int>;
    arc.addFile(ArchiveFile(name, data.length, data));
  });
  return Uint8List.fromList(ZipEncoder().encode(arc));
}

List<TextLine> pdfLines(Uint8List bytes, [int page = 0]) {
  final doc = PdfDocument(inputBytes: bytes);
  final out = PdfTextExtractor(
    doc,
  ).extractTextLines(startPageIndex: page, endPageIndex: page);
  doc.dispose();
  return out;
}

int pdfPages(Uint8List bytes) {
  final doc = PdfDocument(inputBytes: bytes);
  final n = doc.pages.count;
  doc.dispose();
  return n;
}

List<String> pdfBaseFonts(Uint8List pdf) {
  final s = latin1.decode(pdf, allowInvalid: true);
  return {
    for (final m in RegExp(r'/BaseFont\s*/([^\s/<>\[\]()]+)').allMatches(s))
      m.group(1)!.replaceFirst(RegExp(r'^[A-Z]{6}\+'), ''),
  }.toList();
}

bool hasImage(Uint8List pdf) => RegExp(
  r'/Subtype\s*/Image',
).hasMatch(latin1.decode(pdf, allowInvalid: true));

bool near(int? c, int want, [int tol = 24]) {
  if (c == null) return false;
  for (final sh in [16, 8, 0]) {
    if ((((c >> sh) & 255) - ((want >> sh) & 255)).abs() > tol) return false;
  }
  return true;
}

const _odfNs =
    'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
    'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
    'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
    'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
    'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" '
    'xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" '
    'xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" '
    'xmlns:xlink="http://www.w3.org/1999/xlink" '
    'xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0"';

Uint8List pngBlock(int w, int h, int rgb) {
  final im = img.Image(width: w, height: h);
  img.fill(
    im,
    color: img.ColorRgb8((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255),
  );
  return Uint8List.fromList(img.encodePng(im));
}

Uint8List sampleOds() => zipOf({
  'mimetype': 'application/vnd.oasis.opendocument.spreadsheet',
  'content.xml':
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<office:document-content $_odfNs><office:automatic-styles>'
      '<style:style style:name="co1" style:family="table-column"><style:table-column-properties style:column-width="3cm"/></style:style>'
      '<style:style style:name="ce1" style:family="table-cell"><style:text-properties fo:font-weight="bold"/></style:style>'
      '</office:automatic-styles><office:body><office:spreadsheet>'
      '<table:table table:name="Budget">'
      '<table:table-column table:style-name="co1" table:number-columns-repeated="3"/>'
      '<table:table-row><table:table-cell table:style-name="ce1" table:number-columns-spanned="3"><text:p>Quarterly budget</text:p></table:table-cell>'
      '<table:covered-table-cell table:number-columns-repeated="2"/></table:table-row>'
      '<table:table-row><table:table-cell table:style-name="ce1"><text:p>Item</text:p></table:table-cell>'
      '<table:table-cell table:style-name="ce1"><text:p>Q1</text:p></table:table-cell>'
      '<table:table-cell table:style-name="ce1"><text:p>Q2</text:p></table:table-cell></table:table-row>'
      '<table:table-row><table:table-cell><text:p>Rent</text:p></table:table-cell>'
      '<table:table-cell office:value-type="float" office:value="1200"><text:p>1,200</text:p></table:table-cell>'
      '<table:table-cell office:value-type="float" office:value="1250"><text:p>1,250</text:p></table:table-cell></table:table-row>'
      '<table:table-row table:number-rows-repeated="2"><table:table-cell table:number-columns-repeated="3"/></table:table-row>'
      '<table:table-row><table:table-cell><text:p>Total<text:s/>due</text:p></table:table-cell></table:table-row>'
      '<table:table-row table:number-rows-repeated="1048000"><table:table-cell table:number-columns-repeated="1024"/></table:table-row>'
      '</table:table></office:spreadsheet></office:body></office:document-content>',
});

Uint8List sampleOdp() => zipOf({
  'mimetype': 'application/vnd.oasis.opendocument.presentation',
  'styles.xml':
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<office:document-styles $_odfNs><office:automatic-styles>'
      '<style:page-layout style:name="PM1"><style:page-layout-properties fo:page-width="28cm" fo:page-height="15.75cm"/></style:page-layout>'
      '</office:automatic-styles><office:master-styles><style:master-page style:name="Default" style:page-layout-name="PM1"/></office:master-styles>'
      '</office:document-styles>',
  'content.xml':
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<office:document-content $_odfNs><office:automatic-styles>'
      '<style:style style:name="dp1" style:family="drawing-page"><style:drawing-page-properties draw:fill="solid" draw:fill-color="#FFF2CC"/></style:style>'
      '<style:style style:name="gr1" style:family="graphic"><style:graphic-properties draw:fill="solid" draw:fill-color="#4472C4" draw:stroke="none" draw:textarea-vertical-align="middle"/></style:style>'
      '<style:style style:name="P1" style:family="paragraph"><style:paragraph-properties fo:text-align="center"/><style:text-properties fo:font-size="40pt" fo:font-weight="bold" fo:color="#C00000" style:font-name="Liberation Serif"/></style:style>'
      '<style:style style:name="T1" style:family="text"><style:text-properties fo:font-style="italic" style:text-underline-style="solid" fo:font-size="20pt"/></style:style>'
      '</office:automatic-styles><office:body><office:presentation>'
      '<draw:page draw:name="page1" draw:style-name="dp1" draw:master-page-name="Default">'
      '<draw:frame svg:x="2cm" svg:y="1cm" svg:width="24cm" svg:height="3cm" presentation:class="title"><draw:text-box><text:p text:style-name="P1">Roadmap 2027</text:p></draw:text-box></draw:frame>'
      '<draw:frame svg:x="2cm" svg:y="5cm" svg:width="12cm" svg:height="6cm"><draw:text-box>'
      '<text:list><text:list-item><text:p>Plain point <text:span text:style-name="T1">styled words</text:span></text:p></text:list-item>'
      '<text:list-item><text:p>Second point</text:p></text:list-item></text:list>'
      '</draw:text-box></draw:frame>'
      '<draw:custom-shape draw:style-name="gr1" svg:x="15cm" svg:y="5cm" svg:width="6cm" svg:height="3cm"><text:p>Blue box</text:p><draw:enhanced-geometry draw:type="rectangle"/></draw:custom-shape>'
      '<draw:frame svg:x="22cm" svg:y="5cm" svg:width="4cm" svg:height="4cm"><draw:image xlink:href="Pictures/p1.png"/></draw:frame>'
      '</draw:page>'
      '<draw:page draw:name="page2" draw:master-page-name="Default">'
      '<draw:frame svg:x="2cm" svg:y="2cm" svg:width="20cm" svg:height="4cm"><table:table>'
      '<table:table-row><table:table-cell><text:p>H1</text:p></table:table-cell><table:table-cell><text:p>H2</text:p></table:table-cell></table:table-row>'
      '<table:table-row><table:table-cell><text:p>a</text:p></table:table-cell><table:table-cell><text:p>b</text:p></table:table-cell></table:table-row>'
      '</table:table></draw:frame></draw:page>'
      '</office:presentation></office:body></office:document-content>',
  'Pictures/p1.png': pngBlock(40, 40, 0x00A050),
});

Uint8List sampleOdt() => zipOf({
  'mimetype': 'application/vnd.oasis.opendocument.text',
  'styles.xml':
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<office:document-styles $_odfNs><office:styles>'
      '<style:style style:name="Heading_20_1" style:display-name="Heading 1" style:family="paragraph"><style:text-properties fo:font-size="18pt" fo:font-weight="bold"/></style:style>'
      '</office:styles></office:document-styles>',
  'content.xml':
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<office:document-content $_odfNs><office:automatic-styles>'
      '<style:style style:name="T1" style:family="text"><style:text-properties fo:font-weight="bold" fo:color="#1F4E79"/></style:style>'
      '<style:style style:name="T2" style:family="text"><style:text-properties fo:font-style="italic" style:text-underline-style="solid" fo:font-size="14pt"/></style:style>'
      '</office:automatic-styles><office:body><office:text>'
      '<text:h text:style-name="Heading_20_1" text:outline-level="1">Project brief</text:h>'
      '<text:p>Normal <text:span text:style-name="T1">blue bold</text:span> and <text:span text:style-name="T2">italic underlined</text:span>.</text:p>'
      '<table:table><table:table-column table:number-columns-repeated="2"/>'
      '<table:table-row><table:table-cell><text:p>Cell A</text:p></table:table-cell><table:table-cell><text:p>Cell B</text:p></table:table-cell></table:table-row>'
      '</table:table>'
      '<text:p><draw:frame svg:width="2cm" svg:height="2cm"><draw:image xlink:href="Pictures/p.png"/></draw:frame></text:p>'
      '</office:text></office:body></office:document-content>',
  'Pictures/p.png': pngBlock(20, 20, 0xFF8800),
});

void main() {
  // ------------------------------------------------------- PDF -> Excel
  group('PDF -> Excel keeps colours, shading, borders and pictures', () {
    test('styled build from the rendered page', () {
      final page = PdfLayout.extract(fx('styled.pdf')).first;
      const scale = 2.0;
      final im = img.Image(
        width: (page.width * scale).round(),
        height: (page.height * scale).round(),
      );
      img.fill(im, color: img.ColorRgb8(255, 255, 255));
      void rect(double l, double t, double r, double b, int rgb) =>
          img.fillRect(
            im,
            x1: (l * scale).round(),
            y1: (t * scale).round(),
            x2: (r * scale).round(),
            y2: (b * scale).round(),
            color: img.ColorRgb8(
              (rgb >> 16) & 255,
              (rgb >> 8) & 255,
              rgb & 255,
            ),
          );
      void glyphs(PWord w, int rgb) {
        // Vertical strokes inside the word box, like rendered letters.
        for (var x = w.r.left + 1; x < w.r.right - 1; x += 2.5) {
          rect(
            x,
            w.r.top + w.r.height * 0.25,
            x + 0.8,
            w.r.bottom - w.r.height * 0.2,
            rgb,
          );
        }
      }

      final region = page.words.firstWhere((w) => w.text == 'Region');
      final header =
          page.words
              .where((w) => (w.r.center.dy - region.r.center.dy).abs() < 3)
              .toList();
      final money = page.words.firstWhere((w) => w.text.contains('45,000'));
      final top = header.map((w) => w.r.top).reduce((a, b) => a < b ? a : b);
      final bottom = header
          .map((w) => w.r.bottom)
          .reduce((a, b) => a > b ? a : b);
      // Shaded header row with a rule under it, black header text.
      rect(0, top - 3, page.width, bottom + 3, 0xDDEBF7);
      rect(0, bottom + 2, page.width, bottom + 3, 0x000000);
      for (final w in header) {
        glyphs(w, 0x000000);
      }
      for (final w in page.words.where(
        (w) => w != money && !header.contains(w),
      )) {
        glyphs(w, 0x000000);
      }
      glyphs(money, 0xE00000); // red figure
      // A picture under the text.
      final lowest = page.words
          .map((w) => w.r.bottom)
          .reduce((a, b) => a > b ? a : b);
      final picTop = lowest + 30;
      expect(
        picTop + 80,
        lessThan(page.height),
        reason: 'room for the picture',
      );
      for (var i = 0; i < 6; i++) {
        rect(
          100 + i * 20,
          picTop,
          120 + i * 20,
          picTop + 80,
          0x2060A0 + i * 0x101010,
        );
      }
      final png = Uint8List.fromList(img.encodePng(im));

      final out = PdfToXlsx.buildStyled(([page], [png]));
      final wb = StyledSheetReader.readXlsx(out);
      final s = wb.sheets.single;
      XStyle styleOf(bool Function(String) match) {
        final e = s.cells.entries.firstWhere((e) => match(e.value.text));
        return wb.styles[e.value.style];
      }

      // v1.0.14 still holds: header bold, money a number.
      expect(styleOf((t) => t == 'Region').bold, isTrue);
      final moneyCell = s.cells.values.firstWhere(
        (c) => c.text.contains('45,000') || c.text == '45000',
      );
      expect(moneyCell.number, isTrue);
      // Colour of the red figure, header fill, header border.
      expect(
        near(wb.styles[moneyCell.style].color, 0xE00000, 40),
        isTrue,
        reason: 'colour ${wb.styles[moneyCell.style].color?.toRadixString(16)}',
      );
      final hs = styleOf((t) => t == 'Region');
      expect(
        near(hs.fill, 0xDDEBF7, 20),
        isTrue,
        reason: 'fill ${hs.fill?.toRadixString(16)}',
      );
      expect(
        hs.bottom != null || hs.top != null,
        isTrue,
        reason: 'ruled header row has borders',
      );
      // Body text that is black stays automatic (no colour written).
      expect(styleOf((t) => t == 'Units').color, isNull);
      // The picture is on the sheet, about its size.
      expect(s.pictures.length, 1);
      expect(s.pictures.single.w, closeTo(120, 12));
      expect(s.pictures.single.h, closeTo(80, 12));
      expect(
        zipNames(out).any((n) => n.startsWith('xl/media/image1.')),
        isTrue,
      );
      expect(zipText(out, '[Content_Types].xml'), contains('drawing+xml'));
    });

    test('without a rendered page the v1.0.14 workbook is unchanged', () {
      final pages = PdfLayout.extract(fx('styled.pdf'));
      final a = StyledSheetReader.readXlsx(PdfToXlsx.build(pages));
      final b = StyledSheetReader.readXlsx(
        PdfToXlsx.buildStyled((pages, const [])),
      );
      expect(b.sheets.length, a.sheets.length);
      expect(b.sheets.first.cells.length, a.sheets.first.cells.length);
      expect(b.sheets.first.pictures, isEmpty);
      // A damaged picture is ignored, not fatal.
      final c = PdfToXlsx.buildStyled((
        pages.take(1).toList(),
        [
          Uint8List.fromList([1, 2, 3]),
        ],
      ));
      expect(StyledSheetReader.readXlsx(c).sheets.single.cells, isNotEmpty);
    });

    test('XlsxWriter places pictures readable by Excel readers', () {
      final out = XlsxWriter.build([
        XSheet(
          'Pics',
          const [
            [XCell.text('Logo')],
          ],
          images: [
            XImage(
              pngBlock(30, 20, 0x336699),
              row: 1,
              col: 1,
              widthPt: 60,
              heightPt: 40,
            ),
          ],
        ),
        const XSheet('Plain', [
          [XCell.text('no pictures')],
        ]),
      ]);
      final wb = StyledSheetReader.readXlsx(out);
      expect(wb.sheets.first.pictures.single.w, closeTo(60, 1));
      expect(wb.sheets.last.pictures, isEmpty);
      expect(
        zipText(out, 'xl/worksheets/sheet1.xml'),
        contains('<drawing r:id="rIdDr1"/>'),
      );
      expect(
        zipText(out, 'xl/worksheets/sheet2.xml'),
        isNot(contains('<drawing')),
      );
    });
  });

  // --------------------------------------------------- OpenDocument -> PDF
  group('ODS -> PDF prints real tables', () {
    test('cells, merged title, bold header, widths and row gaps', () {
      final wb = OdsReader.read(sampleOds());
      final s = wb.sheets.single;
      expect(s.name, 'Budget');
      expect(s.cell(0, 0), 'Quarterly budget');
      expect(
        s.merges.any(
          (m) => m.firstRow == 0 && m.firstCol == 0 && m.lastCol == 2,
        ),
        isTrue,
      );
      expect(s.bold.contains(SheetData.key(1, 1)), isTrue);
      expect(s.bold.contains(SheetData.key(2, 0)), isFalse);
      expect(s.cell(2, 1), '1,200');
      expect(s.cell(5, 0), 'Total due'); // two empty rows kept as a gap
      expect(s.rowCount, 6); // a million repeated empty rows are not cells
      expect(s.colWidths[0], closeTo(3 / 2.54 * 96, 1));

      final styled = StyledSheetReader.fromWorkbook(
        wb,
        measure: (t, b) => t.length * 6.0,
      );
      final pdf = SheetPdf.build(styled, kit: kit, title: 'Budget');
      final text = pdfLines(pdf).map((l) => l.text).join('\n');
      expect(text, contains('Quarterly budget'));
      expect(text, contains('Rent'));
      expect(pdfBaseFonts(pdf).any((f) => f.contains('Bold')), isTrue);
    });
  });

  group('ODP -> PDF keeps the slides', () {
    test(
      'slide size, background, fonts, colours, shapes, pictures, tables',
      () {
        final deck = OdpReader.read(sampleOdp());
        expect(deck.width, closeTo(28 / 2.54 * 72, 0.5));
        expect(deck.height, closeTo(15.75 / 2.54 * 72, 0.5));
        expect(deck.slides.length, 2);
        final s1 = deck.slides.first;
        expect(s1.background, 0xFFFFF2CC);
        final title = s1.shapes.firstWhere(
          (s) => s.paragraphs.any((p) => p.text == 'Roadmap 2027'),
        );
        final tr = title.paragraphs.first.runs.first;
        expect(tr.size, 40);
        expect(tr.bold, isTrue);
        expect(tr.color, 0xFFC00000);
        expect(title.paragraphs.first.align, 'ctr');
        final list = s1.shapes.firstWhere(
          (s) => s.paragraphs.any((p) => p.text.startsWith('Plain point')),
        );
        expect(list.paragraphs.every((p) => p.bullet), isTrue);
        final styled = list.paragraphs.first.runs.firstWhere(
          (r) => r.text.contains('styled'),
        );
        expect(styled.italic && styled.underline, isTrue);
        expect(styled.size, 20);
        final box = s1.shapes.firstWhere((s) => s.kind == SlideShapeKind.shape);
        expect(box.fill, 0xFF4472C4);
        expect(box.anchor, 'ctr');
        expect(
          s1.shapes.where((s) => s.kind == SlideShapeKind.picture).length,
          1,
        );
        final table = deck.slides.last.shapes.single;
        expect(table.kind, SlideShapeKind.table);
        expect(table.cells.first.map((c) => c.text), ['H1', 'H2']);

        final pdf = SlidePdf.build(deck, kit: kit, title: 'Roadmap');
        expect(pdfPages(pdf), 2);
        final lines = pdfLines(pdf);
        final t = lines.firstWhere((l) => l.text.contains('Roadmap 2027'));
        expect(t.fontSize, closeTo(40, 1));
        expect(hasImage(pdf), isTrue);
        expect(pdfLines(pdf, 1).map((l) => l.text).join(' '), contains('H2'));
      },
    );

    test('a damaged file throws (the converter then uses the text layout)', () {
      expect(
        () => OdpReader.read(zipOf({'mimetype': 'x'})),
        throwsFormatException,
      );
      expect(
        () => OdsReader.read(Uint8List.fromList([1, 2, 3])),
        throwsA(anything),
      );
    });
  });

  // ------------------------------------------------- formats -> Word (new)
  group('ODT / RTF / HTML / EPUB -> Word keep formatting', () {
    test('ODT: heading, bold colour, italic underline, table, picture', () {
      final doc = OdtRich.read(sampleOdt(), title: 'brief');
      final out = RichDocxWriter.build(doc);
      final xml = zipText(out, 'word/document.xml');
      expect(xml, contains('Project brief'));
      expect(xml, contains('<w:b/>'));
      expect(xml, contains('w:val="1F4E79"'));
      expect(xml, contains('<w:i/>'));
      expect(xml, contains('<w:u w:val="single"/>'));
      expect(xml, contains('w:val="28"')); // 14 pt
      expect(xml, contains('<w:tbl>'));
      expect(xml, contains('Cell B'));
      expect(xml, contains('<w:drawing>'));
      expect(zipNames(out).any((n) => n.startsWith('word/media/')), isTrue);
      // Read back by the app's own Word reader.
      final back = DocxRichReader.read(out);
      expect(back.plainText, contains('italic underlined'));
    });

    test('RTF: bold, italic, colour and size survive', () {
      const rtf =
          r'{\rtf1\ansi{\fonttbl{\f0 Arial;}}{\colortbl;\red200\green0\blue0;}'
          r'\f0\fs24 Plain {\b Bold} {\i Italic} {\cf1 Red} {\fs40 Big}\par}';
      final out = RichDocxWriter.build(RtfRich.read(rtf, title: 'r'));
      final xml = zipText(out, 'word/document.xml');
      expect(xml, contains('<w:b/>'));
      expect(xml, contains('<w:i/>'));
      expect(xml, contains('w:val="C80000"'));
      expect(xml, contains('w:val="40"')); // 20 pt
    });

    test('HTML: headings, bold, lists, tables, colours', () {
      const html =
          '<html><body><h1>Title</h1><p>Some <b>bold</b> and '
          '<span style="color:#008000">green</span> text.</p>'
          '<ul><li>one</li><li>two</li></ul>'
          '<table border="1"><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>'
          '</body></html>';
      final out = RichDocxWriter.build(MarkupRich.htmlDoc(html, title: 'page'));
      final xml = zipText(out, 'word/document.xml');
      expect(xml, contains('<w:pStyle w:val="Heading1"/>'));
      expect(xml, contains('<w:b/>'));
      expect(xml, contains('w:val="008000"'));
      expect(xml, contains('<w:numPr>'));
      expect(xml, contains('<w:tbl>'));
    });

    test(
      'the converter offers Word for these formats and keeps the old targets',
      () {
        for (final e in [
          'odt',
          'rtf',
          'doc',
          'html',
          'htm',
          'epub',
          'json',
          'xml',
        ]) {
          final t = ConverterService.targetsFor(e);
          expect(
            t,
            containsAll([ConvTarget.pdf, ConvTarget.docx, ConvTarget.txt]),
            reason: e,
          );
        }
        // Unchanged elsewhere.
        expect(ConverterService.targetsFor('docx'), [
          ConvTarget.pdf,
          ConvTarget.txt,
        ]);
        expect(ConverterService.targetsFor('pdf'), [
          ConvTarget.docx,
          ConvTarget.xlsx,
          ConvTarget.pptx,
          ConvTarget.images,
          ConvTarget.txt,
        ]);
        expect(ConverterService.targetsFor('ods'), [
          ConvTarget.pdf,
          ConvTarget.txt,
        ]);
        expect(ConverterService.targetsFor('odp'), [
          ConvTarget.pdf,
          ConvTarget.txt,
        ]);
        expect(ConverterService.targetsFor('xlsx'), [
          ConvTarget.pdf,
          ConvTarget.csv,
        ]);
        expect(ConverterService.targetsFor('pptx'), [ConvTarget.pdf]);
        expect(ConverterService.limitsOf('odt', ConvTarget.docx), isNotNull);
        expect(
          ConverterService.limitsOf('pdf', ConvTarget.xlsx),
          contains('colours'),
        );
      },
    );
  });

  // ----------------------------------- through the converter service (app)
  testWidgets('the converter routes the new rich paths and saves files', (
    t,
  ) async {
    final h = Harness(t, 'convert-v1015');
    await h.boot(size: const Size(360, 800));
    final files = Get.find<FileManagerService>();
    final conv = Get.find<ConverterService>();
    Future<T> io<T>(Future<T> Function() f) async => (await t.runAsync(f)) as T;
    final ods = await io(() => files.addBytes(sampleOds(), 'Budget.ods'));
    final odp = await io(() => files.addBytes(sampleOdp(), 'Roadmap.odp'));
    final odt = await io(() => files.addBytes(sampleOdt(), 'Brief.odt'));
    final rtf = await io(
      () => files.addBytes(
        utf8.encode(r'{\rtf1\ansi {\b Bold} text\par}'),
        'Memo.rtf',
      ),
    );
    final html = await io(
      () => files.addBytes(
        utf8.encode('<h1>Hi</h1><p><b>bold</b></p>'),
        'Page.html',
      ),
    );
    final doc = await io(
      () => files.addBytes(
        File('test/fixtures/legacy.doc').readAsBytesSync(),
        'Old.doc',
      ),
    );

    final ra = await io(() => conv.convert(ods, ConvTarget.pdf));
    final pdfA = File(ra.docs.single.path).readAsBytesSync();
    // The table path sets the bold header in a bold face (text path did not).
    expect(pdfBaseFonts(pdfA).any((f) => f.contains('Bold')), isTrue);
    expect(ra.note, contains('merged cells'));

    final rb = await io(() => conv.convert(odp, ConvTarget.pdf));
    final pdfB = File(rb.docs.single.path).readAsBytesSync();
    expect(pdfPages(pdfB), 2);
    expect(hasImage(pdfB), isTrue);

    for (final (src, name) in [
      (odt, 'Brief.docx'),
      (rtf, 'Memo.docx'),
      (html, 'Page.docx'),
      (doc, 'Old.docx'),
    ]) {
      final r = await io(() => conv.convert(src, ConvTarget.docx));
      expect(r.docs.single.name, name);
      final xml = zipText(
        File(r.docs.single.path).readAsBytesSync(),
        'word/document.xml',
      );
      expect(xml, contains('<w:body>'), reason: name);
      if (name != 'Old.docx') expect(xml, contains('<w:b/>'), reason: name);
    }
    expect(h.errors, isEmpty);
    await h.tearDown();
  });
}
