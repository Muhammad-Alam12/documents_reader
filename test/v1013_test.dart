// v1.0.13: Google free translation (parsing, chunking, retries, codes),
// text extraction for every format the translator reads, and PDF -> Word
// with layout (page size, fonts, alignment, tables, pictures, exact look).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:archive/archive.dart';
import 'package:docu_ai/app/services/convert/pdf_layout.dart';
import 'package:docu_ai/app/services/document_parser_service.dart';
import 'package:docu_ai/app/services/google_translate.dart';
import 'package:docu_ai/app/services/office/docx_layout_writer.dart';
import 'package:docu_ai/app/services/office/docx_writer.dart';
import 'package:docu_ai/app/services/office/text_decode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

Uint8List fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

String googleJson(List<String> segs, String lang) => jsonEncode([
  [
    for (final s in segs) [s, 'src', null, null, 10],
  ],
  null,
  lang,
]);

void main() {
  group('Google Translate', () {
    test('parses the nested array and the detected language', () {
      final (t, lang) = GoogleTranslator.parse(
        googleJson(['Bonjour le monde.\n', 'Ceci est un test.'], 'en'),
      );
      expect(t, 'Bonjour le monde.\nCeci est un test.');
      expect(lang, 'en');
      expect(
        () => GoogleTranslator.parse('<html>Sorry</html>'),
        throwsA(isA<GoogleTranslateException>()),
      );
    });

    test('maps app language codes to Google codes and back', () {
      expect(GoogleTranslator.googleCode('zh'), 'zh-CN');
      expect(GoogleTranslator.googleCode('zh-TW'), 'zh-TW');
      expect(GoogleTranslator.googleCode('he'), 'iw');
      expect(GoogleTranslator.googleCode('fil'), 'tl');
      expect(GoogleTranslator.googleCode('auto'), 'auto');
      expect(GoogleTranslator.googleCode('ur'), 'ur');
      expect(GoogleTranslator.appCode('iw'), 'he');
      expect(GoogleTranslator.appCode('zh-CN'), 'zh');
      expect(GoogleTranslator.appCode('tl'), 'fil');
    });

    test('chunks on paragraph / sentence boundaries and loses nothing', () {
      final para = List.filled(60, 'This is a sentence of text.').join(' ');
      final text = '  ${List.filled(12, para).join('\n\n')}\nLast line.';
      final pieces = GoogleTranslator.chunk(text);
      expect(pieces.length, greaterThan(1));
      for (final p in pieces) {
        expect(p.text.length, lessThanOrEqualTo(GoogleTranslator.chunkSize));
        expect(p.text, isNot(startsWith(' ')));
      }
      final back =
          GoogleTranslator.leadingWhitespace(text) +
          pieces.map((p) => p.text + p.separator).join();
      expect(back, text);
      // Cut at a paragraph break, never inside a sentence.
      expect(pieces.first.separator, '\n\n');
      // A text without any boundary is still cut to size.
      final blob = List.filled(10000, 'x').join();
      final cut = GoogleTranslator.chunk(blob);
      expect(cut.map((p) => p.text).join(), blob);
      expect(cut.every((p) => p.text.length <= 4500), isTrue);
    });

    test('translates in pieces, keeps line breaks, retries 429', () async {
      var calls = 0;
      final seen = <String>[];
      final client = MockClient((req) async {
        calls++;
        expect(req.method, 'POST');
        expect(req.url.queryParameters['client'], 'gtx');
        expect(req.url.queryParameters['tl'], 'zh-CN');
        if (calls == 1) return http.Response('busy', 429);
        final q = Uri.splitQueryString(req.body)['q']!;
        seen.add(q);
        return http.Response.bytes(
          utf8.encode(googleJson(['T(${q.length})'], 'en')),
          200,
        );
      });
      final g = GoogleTranslator(client: client)..sleep = (_) async {};
      final text =
          '${List.filled(200, 'Alpha beta gamma.').join(' ')}\n\n'
          '${List.filled(200, 'Delta epsilon.').join(' ')}';
      final progress = <int>[];
      final (out, lang) = await g.translate(
        text,
        target: 'zh',
        onProgress: (a, b) => progress.add(a),
      );
      expect(lang, 'en');
      expect(seen.length, 2);
      expect(out, 'T(${seen[0].length})\n\nT(${seen[1].length})');
      expect(progress, [1, 2]);
      expect(calls, 3); // one 429 retried
    });

    test('gives up with a readable error after retries', () async {
      var calls = 0;
      final g = GoogleTranslator(
        client: MockClient((_) async {
          calls++;
          return http.Response('<html>Sorry...</html>', 503);
        }),
      )..sleep = (_) async {};
      await expectLater(
        g.translate('Hello', target: 'fr'),
        throwsA(isA<GoogleTranslateException>()),
      );
      expect(calls, g.maxAttempts);
      // Network failures too.
      final off = GoogleTranslator(
        client: MockClient((_) async => throw const SocketException('offline')),
      )..sleep = (_) async {};
      await expectLater(
        off.translate('Hello', target: 'fr'),
        throwsA(
          isA<GoogleTranslateException>().having(
            (e) => e.message,
            'message',
            contains('internet'),
          ),
        ),
      );
    });

    test('numbers-only pieces are not sent', () async {
      var calls = 0;
      final g = GoogleTranslator(
        client: MockClient((_) async {
          calls++;
          return http.Response('[]', 200);
        }),
      );
      final (out, _) = await g.translate('12 345 — 2026', target: 'fr');
      expect(out, '12 345 — 2026');
      expect(calls, 0);
    });
  });

  group('text extraction for every format', () {
    late Directory dir;
    setUpAll(() => dir = Directory.systemTemp.createTempSync('v1013_'));
    tearDownAll(() => dir.deleteSync(recursive: true));

    String parse(List<int> bytes, String ext) {
      final f = File('${dir.path}/f_${bytes.length}_$ext.$ext')
        ..writeAsBytesSync(bytes);
      return DocumentParserService.parseFile(f.path, ext).join('\n');
    }

    Uint8List zip(Map<String, String> files) {
      final a = Archive();
      files.forEach((n, c) {
        final d = utf8.encode(c);
        a.addFile(ArchiveFile(n, d.length, d));
      });
      return Uint8List.fromList(ZipEncoder().encode(a));
    }

    test('TXT in UTF-8, UTF-8 BOM, UTF-16 LE/BE and Windows-1252', () {
      const s = 'Héllo wörld — سلام';
      expect(parse(utf8.encode(s), 'txt'), s);
      expect(parse([0xEF, 0xBB, 0xBF, ...utf8.encode(s)], 'txt'), s);
      final le = <int>[0xFF, 0xFE];
      final be = <int>[0xFE, 0xFF];
      for (final c in s.codeUnits) {
        le.addAll([c & 0xFF, c >> 8]);
        be.addAll([c >> 8, c & 0xFF]);
      }
      expect(parse(le, 'txt'), s);
      expect(parse(be, 'txt'), s);
      // Notepad "Unicode" without a BOM.
      final noBom = <int>[];
      for (final c in 'Plain English text here'.codeUnits) {
        noBom.addAll([c & 0xFF, c >> 8]);
      }
      expect(parse(noBom, 'txt'), 'Plain English text here');
      expect(parse([0x63, 0x61, 0x66, 0xE9, 0x20, 0x80], 'txt'), 'café €');
      expect(parse(utf8.encode('# Title\n\nBody'), 'md'), contains('Body'));
      expect(parse(utf8.encode('{"a":"b"}'), 'json'), contains('"a"'));
    });

    test('RTF: unicode escapes, code page escapes, hidden groups', () {
      const rtf =
          r'{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0 Arial;}{\f1 Times New Roman;}}'
          r'{\colortbl;\red0\green0\blue0;}{\*\generator Riched20;}'
          r"\pard\f0\fs24 Caf\'e9 \b bold\b0\par"
          r'\u1587?\u1604?\u1575?\u1605? world\par '
          r'Tab\tab here\line next}';
      final t = parse(latin1.encode(rtf), 'rtf');
      expect(t, contains('Café bold'));
      expect(t, contains('سلام world'));
      expect(t, contains('Tab\there\nnext'));
      expect(t, isNot(contains('Arial')));
      expect(t, isNot(contains('Riched')));
      expect(TextDecode.rtfToText(r'{\rtf1 a\~b\emdash c}'), 'a\u00A0b—c');
    });

    test('HTML keeps text in divs, lists and tables exactly once', () {
      const page =
          '<html><head><title>T</title><style>p{}</style></head><body>'
          '<div>Intro in a div</div><p>First <b>para</b></p>'
          '<ul><li><p>Item one</p></li><li>Item two</li></ul>'
          '<table><tr><td>A1</td><td>B1</td></tr><tr><td>A2</td><td>B2</td></tr></table>'
          '<script>var x=1;</script></body></html>';
      final t = parse(utf8.encode(page), 'html');
      expect(t, contains('Intro in a div'));
      expect(t, contains('First para'));
      expect('Item one'.allMatches(t).length, 1);
      expect(t, contains('A1\tB1\nA2\tB2'));
      expect(t, isNot(contains('var x')));
      expect(parse(utf8.encode(page), 'htm'), contains('Intro in a div'));
    });

    test('CSV, XLSX, XLS', () {
      expect(
        parse(utf8.encode('name,qty\nMilk,2\n'), 'csv'),
        contains('Milk\t2'),
      );
      expect(parse(fixture('semicolon.csv'), 'csv').trim(), isNotEmpty);
      expect(parse(fixture('book.xlsx'), 'xlsx').trim(), isNotEmpty);
      expect(parse(fixture('legacy.xls'), 'xls').trim(), isNotEmpty);
    });

    test('DOCX, DOC, ODT, RTF-as-word', () {
      final docx = DocxWriter.build([
        const DocPara('Heading text', heading: 1),
        const DocPara('Body text'),
        const DocTable([
          ['c1', 'c2'],
        ]),
      ]);
      final t = parse(docx, 'docx');
      expect(t, contains('Heading text'));
      expect(t, contains('Body text'));
      expect(t, contains('c1'));
      expect(parse(fixture('legacy.doc'), 'doc').trim(), isNotEmpty);
      final odt = zip({
        'mimetype': 'application/vnd.oasis.opendocument.text',
        'content.xml':
            '<?xml version="1.0"?><office:document-content '
            'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
            'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
            '<office:body><office:text><text:p>Open document text</text:p>'
            '</office:text></office:body></office:document-content>',
      });
      expect(parse(odt, 'odt'), contains('Open document text'));
    });

    test('DOCX with another namespace prefix', () {
      final docx = zip({
        '[Content_Types].xml': '<Types/>',
        'word/document.xml':
            '<?xml version="1.0"?><x:document '
            'xmlns:x="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
            '<x:body><x:p><x:pPr><x:tabs><x:tab x:pos="100"/></x:tabs></x:pPr>'
            '<x:r><x:t>Prefixed</x:t><x:tab/><x:t>text</x:t></x:r></x:p></x:body></x:document>',
      });
      expect(parse(docx, 'docx'), 'Prefixed\ttext');
    });

    test('PPTX, PPT, EPUB', () {
      expect(parse(fixture('deck.pptx'), 'pptx').trim(), isNotEmpty);
      expect(parse(fixture('legacy.ppt'), 'ppt').trim(), isNotEmpty);
      final epub = zip({
        'mimetype': 'application/epub+zip',
        'META-INF/container.xml':
            '<?xml version="1.0"?><container><rootfiles>'
            '<rootfile full-path="OEBPS/content.opf"/></rootfiles></container>',
        'OEBPS/content.opf':
            '<?xml version="1.0"?><package><manifest>'
            '<item id="c1" href="ch1.xhtml"/></manifest>'
            '<spine><itemref idref="c1"/></spine></package>',
        'OEBPS/ch1.xhtml':
            '<html><body><div>Chapter one text</div></body></html>',
      });
      expect(parse(epub, 'epub'), contains('Chapter one text'));
    });
  });

  group('PDF to Word layout', () {
    Uint8List samplePdf() {
      final doc = PdfDocument();
      doc.pageSettings.margins.all = 0;
      doc.pageSettings.size = const Size(612, 792);
      final p1 = doc.pages.add();
      final g = p1.graphics;
      final title = PdfStandardFont(
        PdfFontFamily.helvetica,
        20,
        style: PdfFontStyle.bold,
      );
      final body = PdfStandardFont(PdfFontFamily.timesRoman, 11);
      // Centred bold title.
      final tw = title.measureString('Annual Report').width;
      g.drawString(
        'Annual Report',
        title,
        bounds: Rect.fromLTWH((612 - tw) / 2, 72, tw + 2, 26),
      );
      // A paragraph of three lines.
      for (var i = 0; i < 3; i++) {
        g.drawString(
          'This is line ${i + 1} of the first paragraph of the report text.',
          body,
          bounds: Rect.fromLTWH(72, 130 + i * 14.0, 468, 14),
        );
      }
      // A 3 x 3 grid of aligned cells.
      for (var r = 0; r < 3; r++) {
        for (var c = 0; c < 3; c++) {
          g.drawString(
            r == 0 ? 'Head${c + 1}' : 'R${r}C${c + 1}',
            body,
            bounds: Rect.fromLTWH(72 + c * 160.0, 260 + r * 18.0, 120, 14),
          );
        }
      }
      // Page 2: landscape.
      final sec = doc.sections!.add();
      sec.pageSettings.size = const Size(612, 792);
      sec.pageSettings.orientation = PdfPageOrientation.landscape;
      sec.pageSettings.margins.all = 0;
      final p2 = sec.pages.add();
      p2.graphics.drawString(
        'Second page',
        PdfStandardFont(PdfFontFamily.courier, 14, style: PdfFontStyle.italic),
        bounds: const Rect.fromLTWH(60, 60, 300, 20),
      );
      final out = Uint8List.fromList(doc.saveSync());
      doc.dispose();
      return out;
    }

    String documentXml(Uint8List docx) => utf8.decode(
      ZipDecoder().decodeBytes(docx).findFile('word/document.xml')!.content
          as List<int>,
    );

    test('font names map to Word fonts', () {
      expect(
        PdfLayout.mapFont('ABCDEF+TimesNewRomanPS-BoldMT'),
        'Times New Roman',
      );
      expect(PdfLayout.mapFont('Helvetica-Bold'), 'Arial');
      expect(PdfLayout.mapFont('Arial,Italic'), 'Arial');
      expect(PdfLayout.mapFont('Courier'), 'Courier New');
      expect(PdfLayout.mapFont('Calibri-Light'), 'Calibri Light'); // v1.0.17
      expect(PdfLayout.mapFont('XYZABC+OpenSans-Regular'), 'Open Sans');
      expect(PdfLayout.mapFont('SomeCustomFace'), 'Some Custom Face');
      expect(PdfLayout.mapFont(''), 'Calibri');
    });

    test('pages, sizes, fonts, alignment and tables', () {
      final pages = PdfLayout.extract(samplePdf());
      expect(pages.length, 2);
      expect(pages[0].width, closeTo(612, 1));
      expect(pages[0].height, closeTo(792, 1));
      expect(pages[1].width, greaterThan(pages[1].height));

      final built = [
        for (final p in pages)
          PdfLayout.buildPage(PageJob(p, null, PdfWordMode.layout)),
      ];
      final p1 = built[0];
      expect(p1.exact, isFalse);
      final paras = p1.blocks.whereType<LPara>().toList();
      final titlePara = paras.firstWhere(
        (p) => p.runs.any((r) => r.text.contains('Annual Report')),
      );
      expect(titlePara.align, 'center');
      final titleRun = titlePara.runs.firstWhere(
        (r) => r.text.contains('Annual'),
      );
      expect(titleRun.bold, isTrue);
      expect(titleRun.size, closeTo(20, 1.5));
      expect(titleRun.font, 'Arial');
      // The three body lines stay one paragraph with their line breaks.
      final bodyPara = paras.firstWhere(
        (p) => p.runs.any((r) => r.text.contains('line 1')),
      );
      final bodyText = bodyPara.runs.map((r) => r.text).join();
      expect(bodyText, contains('line 1'));
      expect(bodyText, contains('\n'));
      expect(bodyText, contains('line 3'));
      expect(bodyPara.runs.first.font, 'Times New Roman');
      expect(bodyPara.line, closeTo(14, 1.5));
      // The grid became a real table.
      final table = p1.blocks.whereType<LTable>().single;
      expect(table.rows.length, 3);
      expect(table.colWidths.length, 3);
      expect(table.rows[1].map((c) => c.map((r) => r.text).join()).toList(), [
        'R1C1',
        'R1C2',
        'R1C3',
      ]);
      final p2 = built[1];
      final r2 = p2.blocks.whereType<LPara>().first.runs.first;
      expect(r2.italic, isTrue);
      expect(r2.font, 'Courier New');

      final docx = DocxLayoutWriter.build(built, title: 'Sample');
      final dump = Platform.environment['DOCX_DUMP'];
      if (dump != null) File(dump).writeAsBytesSync(docx);
      final xml = documentXml(docx);
      expect('<w:sectPr>'.allMatches(xml).length, 2);
      expect(xml, contains('w:w="12240" w:h="15840"'));
      expect(xml, contains('w:orient="landscape"'));
      expect(xml, contains('<w:type w:val="nextPage"/>'));
      expect(xml, contains('<w:jc w:val="center"/>'));
      expect(xml, contains('<w:tbl>'));
      expect(xml, contains('w:ascii="Times New Roman"'));
      expect(xml, contains('<w:b/>'));
      expect(xml, contains('<w:i/>'));
      // The text reads back through the app's own Word reader.
      final f = File('${Directory.systemTemp.path}/layout_test.docx')
        ..writeAsBytesSync(docx);
      final text = DocumentParserService.parseFile(f.path, 'docx').join('\n');
      expect(text, contains('Annual Report'));
      expect(text, contains('R2C3'));
      expect(text, contains('Second page'));
      f.deleteSync();
    });

    test('pictures are found on the rendered page and colours read', () {
      // A 300x300 pt page at 1 px/pt: a red block (picture) and blue text.
      final im = img.Image(width: 300, height: 300);
      img.fill(im, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(
        im,
        x1: 150,
        y1: 150,
        x2: 250,
        y2: 230,
        color: img.ColorRgb8(220, 30, 30),
      );
      img.fillRect(
        im,
        x1: 20,
        y1: 20,
        x2: 90,
        y2: 30,
        color: img.ColorRgb8(20, 60, 200),
      );
      const word = PWord('Blue', Rect.fromLTRB(20, 20, 90, 30), size: 10);
      final regs = PdfLayout.regions(im, 1, const [word]);
      final pics = regs.where((r) => !r.thin).toList();
      expect(pics.length, 1);
      expect(pics.single.r.left, closeTo(150, 5));
      expect(pics.single.r.width, closeTo(100, 8));
      final c = PdfLayout.inkColor(im, 1, word.r, 0xFFFFFF)!;
      expect((c >> 16) & 0xFF, lessThan(80));
      expect(c & 0xFF, greaterThan(150));

      final page = PdfLayout.layoutPage(
        const PPage(300, 300, [word]),
        raster: im,
        scale: 1,
        regions: regs,
      );
      expect(page.images.length, 1);
      expect(page.images.single.x, closeTo(149, 5));
      final run = page.blocks.whereType<LPara>().single.runs.single;
      expect(run.color, isNotNull);
      final xml = documentXml(DocxLayoutWriter.build([page]));
      expect(xml, contains('<wp:anchor'));
      expect(xml, contains('relativeFrom="page"'));
      expect(xml, contains('<w:color w:val='));
    });

    test('keep exact look: full-page picture with hidden text', () {
      final pages = PdfLayout.extract(samplePdf());
      final p = pages.first;
      final im = img.Image(width: 612, height: 792);
      img.fill(im, color: img.ColorRgb8(255, 255, 255));
      final png = Uint8List.fromList(img.encodePng(im));
      final page = PdfLayout.buildPage(PageJob(p, png, PdfWordMode.exact));
      expect(page.exact, isTrue);
      expect(page.images.single.behind, isTrue);
      expect(page.images.single.width, closeTo(612, 1));
      expect(page.hiddenText, contains('Annual Report'));
      final docx = DocxLayoutWriter.build([page]);
      final arc = ZipDecoder().decodeBytes(docx);
      expect(arc.findFile('word/media/image1.jpeg'), isNotNull);
      final xml = documentXml(docx);
      expect(xml, contains('behindDoc="1"'));
      expect(xml, contains('<w:vanish/>'));
      expect(xml, contains('w:top="0"'));
      final ct = utf8.decode(
        arc.findFile('[Content_Types].xml')!.content as List<int>,
      );
      expect(ct, contains('image/jpeg'));
    });

    test('a scanned page (no text) is kept as a picture in layout mode', () {
      const scan = PPage(200, 300, []);
      final im = img.Image(width: 200, height: 300);
      img.fill(im, color: img.ColorRgb8(240, 240, 240));
      final page = PdfLayout.buildPage(
        PageJob(
          scan,
          Uint8List.fromList(img.encodePng(im)),
          PdfWordMode.layout,
        ),
      );
      expect(page.exact, isTrue);
      // Without a rendering it is an empty page, not a crash.
      final none = PdfLayout.buildPage(
        const PageJob(scan, null, PdfWordMode.layout),
      );
      expect(none.exact, isFalse);
      expect(DocxLayoutWriter.build([none]), isNotEmpty);
    });
  });
}
