// v1.0.16: Convert to PowerPoint made black slides with black text.
//
// Android renders PDF pages with a transparent background when the page has
// no white fill of its own (PDFs made from Word or Excel, many exports).
// JPEG has no alpha, so those pixels became black, the page colour was read
// as black and the text (black) sat on it. These tests feed the slide
// builder exactly such a transparent page picture for a Word, a PDF and an
// Excel source and check the .pptx is white with dark text.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:docu_ai/app/services/convert/pdf_layout.dart';
import 'package:docu_ai/app/services/convert/pdf_to_pptx.dart';
import 'package:docu_ai/app/services/convert/rich/doc_fonts.dart';
import 'package:docu_ai/app/services/convert/rich/rich_pdf.dart';
import 'package:docu_ai/app/services/convert/rich/sheet_pdf.dart';
import 'package:docu_ai/app/services/office/docx_rich_reader.dart';
import 'package:docu_ai/app/services/office/pptx_reader.dart';
import 'package:docu_ai/app/services/office/pptx_writer.dart';
import 'package:docu_ai/app/services/office/styled_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List fx(String name) =>
    File('test/fixtures/v1014/$name').readAsBytesSync();

final kit = DocFontKit.fromProject();

/// A page picture as Android's renderer gives it: fully transparent where
/// the page has no fill of its own.
Uint8List transparentPage(PPage p) {
  final im = img.Image(
    width: (p.width * 1.5).round(),
    height: (p.height * 1.5).round(),
    numChannels: 4,
  );
  img.fill(im, color: img.ColorRgba8(0, 0, 0, 0));
  return Uint8List.fromList(img.encodePng(im));
}

Map<String, String> xmlParts(Uint8List pptx) {
  final arc = ZipDecoder().decodeBytes(pptx);
  return {
    for (final f in arc.files)
      if (f.isFile && f.name.endsWith('.xml'))
        f.name: utf8.decode(f.content as List<int>),
  };
}

Map<String, Uint8List> media(Uint8List pptx) {
  final arc = ZipDecoder().decodeBytes(pptx);
  return {
    for (final f in arc.files)
      if (f.isFile && f.name.startsWith('ppt/media/'))
        f.name: Uint8List.fromList(f.content as List<int>),
  };
}

const whiteBg =
    '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill>';

int lum(String hex) {
  final v = int.parse(hex, radix: 16);
  return (((v >> 16) & 0xFF) * 299 + ((v >> 8) & 0xFF) * 587 + (v & 0xFF) * 114) ~/
      1000;
}

void checkDeck(Uint8List pptx, {required bool expectText}) {
  final parts = xmlParts(pptx);
  // Master and layout: explicit white background.
  expect(parts['ppt/slideMasters/slideMaster1.xml'], contains(whiteBg));
  expect(parts['ppt/slideLayouts/slideLayout1.xml'], contains(whiteBg));
  // Theme: light bg1 (lt1 white), dark tx1 (dk1 black), mapped by clrMap.
  final theme = parts['ppt/theme/theme1.xml']!;
  expect(theme, contains('<a:dk1><a:srgbClr val="000000"/></a:dk1>'));
  expect(theme, contains('<a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>'));
  expect(
    parts['ppt/slideMasters/slideMaster1.xml'],
    contains('<p:clrMap bg1="lt1" tx1="dk1"'),
  );
  final slides = parts.keys.where((k) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(k));
  expect(slides, isNotEmpty);
  var runs = 0;
  for (final k in slides) {
    final x = parts[k]!;
    // Every slide states its own background, and it is not dark.
    final bg = RegExp(r'<p:bg><p:bgPr><a:solidFill><a:srgbClr val="([0-9A-F]{6})"/>')
        .firstMatch(x);
    expect(bg, isNotNull, reason: '$k has no explicit background');
    expect(lum(bg!.group(1)!), greaterThan(200), reason: '$k background is dark');
    // Every text run carries an explicit, dark colour.
    for (final m in RegExp(r'<a:rPr[^>]*>(.*?)</a:rPr>').allMatches(x)) {
      runs++;
      final c = RegExp(r'^<a:solidFill><a:srgbClr val="([0-9A-F]{6})"/>')
          .firstMatch(m.group(1)!);
      expect(c, isNotNull, reason: 'text run without a colour');
      expect(lum(c!.group(1)!), lessThan(140), reason: 'text run is light');
    }
  }
  if (expectText) expect(runs, greaterThan(0));
  // Page pictures are opaque and not black.
  for (final e in media(pptx).entries) {
    final im = img.decodeImage(e.value)!;
    if (im.hasAlpha) {
      for (final p in im) {
        expect(p.a, p.maxChannelValue, reason: '${e.key} has transparent pixels');
      }
    }
    var sum = 0, n = 0;
    for (final p in im) {
      sum += (p.r + p.g + p.b).toInt() ~/ 3;
      n++;
    }
    expect(sum / n, greaterThan(200), reason: '${e.key} is dark (alpha turned black)');
  }
  // The in-app slide viewer reads a white background too.
  final deck = PptxReader.read(pptx);
  for (final s in deck.slides) {
    expect(s.background == null || s.background == 0xFFFFFFFF, isTrue);
  }
}

void convertAll(Uint8List pdf) {
  final pages = PdfLayout.extract(pdf);
  expect(pages, isNotEmpty);
  for (final mode in PdfSlideMode.values) {
    final slides = [
      for (final p in pages.take(2))
        PdfToPptx.buildSlide(SlideJob(p, transparentPage(p), mode)),
    ];
    final out = PptxWriter.buildSlides(
      slides,
      widthPt: pages.first.width,
      heightPt: pages.first.height,
    );
    checkDeck(out, expectText: mode != PdfSlideMode.picture);
  }
}

void main() {
  group('v1.0.16 Convert to PowerPoint: white slides, dark text', () {
    test('Word -> PowerPoint (via its PDF) is white with dark text', () {
      convertAll(RichPdf.build(DocxRichReader.read(fx('styled.docx')), kit: kit));
    });

    test('PDF -> PowerPoint is white with dark text', () {
      convertAll(fx('styled.pdf'));
    });

    test('Excel -> PowerPoint (via its PDF) is white with dark text', () {
      convertAll(
        SheetPdf.build(StyledSheetReader.readXlsx(fx('styled.xlsx')), kit: kit),
      );
    });

    test('a transparent page picture is flattened onto white', () {
      final im = img.Image(width: 4, height: 1, numChannels: 4);
      im.setPixelRgba(0, 0, 0, 0, 0, 0); // transparent -> white
      im.setPixelRgba(1, 0, 0, 0, 0, 255); // black ink stays black
      im.setPixelRgba(2, 0, 255, 0, 0, 255); // red stays red
      im.setPixelRgba(3, 0, 0, 0, 0, 128); // half -> mid grey
      final out = PdfToPptx.onWhite(im);
      expect(out.hasAlpha, isFalse);
      expect([out.getPixel(0, 0).r, out.getPixel(0, 0).g], [255, 255]);
      expect(out.getPixel(1, 0).r, 0);
      expect([out.getPixel(2, 0).r, out.getPixel(2, 0).g], [255, 0]);
      expect(out.getPixel(3, 0).r, inInclusiveRange(120, 135));
    });

    test('a page with its own colour keeps it (editable mode)', () {
      final page = PdfLayout.extract(fx('styled.pdf')).first;
      final im = img.Image(width: page.width.round(), height: page.height.round());
      img.fill(im, color: img.ColorRgb8(255, 242, 204));
      final slide = PdfToPptx.buildSlide(
        SlideJob(page, Uint8List.fromList(img.encodePng(im)), PdfSlideMode.editable),
      );
      final x = xmlParts(PptxWriter.buildSlides([slide], widthPt: page.width, heightPt: page.height));
      // The page colour is read in 16 steps per channel (FFF2CC -> FFFFCC),
      // as before v1.0.16; it must stay that colour, not turn white/black.
      expect(x['ppt/slides/slide1.xml'], contains('<a:srgbClr val="FFFFCC"/>'));
    });
  });
}
