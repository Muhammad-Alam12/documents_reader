// v1.0.17: headings converted to Word keep their own look and are real
// Word headings.
//  - PDF -> Word (layout path, as ConverterService._pdfToWord runs it):
//    heading paragraphs get Heading 1/2/3 by size (largest first), the
//    runs keep the PDF's font family, size, bold, italic and colour, and
//    styles.xml defines Heading 1-3 with the same look and an outline
//    level. Body text stays Normal.
//  - Word family / RTF / HTML -> Word (RichDocxWriter): heading runs say
//    every property, so the heading style never turns them bold / blue,
//    and Heading styles follow the document's own headings.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:docu_ai/app/services/convert/pdf_layout.dart';
import 'package:docu_ai/app/services/convert/rich/markup_rich.dart';
import 'package:docu_ai/app/services/convert/rich/rich_model.dart';
import 'package:docu_ai/app/services/converter_service.dart';
import 'package:docu_ai/app/services/office/docx_layout_writer.dart';
import 'package:docu_ai/app/services/office/docx_rich_reader.dart';
import 'package:docu_ai/app/services/office/odt_rtf_rich.dart';
import 'package:docu_ai/app/services/office/rich_docx_writer.dart';
import 'package:flutter/painting.dart' show Rect, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:xml/xml.dart';

String zipText(Uint8List zip, String name) {
  final f = ZipDecoder().decodeBytes(zip).findFile(name);
  return f == null ? '' : utf8.decode(f.content as List<int>);
}

Uint8List zipOf(Map<String, String> files) {
  final arc = Archive();
  files.forEach((name, v) {
    final data = utf8.encode(v);
    arc.addFile(ArchiveFile(name, data.length, data));
  });
  return Uint8List.fromList(ZipEncoder().encode(arc));
}

/// Paragraphs of a document.xml with their text.
List<XmlElement> paras(String xml) =>
    XmlDocument.parse(xml).findAllElements('w:p').toList();

String textOf(XmlElement p) =>
    p.findAllElements('w:t').map((t) => t.innerText).join();

XmlElement paraWith(String xml, String text) =>
    paras(xml).firstWhere((p) => textOf(p).contains(text));

String? pStyle(XmlElement p) => p
    .findAllElements('w:pStyle')
    .map((e) => e.getAttribute('w:val'))
    .firstOrNull;

/// rPr of the run holding [text].
XmlElement runPr(XmlElement p, String text) => p
    .findAllElements('w:r')
    .firstWhere(
      (r) => r.findAllElements('w:t').map((t) => t.innerText).join().contains(text),
    )
    .getElement('w:rPr')!;

String? val(XmlElement e, String name, [String attr = 'w:val']) =>
    e.getElement(name)?.getAttribute(attr);

bool on(XmlElement rPr, String name) {
  final e = rPr.getElement(name);
  if (e == null) return false;
  final v = e.getAttribute('w:val');
  return v == null || v == '1' || v == 'true' || v == 'on';
}

XmlElement styleOf(String stylesXml, String id) => XmlDocument.parse(stylesXml)
    .findAllElements('w:style')
    .firstWhere((s) => s.getAttribute('w:styleId') == id);

const red = 0xC00000;

/// H1 24pt Helvetica-Bold (red), H2 18pt Helvetica-Bold, H3 14pt
/// Times-BoldItalic, body 11pt Times-Roman. Returns the PDF and the boxes
/// of the H1 words (for the synthetic rendering).
(Uint8List, List<Rect>) headingsPdf() {
  final doc = PdfDocument();
  doc.pageSettings.margins.all = 0;
  doc.pageSettings.size = const Size(612, 792);
  final g = doc.pages.add().graphics;
  final h1 = PdfStandardFont(PdfFontFamily.helvetica, 24, style: PdfFontStyle.bold);
  final h2 = PdfStandardFont(PdfFontFamily.helvetica, 18, style: PdfFontStyle.bold);
  final h3 = PdfStandardFont(
    PdfFontFamily.timesRoman,
    14,
    multiStyle: [PdfFontStyle.bold, PdfFontStyle.italic],
  );
  final body = PdfStandardFont(PdfFontFamily.timesRoman, 11);
  final redBrush = PdfSolidBrush(PdfColor(0xC0, 0, 0));
  var y = 72.0;
  final h1Boxes = <Rect>[];
  void line(String t, PdfFont f, double h, {PdfBrush? brush}) {
    g.drawString(t, f, brush: brush, bounds: Rect.fromLTWH(72, y, 468, h));
    y += h;
  }

  void bodyLines(int n) {
    for (var i = 0; i < n; i++) {
      line(
        'Body text line ${i + 1} explains the report in plain words here and there.',
        body,
        14,
      );
    }
  }

  final w = h1.measureString('Annual Report').width;
  h1Boxes.add(Rect.fromLTWH(72, y, w, 28));
  line('Annual Report', h1, 30, brush: redBrush);
  y += 10;
  bodyLines(3);
  y += 16;
  line('Overview of Results', h2, 22);
  y += 6;
  bodyLines(3);
  y += 12;
  line('Regional Details', h3, 18);
  y += 4;
  bodyLines(2);
  y += 16;
  line('Outlook Ahead', h2, 22);
  y += 6;
  bodyLines(2);
  final out = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return (out, h1Boxes);
}

/// A white page "rendering" (1px = 1pt) where the H1 is drawn in red:
/// thin red strokes inside the H1 box, like glyph ink.
Uint8List renderWithRedHeading(List<Rect> boxes) {
  final im = img.Image(width: 612, height: 792);
  img.fill(im, color: img.ColorRgb8(255, 255, 255));
  for (final b in boxes) {
    for (var x = b.left.ceil() + 1; x < b.right.floor() - 1; x += 3) {
      for (var yy = b.top.ceil() + 6; yy < b.bottom.floor() - 6; yy++) {
        im.setPixelRgb(x, yy, 0xC0, 0, 0);
      }
    }
  }
  return img.encodePng(im);
}

void main() {
  group('PDF -> Word headings keep their look (layout path)', () {
    late Uint8List docx;
    late String xml;
    late String styles;

    setUpAll(() {
      final (pdf, boxes) = headingsPdf();
      final pages = PdfLayout.extract(pdf);
      final body = ConverterService.bodySizeOf(pages);
      expect(body, closeTo(11, 0.6));
      final png = renderWithRedHeading(boxes);
      final built = [
        for (final p in pages)
          PdfLayout.buildPage(PageJob(p, png, PdfWordMode.layout, bodySize: body)),
      ];
      docx = DocxLayoutWriter.build(built, title: 'Headings');
      xml = zipText(docx, 'word/document.xml');
      styles = zipText(docx, 'word/styles.xml');
    });

    test('headings are Heading 1/2/3 paragraphs, body stays Normal', () {
      expect(pStyle(paraWith(xml, 'Annual Report')), 'Heading1');
      expect(pStyle(paraWith(xml, 'Overview of Results')), 'Heading2');
      expect(pStyle(paraWith(xml, 'Outlook Ahead')), 'Heading2');
      expect(pStyle(paraWith(xml, 'Regional Details')), 'Heading3');
      expect(pStyle(paraWith(xml, 'Body text line 1')), isNull);
      expect(xml, isNot(contains('Heading4')));
    });

    test('heading runs keep font family, size, bold, italic and colour', () {
      final h1 = runPr(paraWith(xml, 'Annual Report'), 'Annual');
      expect(h1.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Arial');
      expect(h1.getElement('w:rFonts')!.getAttribute('w:hAnsi'), 'Arial');
      expect(h1.getElement('w:rFonts')!.getAttribute('w:cs'), 'Arial');
      expect(h1.getElement('w:rFonts')!.getAttribute('w:eastAsia'), 'Arial');
      expect(int.parse(val(h1, 'w:sz')!), closeTo(48, 1));
      expect(int.parse(val(h1, 'w:szCs')!), closeTo(48, 1));
      expect(on(h1, 'w:b'), isTrue);
      expect(on(h1, 'w:i'), isFalse);
      final c = int.parse(val(h1, 'w:color')!, radix: 16);
      expect((c >> 16) & 0xFF, greaterThan(0x90));
      expect((c >> 8) & 0xFF, lessThan(0x40));

      final h2 = runPr(paraWith(xml, 'Overview of Results'), 'Overview');
      expect(h2.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Arial');
      expect(int.parse(val(h2, 'w:sz')!), closeTo(36, 1));
      expect(on(h2, 'w:b'), isTrue);
      expect(on(h2, 'w:i'), isFalse);
      expect(val(h2, 'w:color'), 'auto');

      final h3 = runPr(paraWith(xml, 'Regional Details'), 'Regional');
      expect(h3.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Times New Roman');
      expect(int.parse(val(h3, 'w:sz')!), closeTo(28, 1));
      expect(on(h3, 'w:b'), isTrue);
      expect(on(h3, 'w:i'), isTrue);

      final b = runPr(paraWith(xml, 'Body text line 1'), 'Body');
      expect(b.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Times New Roman');
      expect(int.parse(val(b, 'w:sz')!), closeTo(22, 1));
      expect(on(b, 'w:b'), isFalse);
    });

    test('styles.xml defines Heading 1-3 with outline levels and the look', () {
      final s1 = styleOf(styles, 'Heading1');
      expect(s1.getElement('w:name')!.getAttribute('w:val'), 'heading 1');
      expect(s1.getElement('w:basedOn')!.getAttribute('w:val'), 'Normal');
      expect(s1.getElement('w:next')!.getAttribute('w:val'), 'Normal');
      expect(s1.getElement('w:qFormat'), isNotNull);
      final p1 = s1.getElement('w:pPr')!;
      expect(val(p1, 'w:outlineLvl'), '0');
      expect(p1.getElement('w:keepNext'), isNotNull);
      final r1 = s1.getElement('w:rPr')!;
      expect(r1.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Arial');
      expect(int.parse(val(r1, 'w:sz')!), closeTo(48, 1));
      expect(on(r1, 'w:b'), isTrue);
      expect(val(r1, 'w:color'), isNot('auto'));

      final s2 = styleOf(styles, 'Heading2');
      expect(val(s2.getElement('w:pPr')!, 'w:outlineLvl'), '1');
      expect(int.parse(val(s2.getElement('w:rPr')!, 'w:sz')!), closeTo(36, 1));

      final s3 = styleOf(styles, 'Heading3');
      expect(val(s3.getElement('w:pPr')!, 'w:outlineLvl'), '2');
      final r3 = s3.getElement('w:rPr')!;
      expect(r3.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Times New Roman');
      expect(on(r3, 'w:b'), isTrue);
      expect(on(r3, 'w:i'), isTrue);
      // The font table tells Word the kind of each font.
      final fonts = zipText(docx, 'word/fontTable.xml');
      expect(fonts, contains('w:name="Times New Roman"'));
      expect(fonts, contains('<w:family w:val="roman"/>'));
      expect(zipText(docx, 'word/_rels/document.xml.rels'), contains('fontTable.xml'));
      expect(zipText(docx, '[Content_Types].xml'), contains('/word/fontTable.xml'));
    });

    test('spacing before and line pitch follow the PDF', () {
      double before(XmlElement p) =>
          int.parse(p.findAllElements('w:spacing').first.getAttribute('w:before')!) / 20;
      double line(XmlElement p) =>
          int.parse(p.findAllElements('w:spacing').first.getAttribute('w:line') ?? '0') / 20;
      final h2 = paraWith(xml, 'Overview of Results');
      // 16pt gap after the 14pt body line, plus some of the heading's own
      // leading.
      expect(before(h2), inInclusiveRange(10, 30));
      expect(line(h2), greaterThan(18));
      final h3 = paraWith(xml, 'Regional Details');
      expect(before(h3), inInclusiveRange(6, 26));
      final bodyLine = line(paraWith(xml, 'Body text line 1'));
      expect(bodyLine, closeTo(14, 1.5));
    });
  });

  group('heading levels across the document', () {
    LPara head(String t, double size, int level, {bool bold = true}) => LPara(
      [LRun(t, font: 'Georgia', size: size, bold: bold)],
      heading: level,
    );

    test('sizes become levels largest first; bold body-size lines below', () {
      // A document whose largest heading is only 1.3x the body: it is still
      // Heading 1 (was Heading 2 / 3 by fixed ratios).
      final a = head('Title', 15, 2);
      final b = head('Section', 13, 3);
      final c = head('Bold run-in', 11, 4);
      final pages = [
        LPage(width: 595, height: 842, blocks: [a, b, c]),
      ];
      final levels = DocxLayoutWriter.headingLevels(pages);
      expect(levels[a], 1);
      expect(levels[b], 2);
      expect(levels[c], 3);
      final docx = DocxLayoutWriter.build(pages);
      final xml = zipText(docx, 'word/document.xml');
      expect(pStyle(paraWith(xml, 'Title')), 'Heading1');
      expect(pStyle(paraWith(xml, 'Bold run-in')), 'Heading3');
      final s1 = styleOf(zipText(docx, 'word/styles.xml'), 'Heading1');
      expect(s1.getElement('w:rPr')!.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Georgia');
      expect(val(s1.getElement('w:rPr')!, 'w:sz'), '30');
    });

    test('more than three sizes: the smaller ones stay Heading 3', () {
      final hs = [for (final s in [30.0, 24.0, 18.0, 15.0]) head('H$s', s, 1)];
      final levels = DocxLayoutWriter.headingLevels([
        LPage(width: 595, height: 842, blocks: hs),
      ]);
      expect(hs.map((h) => levels[h]).toList(), [1, 2, 3, 3]);
    });

    test('font names keep their Word family', () {
      expect(PdfLayout.mapFont('ABCDEF+Arial-BoldMT'), 'Arial');
      expect(PdfLayout.mapFont('TimesNewRomanPS-BoldItalicMT'), 'Times New Roman');
      expect(PdfLayout.mapFont('Calibri-Light'), 'Calibri Light');
      expect(PdfLayout.mapFont('QWERTY+Calibri-Bold'), 'Calibri');
      expect(PdfLayout.mapFont('ArialNarrow-Bold'), 'Arial Narrow');
      expect(PdfLayout.mapFont('Arial-Black'), 'Arial Black');
      expect(PdfLayout.mapFont('SegoeUI-Light'), 'Segoe UI Light');
      expect(PdfLayout.mapFont('Roboto-Medium'), 'Roboto Medium');
      expect(PdfLayout.mapFont('Georgia-Bold'), 'Georgia');
      expect(PdfLayout.mapFont('Helvetica-Bold'), 'Arial');
    });
  });

  group('Word / RTF / HTML -> Word headings keep their look', () {
    test('a plain-looking heading is not turned bold / blue by the style', () {
      final doc = RDoc(
        [
          RSection(
            blocks: [
              const RPara(
                [RRun('Quiet heading', RStyle(font: 'Georgia', size: 15))],
                heading: 3,
                spaceBefore: 18,
                spaceAfter: 4,
                markStyle: RStyle(font: 'Georgia', size: 15),
              ),
              const RPara([RRun('Body', RStyle(font: 'Georgia', size: 11))]),
            ],
          ),
        ],
      );
      final out = RichDocxWriter.build(doc);
      final xml = zipText(out, 'word/document.xml');
      final p = paraWith(xml, 'Quiet heading');
      expect(pStyle(p), 'Heading3');
      final r = runPr(p, 'Quiet');
      expect(r.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Georgia');
      expect(val(r, 'w:sz'), '30');
      expect(on(r, 'w:b'), isFalse);
      expect(r.getElement('w:b'), isNotNull); // explicitly off
      expect(on(r, 'w:i'), isFalse);
      expect(val(r, 'w:color'), 'auto');
      final s3 = styleOf(zipText(out, 'word/styles.xml'), 'Heading3');
      final rp = s3.getElement('w:rPr')!;
      expect(rp.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Georgia');
      expect(val(rp, 'w:sz'), '30');
      expect(on(rp, 'w:b'), isFalse);
      expect(val(rp, 'w:color'), 'auto');
      final sp = s3.getElement('w:pPr')!.getElement('w:spacing')!;
      expect(sp.getAttribute('w:before'), '360');
      expect(sp.getAttribute('w:after'), '80');
      expect(val(s3.getElement('w:pPr')!, 'w:outlineLvl'), '2');
      // Body stays Normal.
      expect(pStyle(paraWith(xml, 'Body')), isNull);
    });

    test('a Word heading style (font, size, colour) survives the round trip', () {
      const w = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
      final src = zipOf({
        '[Content_Types].xml':
            '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            '<Default Extension="xml" ContentType="application/xml"/>'
            '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
        'word/styles.xml':
            '<?xml version="1.0"?><w:styles $w>'
            '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
            '<w:rPr><w:rFonts w:ascii="Georgia" w:hAnsi="Georgia"/><w:sz w:val="22"/></w:rPr></w:style>'
            '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/>'
            '<w:pPr><w:spacing w:before="480" w:after="120"/><w:outlineLvl w:val="0"/></w:pPr>'
            '<w:rPr><w:rFonts w:ascii="Cambria" w:hAnsi="Cambria"/><w:b/><w:color w:val="C00000"/><w:sz w:val="32"/></w:rPr></w:style>'
            '</w:styles>',
        'word/document.xml':
            '<?xml version="1.0"?><w:document $w><w:body>'
            '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Chapter One</w:t></w:r></w:p>'
            '<w:p><w:r><w:t>Plain body.</w:t></w:r></w:p>'
            '</w:body></w:document>',
      });
      final out = RichDocxWriter.build(DocxRichReader.read(src, title: 't'));
      final xml = zipText(out, 'word/document.xml');
      final p = paraWith(xml, 'Chapter One');
      expect(pStyle(p), 'Heading1');
      final r = runPr(p, 'Chapter');
      expect(r.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Cambria');
      expect(val(r, 'w:sz'), '32');
      expect(on(r, 'w:b'), isTrue);
      expect(val(r, 'w:color'), 'C00000');
      final s1 = styleOf(zipText(out, 'word/styles.xml'), 'Heading1');
      expect(s1.getElement('w:rPr')!.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Cambria');
      expect(val(s1.getElement('w:rPr')!, 'w:color'), 'C00000');
      expect(val(s1.getElement('w:pPr')!, 'w:outlineLvl'), '0');
      expect(pStyle(paraWith(xml, 'Plain body')), isNull);
    });

    test('RTF heading styles and outline levels become Word headings', () {
      const rtf =
          r'{\rtf1\ansi{\fonttbl{\f0 Arial;}{\f1 Georgia;}}{\colortbl;\red31\green78\blue121;}'
          r'{\stylesheet{\s0 Normal;}{\s1\sb240\sa60\keepn\b\f1\fs36 heading 1;}{\s2\b\f0\fs28 heading 2;}}'
          r'\pard\s1\sb240\sa60\b\f1\fs36\cf1 Big Title\par'
          r'\pard\plain\f0\fs22 Body text.\par'
          r'\pard\outlinelevel1\b\f0\fs28 Sub Title\par'
          r'\pard\plain\f0\fs22 More body.\par}';
      final out = RichDocxWriter.build(RtfRich.read(rtf, title: 'r'));
      final xml = zipText(out, 'word/document.xml');
      final t = paraWith(xml, 'Big Title');
      expect(pStyle(t), 'Heading1');
      final r = runPr(t, 'Big');
      expect(r.getElement('w:rFonts')!.getAttribute('w:ascii'), 'Georgia');
      expect(val(r, 'w:sz'), '36');
      expect(on(r, 'w:b'), isTrue);
      expect(val(r, 'w:color'), '1F4E79');
      expect(pStyle(paraWith(xml, 'Sub Title')), 'Heading2');
      expect(pStyle(paraWith(xml, 'Body text')), isNull);
      expect(pStyle(paraWith(xml, 'More body')), isNull);
    });

    test('HTML h1-h3 keep their look and define the heading styles', () {
      const html =
          '<html><body><h1 style="font-family:Georgia;color:#336699">Top</h1>'
          '<p>Text.</p><h2>Second</h2><h3>Third</h3></body></html>';
      final out = RichDocxWriter.build(MarkupRich.htmlDoc(html, title: 'h'));
      final xml = zipText(out, 'word/document.xml');
      expect(pStyle(paraWith(xml, 'Top')), 'Heading1');
      expect(pStyle(paraWith(xml, 'Second')), 'Heading2');
      expect(pStyle(paraWith(xml, 'Third')), 'Heading3');
      final styles = zipText(out, 'word/styles.xml');
      for (var l = 1; l <= 3; l++) {
        expect(val(styleOf(styles, 'Heading$l').getElement('w:pPr')!, 'w:outlineLvl'), '${l - 1}');
      }
      expect(pStyle(paraWith(xml, 'Text.')), isNull);
    });
  });
}
