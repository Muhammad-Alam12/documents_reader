// v1.0.11: files that arrive without a usable extension or with the wrong
// one (Android "Open with" / share URIs, WhatsApp and Drive downloads, bank
// statements saved as ".xls" HTML), zips written with Windows paths, and
// the import of such files from the picker.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:docu_ai/app/data/repositories/document_repository.dart';
import 'package:docu_ai/app/modules/viewer/sheet_grid.dart';
import 'package:docu_ai/app/modules/viewer/slide_deck_view.dart';
import 'package:docu_ai/app/services/file_manager_service.dart';
import 'package:docu_ai/app/services/office/doc_reader.dart';
import 'package:docu_ai/app/services/office/format_sniffer.dart';
import 'package:docu_ai/app/services/office/spreadsheet_reader.dart';
import 'package:docu_ai/app/services/office/pptx_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'support/harness.dart';

Uint8List fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

Uint8List zipWithBackslashes(Uint8List src) {
  final a = ZipDecoder().decodeBytes(src);
  final out = Archive();
  for (final f in a.files) {
    if (!f.isFile) continue;
    out.addFile(
      ArchiveFile(
        f.name.replaceAll('/', '\\').toLowerCase(),
        f.size,
        f.content as List<int>,
      ),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(out));
}

void main() {
  group('format sniffer', () {
    test('office containers by content, whatever the name', () {
      expect(FormatSniffer.detect(fixture('book.xlsx')), 'xlsx');
      expect(FormatSniffer.detect(fixture('deck.pptx')), 'pptx');
      expect(FormatSniffer.detect(fixture('legacy.xls')), 'xls');
      expect(FormatSniffer.detect(fixture('legacy.ppt')), 'ppt');
      expect(FormatSniffer.detect(fixture('objstm.pdf')), 'pdf');
      expect(FormatSniffer.detect(fixture('v_prefix.pdf')), 'pdf');
    });
    test('MIME type and text', () {
      final csv = Uint8List.fromList(utf8.encode('a,b\n1,2\n'));
      expect(FormatSniffer.detect(csv, mime: 'text/csv'), 'csv');
      expect(FormatSniffer.detect(csv), 'txt');
      final html = Uint8List.fromList(
        utf8.encode('<html><body><table><tr><td>x</td></tr></table>'),
      );
      expect(FormatSniffer.detect(html), 'html');
      expect(FormatSniffer.detect(html, hint: 'xls'), 'xls');
      expect(FormatSniffer.extForMime('application/vnd.ms-powerpoint'), 'ppt');
      expect(FormatSniffer.detect(Uint8List.fromList([0, 1, 2, 0])), isNull);
    });
  });

  group('readers by content', () {
    test('.xlsx named .xls, .xls named .xlsx, .pptx with Windows paths', () {
      expect(
        SpreadsheetReader.read(fixture('book.xlsx'), 'xls').sheets,
        isNotEmpty,
      );
      expect(
        SpreadsheetReader.read(fixture('legacy.xls'), 'xlsx').sheets,
        isNotEmpty,
      );
      final wb = SpreadsheetReader.read(
        zipWithBackslashes(fixture('book.xlsx')),
        'xlsx',
      );
      expect(wb.toSections().join(), contains('Region'));
      final deck = PptxReader.read(zipWithBackslashes(fixture('deck.pptx')));
      expect(deck.slides, hasLength(3));
    });
    test('HTML table saved as .xls (bank statement)', () {
      final b = Uint8List.fromList(
        utf8.encode('''
<html><body><table border=1>
<tr><th colspan=2>Statement</th></tr>
<tr><td>Date</td><td>Amount</td></tr>
<tr><td>01/11/2026</td><td>1,500.00</td></tr>
</table></body></html>'''),
      );
      final wb = SpreadsheetReader.read(b, 'xls');
      final s = wb.sheets.single;
      expect(s.cell(0, 0), 'Statement');
      expect(s.merges, hasLength(1));
      expect(s.cell(2, 1), '1,500.00');
    });
    test('Excel 2003 XML spreadsheet', () {
      final b = Uint8List.fromList(
        utf8.encode('''<?xml version="1.0"?>
<Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet"
 xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">
 <Worksheet ss:Name="Report"><Table>
  <Row><Cell ss:MergeAcross="1"><Data ss:Type="String">Title</Data></Cell></Row>
  <Row><Cell><Data ss:Type="String">Qty</Data></Cell><Cell><Data ss:Type="Number">42</Data></Cell></Row>
 </Table></Worksheet></Workbook>'''),
      );
      final s = SpreadsheetReader.read(b, 'xls').sheets.single;
      expect(s.name, 'Report');
      expect(s.cell(1, 1), '42');
      expect(s.merges, hasLength(1));
    });
    test('legacy Word 97-2003 .doc text', () {
      final pages = DocReader.read(fixture('legacy.doc'));
      expect(pages.join('\n'), contains('I am a test document'));
      expect(FormatSniffer.detect(fixture('legacy.doc')), 'doc');
    });
    test('tab-separated text named .xls', () {
      final b = Uint8List.fromList(utf8.encode('Name\tQty\nPen\t3\n'));
      final s = SpreadsheetReader.read(b, 'xls').sheets.single;
      expect(s.cell(1, 0), 'Pen');
      expect(s.cell(1, 1), '3');
    });
  });

  testWidgets('import: names without an extension open in the right viewer', (
    t,
  ) async {
    final h = Harness(t, 'v1011');
    await h.boot(size: const Size(412, 915));
    final repo = Get.find<DocumentRepository>();

    // A spreadsheet the picker names "document" (no extension).
    h.fp.next = () => [ContentFile('document', fixture('book.xlsx'))];
    await h.tapText('Import', rounds: 6);
    await h.waitFor(() => Get.currentRoute == '/viewer', what: 'xlsx viewer');
    await h.waitFor(() => h.has(find.byType(SheetGrid)), what: 'grid');
    if (!await h.seeText('Region')) h.fail('grid cell text');
    if (!repo.docs.any((d) => d.name == 'document.xlsx')) {
      h.fail('saved as document.xlsx');
    }
    await h.home();

    // A presentation named "Slides 12".
    h.fp.next = () => [ContentFile('Slides 12', fixture('deck.pptx'))];
    await h.tapText('Import', rounds: 6);
    await h.waitFor(() => h.has(find.byType(SlideDeckView)), what: 'slides');
    if (!await h.seeText('Slide 1 / 3')) h.fail('slide counter');
    await h.home();

    // Files handed over by another app: imported once, reused after.
    final files = Get.find<FileManagerService>();
    String cacheCopy(String name, Uint8List b) {
      final dir = Directory.systemTemp.createTempSync('incoming');
      final f = File('${dir.path}/$name')..writeAsBytesSync(b);
      return f.path;
    }

    // Runs app code in the test's zone and pumps until it is done.
    Future<T?> drive<T>(Future<T> Function() f) async {
      var done = false;
      T? out;
      f().then(
        (v) {
          out = v;
          done = true;
        },
        onError: (Object e) {
          h.fail('$e');
          done = true;
        },
      );
      for (var i = 0; i < 100 && !done; i++) {
        await h.settle(1);
      }
      if (!done) h.fail('timed out');
      return out;
    }

    final a = await drive(
      () => files.importIncoming(
        cacheCopy('report', fixture('legacy.xls')),
        'report',
        mime: 'application/vnd.ms-excel',
      ),
    );
    final b = await drive(
      () => files.importIncoming(
        cacheCopy('report', fixture('legacy.xls')),
        'report',
        mime: 'application/vnd.ms-excel',
      ),
    );
    if (a == null || a.ext != 'xls') h.fail('incoming xls imported');
    if (b?.id != a?.id) h.fail('same file opened twice is not duplicated');
    final none = await drive(
      () => files.importIncoming(
        cacheCopy('blob', Uint8List.fromList([0, 1, 2, 3, 0])),
        'blob',
      ),
    );
    if (none != null) h.fail('unknown binary refused');
    final errs = List<String>.from(h.errors);
    await h.tearDown();
    print('[v1011] ERRORS (${errs.length}):\n${errs.join('\n')}');
    expect(errs, isEmpty);
  });
}
