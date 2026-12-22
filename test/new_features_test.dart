// v1.0.12 journeys: Scan bill to Excel (photo -> OCR -> AI -> edit ->
// .xlsx in the library -> preview), the file converter from Tools, and the
// Privacy Policy / Terms pages from Settings. Native parts (ML Kit, image
// picker, Groq) are the harness mocks.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:docu_ai/app/data/repositories/document_repository.dart';
import 'package:docu_ai/app/routes/app_routes.dart';
import 'package:docu_ai/app/services/converter_service.dart';
import 'package:docu_ai/app/services/file_manager_service.dart';
import 'package:docu_ai/app/services/office/docx_writer.dart';
import 'package:docu_ai/app/services/office/spreadsheet_reader.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'support/harness.dart';

void main() {
  testWidgets('scan bill to Excel: photo -> AI -> edit -> xlsx', (t) async {
    final h = Harness(t, 'bill');
    await h.boot(size: const Size(412, 915));
    Get.find<StorageService>().userApiKey = 'test-key';
    final photo = File(p.join(h.dir, 'bill.png'))..writeAsBytesSync(makePng());
    h.ip.images = [photo.path];

    await h.tapText('Bill to Excel');
    expect(h.hasText('Scan bill to Excel'), isTrue);
    await h.tapText('Choose a photo');
    // AI consent, then the editable bill.
    await h.waitFor(() => h.hasText('Send to AI'), what: 'AI consent');
    await h.tapText('Send to AI');
    await h.waitFor(() => h.hasText('Check the bill'), what: 'bill editor');
    expect(find.widgetWithText(TextField, 'City Mart'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Milk 1L'), findsOneWidget);
    // Edit a cell before saving.
    await t.enterText(find.widgetWithText(TextField, 'Bread'), 'Brown bread');
    await h.settle();
    await h.tapText('Create Excel file');
    await h.waitFor(() => h.hasText('Excel file ready'), what: 'xlsx saved');

    final repo = Get.find<DocumentRepository>();
    final x = repo.docs.firstWhere((d) => d.ext == 'xlsx');
    expect(x.name, 'Bill - City Mart - 2026-11-27.xlsx');
    final s =
        SpreadsheetReader.read(
          File(x.path).readAsBytesSync(),
          'xlsx',
        ).sheets.single;
    final text = s.toText();
    expect(text, contains('City Mart'));
    expect(text, contains('Milk 1L\t2\t250\t500'));
    expect(text, contains('Brown bread\t1\t180\t180'));
    expect(text, contains('Items total\t680'));
    // Preview grid shows the saved sheet.
    expect(find.text('Milk 1L'), findsWidgets);

    // Survives a restart.
    await h.restart();
    expect(
      Get.find<DocumentRepository>().docs.where((d) => d.ext == 'xlsx').length,
      1,
    );
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('bill without AI falls back to the recognised lines', (t) async {
    final h = Harness(t, 'bill-raw');
    await h.boot(size: const Size(360, 800));
    final photo = File(p.join(h.dir, 'bill.png'))..writeAsBytesSync(makePng());
    h.ip.images = [photo.path];
    Get.toNamed(Routes.billScan);
    await h.settle();
    await h.tapText('Choose a photo');
    await h.waitFor(() => h.hasText('Check the bill'), what: 'bill editor');
    expect(h.hasTextContaining('AI is not set up'), isTrue);
    // "Invoice 42" -> description "Invoice", amount 42 (number at the end).
    expect(find.widgetWithText(TextField, 'Invoice'), findsOneWidget);
    await h.tapText('Create Excel file');
    await h.waitFor(() => h.hasText('Excel file ready'), what: 'xlsx saved');
    expect(
      Get.find<DocumentRepository>().docs.where((d) => d.ext == 'xlsx'),
      isNotEmpty,
    );
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('converter: Word to PDF from Tools', (t) async {
    final h = Harness(t, 'convert');
    await h.boot(size: const Size(412, 915));
    await t.runAsync(
      () => Get.find<FileManagerService>().addBytes(
        DocxWriter.build([
          const DocPara('Quarterly report', heading: 1),
          const DocPara('Sales went up.'),
        ]),
        'Report.docx',
      ),
    );
    await h.settle();
    Get.toNamed(Routes.tools);
    await h.settle();
    await h.tapText('Word to PDF');
    await h.waitFor(() => h.hasText('Choose from Documents'), what: 'step 1');
    await h.tapText('Choose from Documents');
    await h.tapText('Report.docx');
    await h.waitFor(() => h.hasText('Convert to PDF'), what: 'step 3');
    await h.tapText('Convert to PDF');
    await h.waitFor(
      () => h.hasText('Report.pdf'),
      what: 'converted',
      seconds: 30,
    );
    final repo = Get.find<DocumentRepository>();
    final pdf = repo.docs.firstWhere((d) => d.name == 'Report.pdf');
    expect(File(pdf.path).existsSync(), isTrue);
    expect(h.hasText('Save to device'), isTrue);
    expect(h.hasText('Share'), isTrue);
    await h.tapText('Share');
    expect(h.share.shared, isNotEmpty);
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('Settings: Privacy Policy and Terms open in the app', (t) async {
    final h = Harness(t, 'legal');
    await h.boot(size: const Size(360, 800));
    await h.tab('Settings');
    await h.tapText('Privacy Policy');
    await h.waitFor(() => h.hasTextContaining('Groq'), what: 'privacy text');
    expect(h.hasTextContaining('AdMob'), isTrue);
    expect(find.byTooltip('Open in browser'), findsOneWidget);
    await h.back();
    await h.tapText('Terms & Conditions');
    await h.waitFor(() => h.hasTextContaining('as is'), what: 'terms text');
    expect(h.errors, isEmpty);
    await h.tearDown();
  });

  testWidgets('converter service: every conversion makes a library file', (
    t,
  ) async {
    final h = Harness(t, 'convert-all');
    await h.boot(size: const Size(360, 800));
    final files = Get.find<FileManagerService>();
    final conv = Get.find<ConverterService>();
    Future<T> io<T>(Future<T> Function() f) async => (await t.runAsync(f)) as T;
    Uint8List fx(String n) => File('test/fixtures/$n').readAsBytesSync();

    final pdf = await io(() => files.addBytes(makePdf(pages: 2), 'Doc.pdf'));
    final xlsx = await io(() => files.addBytes(fx('book.xlsx'), 'Book.xlsx'));
    final xls = await io(() => files.addBytes(fx('legacy.xls'), 'Old.xls'));
    final csv = await io(
      () => files.addBytes(utf8.encode('a,b\n1,2\n'), 'Data.csv'),
    );
    final pptx = await io(() => files.addBytes(fx('deck.pptx'), 'Deck.pptx'));
    final ppt = await io(() => files.addBytes(fx('legacy.ppt'), 'Old.ppt'));
    final doc = await io(() => files.addBytes(fx('legacy.doc'), 'Old.doc'));
    final txt = await io(
      () => files.addBytes(utf8.encode('Hello\n\nWorld'), 'Note.txt'),
    );
    final png = await io(() => files.addBytes(makePng(), 'Photo.png'));
    final docx = await io(
      () => files.addBytes(
        DocxWriter.build([const DocPara('Hi there')]),
        'Letter.docx',
      ),
    );

    final cases = <(dynamic, ConvTarget, String)>[
      (pdf, ConvTarget.docx, 'Doc.docx'),
      (pdf, ConvTarget.xlsx, 'Doc.xlsx'),
      (pdf, ConvTarget.txt, 'Doc.txt'),
      (pdf, ConvTarget.images, 'Doc - page 1.png'),
      (pdf, ConvTarget.pptx, 'Doc.pptx'),
      (xlsx, ConvTarget.pdf, 'Book.pdf'),
      (xlsx, ConvTarget.csv, 'Book'),
      (xls, ConvTarget.pdf, 'Old.pdf'),
      (csv, ConvTarget.xlsx, 'Data.xlsx'),
      (csv, ConvTarget.pdf, 'Data.pdf'),
      (pptx, ConvTarget.pdf, 'Deck.pdf'),
      (ppt, ConvTarget.pdf, 'Old (1).pdf'),
      (doc, ConvTarget.pdf, 'Old (2).pdf'),
      (docx, ConvTarget.pdf, 'Letter.pdf'),
      (docx, ConvTarget.txt, 'Letter.txt'),
      (txt, ConvTarget.pdf, 'Note.pdf'),
      (txt, ConvTarget.docx, 'Note.docx'),
      (png, ConvTarget.pdf, 'Photo.pdf'),
    ];
    for (final (src, to, name) in cases) {
      final r = await io(() => conv.convert(src, to));
      expect(r.docs, isNotEmpty, reason: '${src.name} -> ${to.label}');
      expect(
        r.docs.first.name,
        startsWith(name),
        reason: '${src.name} -> ${to.label}',
      );
      for (final d in r.docs) {
        expect(File(d.path).lengthSync(), greaterThan(0));
      }
    }
    final pptOut = Get.find<DocumentRepository>().docs.firstWhere(
      (d) => d.name == 'Doc.pptx',
    );
    expect(
      ZipDecoder()
          .decodeBytes(File(pptOut.path).readAsBytesSync())
          .files
          .where((f) => f.name.startsWith('ppt/slides/slide'))
          .length,
      2,
    );
    expect(h.errors, isEmpty);
    await h.tearDown();
  });
}
