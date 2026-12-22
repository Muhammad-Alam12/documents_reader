// v1.0.12: the .xlsx / .docx / .pptx writers, the bill model and the file
// conversions, checked by reading every output back with the app's own
// readers (spreadsheet grid, slide reader, PDF text) and the Syncfusion
// PDF parser.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart';
import 'package:docu_ai/app/services/bill/bill_model.dart';
import 'package:docu_ai/app/services/convert/convert_core.dart';
import 'package:docu_ai/app/services/office/docx_blocks.dart';
import 'package:docu_ai/app/services/office/docx_writer.dart';
import 'package:docu_ai/app/services/office/pptx_reader.dart';
import 'package:docu_ai/app/services/office/pptx_writer.dart';
import 'package:docu_ai/app/services/office/spreadsheet_reader.dart';
import 'package:docu_ai/app/services/office/xlsx_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

Uint8List fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

Uint8List textPdf(List<String> pages) {
  final doc = PdfDocument();
  for (final t in pages) {
    final page = doc.pages.add();
    page.graphics.drawString(
      t,
      PdfStandardFont(PdfFontFamily.helvetica, 12),
      bounds: const Rect.fromLTWH(0, 0, 500, 700),
    );
  }
  final out = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return out;
}

String pdfAllText(Uint8List bytes) => ConvertCore.pdfText(bytes).join('\n');

int pdfPages(Uint8List bytes) {
  final d = PdfDocument(inputBytes: bytes);
  final n = d.pages.count;
  d.dispose();
  return n;
}

void main() {
  group('XlsxWriter', () {
    test('round-trips through the spreadsheet reader', () {
      final bytes = XlsxWriter.build([
        const XSheet('Items', [
          [
            XCell.text('Name', bold: true),
            XCell.text('Qty', bold: true),
            XCell.text('Price', bold: true),
          ],
          [
            XCell.text('Tea & "milk" <hot>'),
            XCell.number(2),
            XCell.number(1.5),
          ],
          [
            XCell.text('Sugar'),
            XCell.number(1),
            XCell.number(3.25, money: true),
          ],
          [null, null, XCell.formula('SUM(C2:C3)', number: 4.75, bold: true)],
        ]),
        XSheet.fromText('Second / sheet?', [
          ['a', '0012', '1,250.50'],
        ]),
      ]);
      final wb = SpreadsheetReader.read(bytes, 'xlsx');
      expect(wb.sheets.length, 2);
      final s = wb.sheets.first;
      expect(s.name, 'Items');
      expect(s.cell(0, 0), 'Name');
      expect(s.bold, contains(0)); // header bold
      expect(s.cell(1, 0), 'Tea & "milk" <hot>');
      expect(s.cell(1, 1), '2');
      expect(s.cell(1, 2), '1.5');
      expect(s.cell(2, 2), '3.25');
      expect(s.cell(3, 2), '4.75'); // formula's cached value
      // Invalid sheet-name characters replaced.
      expect(wb.sheets[1].name, isNot(contains('/')));
      expect(wb.sheets[1].cell(0, 1), '0012'); // leading zero kept as text
      expect(wb.sheets[1].cell(0, 2), '1250.5'); // number cell
      // The XML parts a real spreadsheet app needs are there.
      final names = ZipDecoder().decodeBytes(bytes).files.map((f) => f.name);
      expect(
        names,
        containsAll([
          '[Content_Types].xml',
          'xl/workbook.xml',
          'xl/styles.xml',
          'xl/worksheets/sheet1.xml',
          'xl/_rels/workbook.xml.rels',
        ]),
      );
      final sheetXml = utf8.decode(
        ZipDecoder()
                .decodeBytes(bytes)
                .findFile('xl/worksheets/sheet1.xml')!
                .content
            as List<int>,
      );
      expect(sheetXml, contains('<f>SUM(C2:C3)</f>'));
      expect(sheetXml, contains('<v>2</v>')); // a number, not a string
    });

    test('number detection', () {
      expect(XCell.parseNumber('1,234.50'), 1234.5);
      expect(XCell.parseNumber('-7'), -7);
      expect(XCell.parseNumber('007'), isNull);
      expect(XCell.parseNumber('12a'), isNull);
      expect(XCell.parseNumber('2026-11-27'), isNull);
    });
  });

  group('Bill', () {
    test('parses fenced, loosely typed AI JSON', () {
      final b = BillData.fromAiText('''
Here you go:
```json
{"shop_name": "Al-Fatah Store", "date": "2026-11-27", "bill_no": "INV-0042",
 "currency": "PKR",
 "items": [
   {"description": "Milk 1L", "qty": "2", "unit_price": "Rs 250", "amount": "500.00"},
   {"name": "Bread", "quantity": 1, "price": 180},
   {"description": "", "qty": null}
 ],
 "subtotal": "680", "tax": "1,02.00", "discount": null, "total": "Rs. 782"}
```''');
      expect(b.shop, 'Al-Fatah Store');
      expect(b.billNo, 'INV-0042');
      expect(b.items.length, 2);
      expect(b.items[0].qty, 2);
      expect(b.items[0].unitPrice, 250);
      expect(b.items[0].amount, 500);
      expect(b.items[1].description, 'Bread');
      expect(b.items[1].effectiveAmount, 180); // qty x price
      expect(b.subtotal, 680);
      expect(b.total, 782);
      expect(b.discount, isNull);
    });

    test('no JSON -> FormatException; OCR lines fallback', () {
      expect(() => BillData.fromAiText('sorry'), throwsFormatException);
      final b = BillData.fromOcrLines(
        'CITY MART\nMilk 2 x 250   500\nBread 180\nThank you',
      );
      expect(b.rawLines, isTrue);
      expect(b.items.map((i) => i.description), [
        'CITY MART',
        'Milk 2 x 250',
        'Bread',
        'Thank you',
      ]);
      expect(b.items[1].amount, 500);
      expect(b.items[2].amount, 180);
    });

    test('sheet: header bold, numbers, SUM formula, totals', () {
      final b = BillData(
        shop: 'Shop',
        date: '2026-11-27',
        currency: 'PKR',
        items: [
          BillItem(description: 'A', qty: 2, unitPrice: 10),
          BillItem(description: 'B', amount: 5.5),
        ],
        tax: 2,
      );
      final bytes = XlsxWriter.build([b.toSheet()]);
      final s = SpreadsheetReader.read(bytes, 'xlsx').sheets.single;
      final text = s.toText();
      expect(text, contains('Shop'));
      expect(text, contains('Description\tQty\tUnit price\tAmount'));
      expect(text, contains('A\t2\t10\t20'));
      expect(text, contains('Items total\t25.5'));
      expect(text, contains('Total\t27.5')); // items + tax
      final xml = utf8.decode(
        ZipDecoder()
                .decodeBytes(bytes)
                .findFile('xl/worksheets/sheet1.xml')!
                .content
            as List<int>,
      );
      expect(xml, contains('<f>SUM(D'));
      expect(b.fileBaseName(), 'Bill - Shop - 2026-11-27');
    });
  });

  group('Word', () {
    test('docx writer -> blocks reader -> PDF', () {
      final docx = DocxWriter.build([
        const DocPara('Report', heading: 1),
        const DocPara('First paragraph with some text.'),
        const DocTable([
          ['Name', 'Value'],
          ['x', '1'],
        ]),
        const DocPageBreak(),
        const DocPara('Second page'),
      ]);
      final blocks = DocxBlocks.read(docx);
      expect(blocks.whereType<DocPara>().first.heading, 1);
      expect(blocks.whereType<DocTable>().single.rows[1], ['x', '1']);
      expect(blocks.whereType<DocPageBreak>(), isNotEmpty);
      final pdf = ConvertCore.blocksToPdf(blocks);
      expect(pdfPages(pdf), 2);
      final t = pdfAllText(pdf);
      expect(t, contains('Report'));
      expect(t, contains('Second page'));
      expect(t, contains('Value'));
    });

    test('PDF -> Word keeps paragraphs and pages (text only)', () {
      final pdf = textPdf([
        'Hello world.\nSecond line here.',
        'Page two text.',
      ]);
      final blocks = ConvertCore.pdfPagesToBlocks(ConvertCore.pdfText(pdf));
      expect(blocks.whereType<DocPageBreak>().length, 1);
      final docx = DocxWriter.build(blocks);
      final back = DocxBlocks.read(docx);
      final text = back.whereType<DocPara>().map((p) => p.text).join(' ');
      expect(text, contains('Hello world.'));
      expect(text, contains('Page two text.'));
    });

    test('TXT -> PDF', () {
      final pdf = ConvertCore.blocksToPdf(
        ConvertCore.textToBlocks('Line one\n\nLine two'),
      );
      expect(pdfAllText(pdf), contains('Line two'));
    });
  });

  group('Sheets', () {
    test('XLSX -> PDF has the cells', () {
      final wb = SpreadsheetReader.read(fixture('book.xlsx'), 'xlsx');
      final pdf = ConvertCore.workbookToPdf(wb);
      final t = pdfAllText(pdf);
      expect(pdfPages(pdf), greaterThanOrEqualTo(1));
      expect(t, contains(wb.sheets.first.name));
    });

    test('CSV <-> XLSX', () {
      final csv = Uint8List.fromList(
        utf8.encode('City,Pop\nKarachi,"20,000,000"\n'),
      );
      final wb = SpreadsheetReader.read(csv, 'csv');
      final xlsx = ConvertCore.workbookToXlsx(wb);
      final back = SpreadsheetReader.read(xlsx, 'xlsx').sheets.single;
      expect(back.cell(1, 0), 'Karachi');
      expect(back.cell(1, 1), '20000000');
      final csv2 = ConvertCore.sheetToCsv(back);
      expect(csv2, startsWith('City,Pop\r\nKarachi,20000000'));
      expect(ConvertCore.csvBytes('a').take(3), [0xEF, 0xBB, 0xBF]);
    });

    test('PDF -> Excel splits aligned columns', () {
      final doc = PdfDocument();
      final page = doc.pages.add();
      final f = PdfStandardFont(PdfFontFamily.helvetica, 11);
      for (var r = 0; r < 3; r++) {
        final y = 20.0 + r * 20;
        page.graphics.drawString(
          ['Item', 'Tea', 'Milk'][r],
          f,
          bounds: Rect.fromLTWH(0, y, 100, 18),
        );
        page.graphics.drawString(
          ['Price', '120', '250'][r],
          f,
          bounds: Rect.fromLTWH(200, y, 100, 18),
        );
      }
      final pdf = Uint8List.fromList(doc.saveSync());
      doc.dispose();
      final pages = ConvertCore.pdfRows(pdf);
      expect(pages.single.length, 3);
      expect(pages.single[1], ['Tea', '120']);
      final xlsx = ConvertCore.pdfRowsToXlsx(pages);
      final s = SpreadsheetReader.read(xlsx, 'xlsx').sheets.single;
      expect(s.cell(2, 0), 'Milk');
      expect(s.cell(2, 1), '250');
    });
  });

  group('Slides', () {
    test('PPTX -> PDF, one page per slide', () {
      final deck = PptxReader.read(fixture('deck.pptx'));
      final pdf = ConvertCore.deckToPdf(deck);
      expect(pdfPages(pdf), deck.slides.length);
      final words = deck.slides.first.plainText.split(RegExp(r'\s+'));
      expect(pdfAllText(pdf), contains(words.first));
    });

    test('PDF pages as pictures -> PPTX the slide reader opens', () {
      final png = Uint8List.fromList(
        img.encodePng(
          img.Image(width: 40, height: 30)..clear(img.ColorRgb8(200, 30, 30)),
        ),
      );
      final pptx = PptxWriter.build(
        [PptxImageSlide(png), PptxImageSlide(png)],
        widthPt: 595,
        heightPt: 842,
      );
      final deck = PptxReader.read(pptx);
      expect(deck.slides.length, 2);
      expect(deck.width, closeTo(595, 1));
      expect(deck.height, closeTo(842, 1));
      expect(
        deck.slides.first.shapes.where((s) => s.image != null),
        isNotEmpty,
      );
    });
  });
}
