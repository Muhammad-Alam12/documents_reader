// v1.0.9: spreadsheet grid, slide viewer (PPTX + legacy PPT), compressed
// PDF repair, splash + onboarding, and the ads rules / Ads settings screen.
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:typed_data';

import 'package:docu_ai/app/core/config/ads_config.dart';
import 'package:docu_ai/app/data/repositories/document_repository.dart';
import 'package:docu_ai/app/modules/viewer/sheet_grid.dart';
import 'package:docu_ai/app/modules/viewer/slide_deck_view.dart';
import 'package:docu_ai/app/services/ads_service.dart';
import 'package:docu_ai/app/services/office/ppt_reader.dart';
import 'package:docu_ai/app/services/office/pptx_reader.dart';
import 'package:docu_ai/app/services/office/sheet_model.dart';
import 'package:docu_ai/app/services/office/slide_model.dart';
import 'package:docu_ai/app/services/office/spreadsheet_reader.dart';
import 'package:docu_ai/app/services/pdf_repair.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'support/harness.dart';

Uint8List fixture(String name) =>
    File('test/fixtures/$name').readAsBytesSync();

void main() {
  group('spreadsheet reader', () {
    test('xlsx: sheets, values, dates, merges, widths', () {
      final wb = SpreadsheetReader.read(fixture('book.xlsx'), 'xlsx');
      expect(wb.sheets.map((s) => s.name), ['Sales', 'Notes']);
      final s = wb.sheets.first;
      expect(s.cell(0, 0), 'Region');
      expect(s.cell(2, 2), '34.5');
      expect(s.cell(2, 9), '2026-11-26');
      expect(s.merges.single.firstCol, 5);
      expect(s.merges.single.colSpan, 3);
      expect(s.colWidths[0], greaterThan(150));
      expect(wb.sheets[1].cell(39, 26), 'far');
      expect(wb.sheets[1].cell(4, 2), 'TRUE');
    });

    test('xls (BIFF8): shared strings, numbers, dates, merges', () {
      final wb = SpreadsheetReader.read(fixture('legacy.xls'), 'xls');
      expect(wb.sheets.map((s) => s.name), ['Legacy', 'Second']);
      final s = wb.sheets.first;
      expect(s.cell(0, 0), 'Name');
      expect(s.cell(1, 1), '1.5');
      expect(s.cell(2, 3), '2026-01-02');
      expect(s.merges.single.rowSpan, 2);
      expect(wb.sheets[1].cell(4, 2), '12345678');
    });

    test('csv with semicolons', () {
      final wb = SpreadsheetReader.read(fixture('semicolon.csv'), 'csv');
      expect(wb.sheets.single.cell(0, 2), 'c');
      expect(wb.sheets.single.cell(3, 0), 'x;y');
    });

    test('column letters and cell references', () {
      expect(columnLetters(0), 'A');
      expect(columnLetters(25), 'Z');
      expect(columnLetters(26), 'AA');
      expect(columnLetters(701), 'ZZ');
      expect(parseCellRef(r'$C$12'), (11, 2));
    });
  });

  group('slides reader', () {
    test('pptx: size, placeholders inherit layout boxes, picture', () {
      final d = PptxReader.read(fixture('deck.pptx'));
      expect(d.slides, hasLength(3));
      expect(d.width, 720);
      final title = d.slides[1].shapes.first;
      expect(title.paragraphs.first.text, 'Bullets');
      expect(title.y, lessThan(60)); // layout title box, not the body box
      final body = d.slides[1].shapes[1];
      expect(body.paragraphs.every((p) => p.bullet), isTrue);
      expect(
        d.slides[2].shapes.any((s) => s.kind == SlideShapeKind.picture),
        isTrue,
      );
    });

    test('pptx: fills, groups, tables, background', () {
      final d = PptxReader.read(fixture('rich.pptx'));
      final s = d.slides.single;
      expect(s.background, 0xFFF5F5DC);
      expect(s.shapes.any((x) => x.fill == 0xFF1E40AF), isTrue);
      expect(s.shapes.any((x) => x.kind == SlideShapeKind.table), isTrue);
      expect(s.plainText, contains('In group'));
    });

    test('legacy ppt: text per slide and pictures', () {
      final d = PptReader.read(fixture('legacy.ppt'));
      expect(d.textOnly, isTrue);
      expect(d.slides.length, greaterThan(10));
      expect(d.slides.first.plainText, contains('How To Use PowerPoint'));
      expect(d.looseImages, isNotEmpty);
      // Real JPEG / PNG data.
      final b = d.looseImages.first;
      expect(
        (b[0] == 0xFF && b[1] == 0xD8) || (b[0] == 0x89 && b[1] == 0x50),
        isTrue,
      );
    });

    test('broken files fail with a FormatException', () {
      expect(
        () => PptReader.read(Uint8List.fromList(List.filled(600, 7))),
        throwsFormatException,
      );
      expect(
        () => SpreadsheetReader.read(fixture('deck.pptx'), 'xls'),
        throwsFormatException,
      );
    });
  });

  group('compressed PDF repair', () {
    String open(Uint8List b) {
      final d = sf.PdfDocument(inputBytes: b);
      final t = sf.PdfTextExtractor(d).extractText(startPageIndex: 0);
      d.dispose();
      return t;
    }

    for (final f in ['v_badstart.pdf', 'v_shift.pdf']) {
      test('$f: fails as is, opens after rebuild', () {
        final b = fixture(f);
        expect(() => open(b), throwsA(anything));
        final fixed = PdfRepair.rebuild(b)!;
        expect(open(fixed), contains('Page 1 hello compressed world'));
      });
    }

    for (final f in ['objstm.pdf', 'v_prefix.pdf', 'v_trailjunk.pdf']) {
      test('$f: rebuilt copy still opens', () {
        expect(
          open(PdfRepair.rebuild(fixture(f))!),
          contains('Page 1 hello compressed world'),
        );
      });
    }
  });

  group('ad rules', () {
    test('remote JSON parses every key', () {
      final r = AdRules.fromJson({
        'enabled': false,
        'placements': {'banner_home': false, 'bad': 'x'},
        'interstitial_every': 4,
        'interstitial_every_overrides': {'interstitial_chat_send': 6},
        'interstitial_cooldown_seconds': 30,
        'app_open_cooldown_seconds': 90,
      });
      expect(r.enabled, isFalse);
      expect(r.placements, {'banner_home': false});
      expect(r.interstitialEvery, 4);
      expect(r.interstitialEveryOverrides['interstitial_chat_send'], 6);
      expect(r.interstitialCooldownSeconds, 30);
      expect(r.appOpenCooldownSeconds, 90);
    });

    test('sample config/ads_config.json names every placement', () {
      final j = File('config/ads_config.json').readAsStringSync();
      for (final p in AdPlacement.values) {
        expect(j, contains('"${p.key}"'), reason: p.key);
      }
    });
  });

  testWidgets('app: onboarding, grid, slides, repaired PDF, ads screen', (
    t,
  ) async {
    final h = Harness(t, 'v109')..intro = true;
    await h.boot(size: const Size(412, 915));
    final s = Get.find<StorageService>();

    // ---- splash -> onboarding (first launch)
    await h.waitFor(
      () => Get.currentRoute == '/onboarding',
      what: 'onboarding after splash',
    );
    if (!await h.seeText('Read every document')) h.fail('onboarding 1');
    await h.tapText('Next');
    if (!await h.seeText('Scan and extract text')) h.fail('onboarding 2');
    await h.tapText('Next');
    if (!await h.seeText('Understand it with AI')) h.fail('onboarding 3');
    await h.tapText('Get started');
    await h.waitFor(() => Get.currentRoute == '/', what: 'home after intro');
    if (!s.onboardingDone) h.fail('onboarding flag not saved');

    // ---- spreadsheet grid
    final repo = Get.find<DocumentRepository>();
    h.fp.next = () => [ContentFile('book.xlsx', fixture('book.xlsx'))];
    await h.tapText('Import', rounds: 6);
    await h.waitFor(() => Get.currentRoute == '/viewer', what: 'xlsx viewer');
    await h.waitFor(() => h.has(find.byType(SheetGrid)), what: 'grid');
    if (!await h.seeText('Region')) h.fail('grid cell text');
    if (!h.hasText('A') || !h.hasText('B')) h.fail('column letters');
    await h.tapText('Notes');
    if (!await h.seeText('Hello')) h.fail('second sheet');
    await h.tapTip('Show as text');
    if (!await h.seeTextContaining('Sheet: Sales')) h.fail('text view');
    await h.home();

    // ---- legacy xls grid
    h.fp.next = () => [ContentFile('legacy.xls', fixture('legacy.xls'))];
    await h.tapText('Import', rounds: 6);
    await h.waitFor(() => h.has(find.byType(SheetGrid)), what: 'xls grid');
    if (!await h.seeText('merged xls')) h.fail('xls merged cell');
    await h.home();

    // ---- slides (pptx, then legacy ppt)
    h.fp.next = () => [ContentFile('deck.pptx', fixture('deck.pptx'))];
    await h.tapText('Import', rounds: 6);
    await h.waitFor(() => h.has(find.byType(SlideDeckView)), what: 'slides');
    if (!await h.seeText('Slide 1 / 3')) h.fail('slide counter');
    if (!h.hasText('DocuAI Deck')) h.fail('slide title');
    await h.tapTip('Next slide');
    if (!await h.seeText('Slide 2 / 3')) h.fail('next slide');
    await h.home();
    h.fp.next = () => [ContentFile('legacy.ppt', fixture('legacy.ppt'))];
    await h.tapText('Import', rounds: 6);
    await h.waitFor(() => h.has(find.byType(SlideDeckView)), what: 'ppt');
    if (!await h.seeTextContaining('Older PowerPoint file')) {
      h.fail('ppt notice');
    }
    if (!h.hasTextContaining('How To Use PowerPoint')) h.fail('ppt text');
    await h.home();

    // ---- compressed PDF with a broken cross-reference opens (repaired)
    h.fp.next = () => [ContentFile('compressed.pdf', fixture('v_shift.pdf'))];
    await h.tapText('Import', rounds: 6);
    await h.waitFor(() => Get.currentRoute == '/reader', what: 'reader');
    await h.waitFor(
      () =>
          repo.docs.any((d) => d.name == 'compressed.pdf' && d.pageCount == 5),
      what: 'repaired PDF loaded with 5 pages',
    );
    if (h.hasText('Can\'t open this PDF')) h.fail('compressed PDF error');
    await h.home();

    // ---- Ads settings screen: every placement listed, switches persist
    await h.tab('Settings');
    await h.tapText('Ads settings', rounds: 8);
    await h.waitFor(() => Get.currentRoute == '/ads-settings', what: 'ads');
    if (!await h.seeText('Show ads')) h.fail('master switch');
    for (final p in AdPlacement.values) {
      if (!await h.seeText(p.label)) h.fail('placement ${p.key} not listed');
    }
    final ads = AdsService.to;
    await h.tapText(AdPlacement.bannerHome.label);
    if (ads.local[AdPlacement.bannerHome.key] != false) {
      h.fail('banner_home switch not saved');
    }
    if (s.read<Map>('ads_placements')?['banner_home'] != false) {
      h.fail('placement not persisted');
    }
    await h.tapText('Show ads');
    if (ads.master.value) h.fail('master switch');
    expect(ads.isOn(AdPlacement.interstitialScan), isFalse);
    await h.tapText('Show ads');
    expect(ads.isOn(AdPlacement.interstitialScan), isTrue);
    expect(ads.everyFor(AdPlacement.interstitialScan), 3);

    // ---- second start: splash goes straight to Home
    await h.restart();
    await h.waitFor(() => Get.currentRoute == '/', what: 'home on restart');

    final errs = List<String>.from(h.errors);
    await h.tearDown();
    print('[v109] ERRORS (${errs.length}):\n${errs.join('\n')}');
    expect(errs, isEmpty);
  });
}
