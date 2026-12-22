// End-to-end widget journeys over every route, sheet and dialog.
// Each configuration has its own file under test/journeys/ so `flutter test`
// runs them in parallel; every run has its own storage (see Harness).
// Run one:  flutter test test/journeys/journey_360x640_light_test.dart
// Screenshots: --dart-define=SHOTS=/some/dir (light + dark per config).
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docu_ai/app/core/constants/app_constants.dart';
import 'package:docu_ai/app/data/repositories/chat_repository.dart';
import 'package:docu_ai/app/data/repositories/document_repository.dart';
import 'package:docu_ai/app/modules/shell/shell_controller.dart';
import 'package:docu_ai/app/services/ai_service.dart';
import 'package:docu_ai/app/services/storage_service.dart';
import 'package:docu_ai/app/core/theme/app_icons.dart';
import 'package:docu_ai/app/widgets/document_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'harness.dart';

const shotsRoot = String.fromEnvironment('SHOTS');

class Cfg {
  final String name;
  final Size size;
  final double scale;
  const Cfg(this.name, this.size, [this.scale = 1.0]);
}

const configs = [
  Cfg('360x640', Size(360, 640)),
  Cfg('412x915', Size(412, 915)),
  Cfg('600x1024', Size(600, 1024)),
  Cfg('360x640@1.3', Size(360, 640), 1.3),
  Cfg('412x915@1.3', Size(412, 915), 1.3),
];

Finder inSheet(Finder f) =>
    find.descendant(of: find.byType(BottomSheet), matching: f);
Finder inDialog(Finder f) =>
    find.descendant(of: find.byType(Dialog), matching: f);

Future<void> consent(Harness h) async {
  // The dialog opens once the target screen has read the document, which
  // can be a few frames after the tap.
  for (var i = 0; i < 8 && !h.has(find.text('Send text to the AI?')); i++) {
    await h.settle(2);
  }
  if (h.has(find.text('Send text to the AI?'))) {
    await h.tap(inDialog(find.text('Send to AI')), what: 'consent Send');
  }
}

Future<void> docMore(Harness h, String name) async {
  final tile = find.ancestor(
    of: find.text(name),
    matching: find.byType(DocumentRow),
  );
  if (!h.has(tile)) await h.reveal(tile); // short lists on small screens
  if (!h.has(tile)) {
    h.fail('doc tile $name not found');
    return;
  }
  await h.tap(
    find.descendant(of: tile.first, matching: find.byIcon(AppIcons.more)),
    what: 'more on $name',
  );
}

/// Opens the ⋯ sheet of [name] and taps [item].
Future<void> docAction(Harness h, String name, String item) async {
  await docMore(h, name);
  if (!h.has(inSheet(find.text(item)))) {
    h.fail('action "$item" missing in sheet');
    await h.closeOverlays();
    return;
  }
  await h.tap(inSheet(find.text(item)), what: 'sheet $item', rounds: 10);
}

void expectRoute(Harness h, String r) {
  if (Get.currentRoute != r) {
    h.fail('expected route $r, got ${Get.currentRoute}');
  }
}

Future<void> journey(WidgetTester t, Cfg cfg, {required bool dark}) async {
  final shotDir =
      shotsRoot.isEmpty ? null : '$shotsRoot/${cfg.name}${dark ? '_dark' : ''}';
  final h = Harness(t, '${cfg.name}${dark ? ' dark' : ''}')..shotsDir = shotDir;
  await h.boot(
    size: cfg.size,
    scale: cfg.scale,
    dark: dark,
    fonts: shotDir != null,
  );
  final s = Get.find<StorageService>();
  final repo = Get.find<DocumentRepository>();

  // ------------------------------------------------------------ empty app
  expectRoute(h, '/');
  if (!await h.seeText('Documents you open will be listed here.')) {
    h.fail('home empty hint missing');
  }
  await h.shot('01_home_empty');
  await h.tab('Documents');
  if (!await h.seeText('No documents yet')) {
    h.fail('documents empty state missing');
  }
  await h.shot('02_documents_empty');
  await h.tab('Scan');
  await h.shot('03_scan');
  await h.tab('AI');
  if (!await h.seeTextContaining('AI is not set up')) {
    h.fail('AI not-configured banner missing');
  }
  await h.shot('04_ai_unconfigured');
  // AI action with no key -> clear message, no crash
  await h.tapText('Chat with a document');
  if (h.has(find.byType(BottomSheet))) {
    if (!h.has(inSheet(find.text('No documents yet')))) {
      h.fail('chat picker empty state');
    }
    await h.closeOverlays();
  }
  await h.tapText('Open Settings');
  if (Get.find<ShellController>().index.value != 4) {
    h.fail('Open Settings did not switch tab');
  }
  await h.shot('05_settings');

  // ---------------------------------------------------------- settings
  await h.tapText('Your name');
  await h.answerPrompt('Ada', ok: 'Save');
  if (!await h.seeText('Ada')) h.fail('name not shown');
  await h.tapText('Groq API key');
  await h.answerPrompt('test-key-1234', ok: 'Save');
  await h.settle(10);
  if (s.userApiKey != 'test-key-1234') h.fail('api key not saved');
  if (!await h.seeTextContaining('ending 1234')) {
    h.fail('key label not updated');
  }
  // test button with failing network
  aiMode = 'socket';
  await h.tapText('Test', rounds: 10);
  if (!await h.seeTextContaining('No internet connection')) {
    h.fail('Test (offline) gave no error');
  }
  aiMode = 'ok';
  await h.tapText('Test', rounds: 10);
  if (!await h.seeTextContaining('AI is working')) {
    h.fail('Test (ok) gave no confirmation');
  }
  await h.tapText('AI model');
  await h.answerPrompt('', ok: 'Save'); // empty = default
  await h.tapText('Default translation language');
  if (h.has(find.byType(BottomSheet))) {
    await t.enterText(inSheet(find.byType(TextField)), 'zzzz');
    await h.settle(3);
    if (!h.has(inSheet(find.text('No language matches')))) {
      h.fail('language search empty state');
    }
    await t.enterText(inSheet(find.byType(TextField)), 'fre');
    await h.settle(3);
    await h.tap(inSheet(find.text('French')), what: 'French');
  }
  if (s.targetLang != 'fr') h.fail('target language not saved');
  await h.tapText('Text recognition (OCR)');
  await h.shot('06_ocr_sheet');
  await h.tap(
    inSheet(find.textContaining('All languages')),
    what: 'All languages',
  );
  if (s.ocrScript != 'all') h.fail('ocr mode not saved');
  await h.tapText('Text recognition (OCR)');
  await h.tap(inSheet(find.textContaining('Latin')), what: 'Latin');
  for (final sw in [
    'Ask before sending text to AI',
    'Keep reading & chat history',
  ]) {
    await h.tapText(sw);
    await h.tapText(sw);
  }
  if (!s.askBeforeAi || !s.keepHistory) h.fail('switches not restored');
  for (final item in [
    'Delete chats & translation history',
    'Clear AI result cache',
  ]) {
    await h.tapText(item);
    if (!h.has(find.byType(AlertDialog))) h.fail('$item: no confirm');
    await h.tap(inDialog(find.text('Cancel')), what: 'cancel');
  }
  await h.tapText('Clear reading history');
  await h.tap(inDialog(find.text('Clear history')), what: 'confirm clear');
  await h.tapText('Clear text & thumbnail cache');
  await h.tapText('Error log', rounds: 6);
  await h.shot('07_error_log');
  await h.back();
  await h.tap(find.textContaining('About DocuAI'), what: 'About');
  if (!await h.seeText(AppConstants.version)) {
    h.fail('about version not ${AppConstants.version}');
  }
  await h.closeOverlays();
  // theme toggle
  await h.tapText('Dark');
  if (Get.isDarkMode != true) h.fail('dark mode not applied');
  await h.tapText(dark ? 'Dark' : 'Light');
  await h.tapText(dark ? 'Dark' : 'Light');
  await h.tapText('System');

  // AI tab must now show configured (reactive)
  await h.tab('AI');
  if (h.hasTextContaining('AI is not set up')) {
    h.fail('AI banner did not update after key set');
  }

  // -------------------------------------------------------------- import
  final pdf = makePdf();
  final png = makePng();
  h.fp.next =
      () => [
        ContentFile(
          'notes.txt',
          Uint8List.fromList(
            utf8.encode(
              'Hello DocuAI.\nThe quick brown fox (page 1).\nSecond line.',
            ),
          ),
        ),
      ];
  await h.tab('Home');
  if (!await h.seeTextContaining('Ada')) {
    h.fail('greeting does not include name');
  }
  await h.tapText('Import', rounds: 4);
  await h.waitFor(
    () => Get.currentRoute == '/viewer',
    what: 'viewer after import',
  );
  await h.waitFor(() => h.has(find.byType(SelectableText)), what: 'txt text');
  if (!await h.seeTextContaining('Hello DocuAI')) {
    h.fail('txt viewer shows no text');
  }
  await h.shot('08_viewer_txt');
  // viewer search + text size
  await h.type('fox');
  await h.settle(3);
  if (!await h.seeTextContaining('1 found')) h.fail('viewer search count');
  await h.tapTip('Text size');
  await h.tapText('Larger text');
  // On the Linux test host open_filex spawns xdg-open instead of using a
  // channel, so only "no crash + honest message" is checked here.
  await h.tapTip('Open in app', rounds: 4);
  // To PDF
  await h.tapText('To PDF', rounds: 4);
  await h.waitFor(
    () => Get.currentRoute == '/reader',
    what: 'reader after To PDF',
  );
  await h.home();

  // multi import incl. unsupported
  h.fp.next =
      () => [
        ContentFile('report.pdf', pdf),
        ContentFile(
          'data.csv',
          Uint8List.fromList(utf8.encode('name,age\nAda,36\nAlan,41\n')),
        ),
        ContentFile('photo.png', png),
        ContentFile('virus.exe', Uint8List.fromList([1, 2, 3])),
        ContentFile('empty.txt', Uint8List(0)),
      ];
  await h.tab('Documents');
  await h.tapText('Import file', rounds: 4);
  await h.waitFor(() => repo.docs.length >= 6, what: 'multi import');
  // The summary toast follows the last file's index write.
  await h.waitFor(
    () => h.toasts.any((m) => m.contains('Not supported: virus.exe')),
    what: 'unsupported toast',
  );
  final names = repo.docs.map((d) => d.name).toList();
  for (final n in [
    'report.pdf',
    'data.csv',
    'photo.png',
    'notes.txt',
    'notes.pdf',
  ]) {
    if (!names.contains(n)) h.fail('library missing $n (has $names)');
  }
  await h.shot('09_documents_list');

  // double tap on import must not open two pickers / import twice
  Get.closeAllSnackbars(); // the import toast may cover the button
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
  final release = Completer<void>();
  h.fp
    ..opened = 0
    ..hold = release.future
    ..next = () => [];
  final importAt = t.getCenter(find.text('Import file'));
  await t.tap(find.text('Import file'));
  await h.settle(2);
  // A second tap at the same spot while the picker is still open.
  await t.tapAt(importAt);
  await h.settle(2);
  release.complete();
  h.fp.hold = null;
  await h.settle(4);
  if (h.fp.opened != 1) {
    h.fail('double tap import opened picker ${h.fp.opened} times');
  }

  // filters / search / sort / grid
  for (final f in [
    'PDF',
    'Sheets',
    'Images',
    'Word',
    'Slides',
    'Text & eBooks',
    'All',
  ]) {
    await h.tap(find.widgetWithText(ChoiceChip, f), what: 'filter $f');
  }
  await h.tap(find.widgetWithText(ChoiceChip, 'Slides'), what: 'filter Slides');
  if (!await h.seeText('No matches')) h.fail('filter empty state missing');
  await h.tap(find.widgetWithText(ChoiceChip, 'All'), what: 'filter All');
  await h.type('repo');
  await h.settle(3);
  if (!await h.seeText('report.pdf') || h.hasText('data.csv')) {
    h.fail('documents search wrong');
  }
  await h.type('nothing-like-this');
  await h.settle(3);
  if (!await h.seeText('No matches')) h.fail('search empty state');
  await h.type('');
  await h.settle(3);
  for (final o in ['Name', 'Size', 'Ascending', 'Date modified']) {
    await h.tapTip('Sort');
    await h.tapText(o);
  }
  await h.tapTip('Grid view');
  await h.shot('10_documents_grid');
  if (!s.gridView) h.fail('grid not persisted');
  await h.tapTip('List view');

  // folders
  await h.tapText('New folder');
  await h.answerPrompt('', ok: 'Create folder');
  if (!await h.seeText('Enter a name')) {
    h.fail('empty folder name not rejected');
  }
  await h.answerPrompt('Work', ok: 'Create folder');
  if (!repo.folders.contains('Work')) h.fail('folder not created');
  await h.tapText('New folder');
  await h.answerPrompt('Work', ok: 'Create folder');
  if (!await h.seeText('A folder with this name exists')) {
    h.fail('duplicate folder not rejected');
  }
  await h.tap(inDialog(find.text('Cancel')), what: 'cancel');

  // selection mode
  await h.longPress(find.text('data.csv'));
  if (!await h.seeText('1 selected')) h.fail('selection mode not entered');
  await h.tapText('photo.png');
  if (!await h.seeText('2 selected')) h.fail('second selection');
  await h.shot('11_documents_selection');
  await h.systemBack(); // back clears selection, stays in app
  if (h.hasText('2 selected') || Get.currentRoute != '/') {
    h.fail('back did not clear selection');
  }
  await h.longPress(find.text('data.csv'));
  await h.tapTip('Favorite');
  if (!repo.docs.firstWhere((d) => d.name == 'data.csv').isFavorite) {
    h.fail('favorite selected');
  }
  await h.longPress(find.text('data.csv'));
  await h.tapTip('Move');
  await h.tap(inSheet(find.text('Work')), what: 'move to Work');
  if (repo.docs.firstWhere((d) => d.name == 'data.csv').folder != 'Work') {
    h.fail('move failed');
  }
  await h.tap(
    find.widgetWithText(FilterChip, 'Work'),
    what: 'Work folder chip',
  );
  if (!await h.seeText('data.csv') || h.hasText('report.pdf')) {
    h.fail('folder filter wrong');
  }
  // folder long-press menu: rename
  await h.longPress(find.widgetWithText(FilterChip, 'Work'));
  await h.tap(inSheet(find.text('Rename folder')), what: 'rename folder');
  await h.answerPrompt('Projects', ok: 'Rename');
  if (!repo.folders.contains('Projects')) h.fail('folder rename');
  if (!await h.seeText('data.csv')) h.fail('selected folder lost after rename');
  await h.longPress(find.widgetWithText(FilterChip, 'Projects'));
  await h.tap(
    inSheet(find.text('Delete folder (keeps files)')),
    what: 'delete folder',
  );
  if (repo.folders.isNotEmpty) h.fail('folder delete');
  if (!await h.seeText('report.pdf')) {
    h.fail('after folder delete, list not reset to All');
  }
  await h.longPress(find.text('photo.png'));
  await h.tapTip('More actions');
  await h.tapText('Copy', rounds: 10);
  if (!repo.docs.any((d) => d.name == 'photo (1).png')) h.fail('copy selected');
  await h.longPress(find.text('photo (1).png'));
  await h.tapTip('More actions');
  await h.tapText('Share');
  if (h.share.shared.isEmpty) h.fail('share selected');
  await h.longPress(find.text('photo (1).png'));
  await h.tapTip('More actions');
  await h.tapText('Delete');
  await h.shot('12_delete_confirm');
  await h.tap(inDialog(find.text('Cancel')), what: 'cancel delete');
  if (!await h.seeText('1 selected')) {
    h.fail('cancelled delete cleared selection');
  }
  await h.tapTip('More actions');
  await h.tapText('Delete');
  await h.tap(
    inDialog(find.text('Delete document')),
    what: 'confirm delete',
    rounds: 10,
  );
  if (repo.docs.any((d) => d.name == 'photo (1).png')) {
    h.fail('delete selected');
  }

  // ------------------------------------------------------- doc actions
  await docMore(h, 'data.csv');
  await h.shot('13_doc_actions');
  await h.closeOverlays();
  await docAction(h, 'data.csv', 'Rename');
  await h.answerPrompt('bad/name', ok: 'Save');
  if (!await h.seeTextContaining("can't contain")) {
    h.fail('invalid rename not rejected');
  }
  await h.answerPrompt('people', ok: 'Save');
  if (!repo.docs.any((d) => d.name == 'people.csv')) h.fail('rename failed');
  await docAction(h, 'people.csv', 'Remove from favorites');
  await docAction(h, 'people.csv', 'Add to favorites');
  await docAction(h, 'people.csv', 'Make a copy');
  await docAction(h, 'people (1).csv', 'Delete');
  await h.tap(
    inDialog(find.text('Delete document')),
    what: 'delete',
    rounds: 10,
  );
  await docAction(h, 'people.csv', 'Move to folder');
  await h.tap(inSheet(find.text('New folder…')), what: 'new folder');
  await h.answerPrompt('Data', ok: 'Create folder');
  await h.settle(4);
  if (repo.docs.firstWhere((d) => d.name == 'people.csv').folder != 'Data') {
    h.fail('move to new folder');
  }
  await docAction(h, 'people.csv', 'Share');
  await docAction(h, 'people.csv', 'Open in another app');
  await docAction(h, 'report.pdf', 'Details');
  await h.settle(8);
  if (!h.has(inSheet(find.text('Pages')))) h.fail('pdf details missing pages');
  await h.shot('14_details');
  await h.closeOverlays();
  await docAction(h, 'people.csv', 'Open');
  expectRoute(h, '/viewer');
  await h.waitFor(() => h.hasTextContaining('Ada'), what: 'csv text');
  // delete from inside viewer pops viewer
  await h.tapTip('More');
  await h.tap(
    inSheet(find.text('Make a copy')),
    what: 'copy in viewer',
    rounds: 10,
  );
  await h.home();
  await h.tab('Documents');

  // empty file
  await h.tapText('empty.txt', rounds: 10);
  if (!await h.seeText('No text in this file') &&
      !h.hasText('Preview not available')) {
    h.fail('empty txt has no empty state');
  }
  await h.home();

  // ---------------------------------------------------------- image viewer
  await h.tab('Documents');
  await h.tapText('photo.png', rounds: 10);
  expectRoute(h, '/viewer');
  await h.shot('15_viewer_image');
  await h.tapText('Extract text', rounds: 12);
  if (!await h.seeTextContaining('Invoice 42')) {
    h.fail('image OCR text missing');
  }
  await h.tapText('To PDF', rounds: 4);
  await h.waitFor(
    () => Get.currentRoute == '/reader',
    what: 'reader after image To PDF',
  );
  await h.home();

  // --------------------------------------------------------------- reader
  await h.tab('Documents');
  await h.tapText('report.pdf', rounds: 14);
  expectRoute(h, '/reader');
  if (!await h.seeText('Page 1 of 3')) h.fail('reader page indicator');
  await h.shot('16_reader');
  await h.tapTip('Bookmark page');
  if (!repo.docs
      .firstWhere((d) => d.name == 'report.pdf')
      .bookmarks
      .contains(1)) {
    h.fail('bookmark');
  }
  await h.tapTip('Search');
  await h.type('fox');
  await t.testTextInput.receiveAction(TextInputAction.search);
  await h.settle(15);
  await h.shot('17_reader_search');
  await h.tapTip('Next match');
  await h.systemBack(); // closes search, stays in reader
  expectRoute(h, '/reader');
  if (h.has(find.byTooltip('Next match'))) h.fail('back did not close search');

  Future<void> menu(String item, {int rounds = 10}) async {
    await h.tapTip('More');
    await h.tapText(item, rounds: rounds);
  }

  await menu('Go to page');
  await h.answerPrompt('9', ok: 'Go to page');
  if (!await h.seeTextContaining('Enter a page from 1 to 3')) {
    h.fail('go to page invalid not rejected');
  }
  await h.answerPrompt('2', ok: 'Go to page');
  await h.settle(6);
  await menu('Extract text (OCR if scanned)', rounds: 14);
  expectRoute(h, '/text-result');
  if (!await h.seeTextContaining('quick brown fox')) {
    h.fail('pdf text extraction');
  }
  await h.shot('18_text_result');
  await h.type('fox');
  await h.settle(3);
  if (!await h.seeTextContaining('3 found')) h.fail('text result search count');
  await h.tapTip('Copy all');
  await h.tapTip('Share');
  await h.tapTip('Save as');
  await h.tapText('Save as TXT', rounds: 10);
  await h.tapTip('Save as');
  await h.tapText('Save as DOCX', rounds: 10);
  await h.tapTip('Save as');
  await h.tapText('Save as PDF', rounds: 20);
  expectRoute(h, '/reader');
  await h.back();
  expectRoute(h, '/text-result');
  // clear the text -> buttons explain instead of opening empty screens
  await h.type('', index: 1);
  await h.settle(2);
  await h.tapText('Summarize');
  if (Get.currentRoute != '/text-result') {
    h.fail('summarize with empty text navigated');
  }
  await h.back();
  expectRoute(h, '/reader');

  await menu('Export page as image', rounds: 14);
  if (!await h.seeTextContaining('Page saved as image')) {
    h.fail('export page image');
  }
  await menu('Print', rounds: 8);
  if (printJobs == 0) h.fail('print not invoked');
  await menu('Share');
  await menu('PDF tools');
  expectRoute(h, '/tools');
  await h.back();
  await menu('Add signature');
  await h.shot('19_signature');
  await h.tapText('Place signature');
  if (!await h.seeTextContaining('Draw your signature first')) {
    h.fail('empty signature no hint');
  }
  await h.closeOverlays();

  // bottom bar
  await h.tapText('Pages', rounds: 14);
  await h.shot('20_thumbnails');
  await h.tap(find.text('Bookmarks'), what: 'bookmarks segment');
  await h.tap(find.text('All pages'), what: 'all pages segment');
  await h.tap(inSheet(find.text('3')), what: 'thumb 3');
  await h.tapText('Contents');
  await h.closeOverlays();
  await h.tapText('Annotate');
  await h.shot('21_annotate');
  await h.tap(inSheet(find.text('Highlight')), what: 'highlight mode');
  await h.tapText('Annotate');
  await h.tap(inSheet(find.text('Highlight')), what: 'highlight off');
  await h.tapText('Annotate');
  await h.tap(inSheet(find.text('Add note to this page')), what: 'note');
  await h.answerPrompt('Check this', ok: 'Add note');
  for (var i = 0; i < 8 && !h.toasts.contains('Note saved'); i++) {
    await h.settle(2);
  }
  if (!h.toasts.contains('Note saved') || h.has(find.text('Save'))) {
    h.fail('note not saved automatically');
  }
  await h.tapText('Annotate');
  await h.tap(inSheet(find.text('Undo last annotation')), what: 'undo');
  await h.tapText('View');
  await h.shot('22_view_sheet');
  for (final x in ['Sepia', 'Night', 'Light']) {
    await h.tap(inSheet(find.text(x)), what: 'theme $x');
  }
  await h.tap(inSheet(find.text('Continuous scroll')), what: 'continuous');
  await h.tap(inSheet(find.text('Continuous scroll')), what: 'continuous');
  await h.tap(inSheet(find.byTooltip('Zoom in')), what: 'zoom in');
  await h.tap(inSheet(find.byTooltip('Zoom out')), what: 'zoom out');
  await h.closeOverlays();
  await h.tapText('AI');
  await h.shot('23_ai_sheet');
  await h.tap(inSheet(find.text('Summarize a page range…')), what: 'range');
  await h.answerPrompt('5-9', ok: 'Summarize');
  if (!await h.seeTextContaining('Pages must be within')) {
    h.fail('bad page range not rejected');
  }
  await h.answerPrompt('1-2', ok: 'Summarize');
  await consent(h);
  await h.settle(12);
  expectRoute(h, '/summary');
  if (!await h.seeTextContaining('pages 1–2')) h.fail('range summary scope');
  if (!await h.seeText('Key takeaways')) h.fail('range summary content');
  await h.back();
  await h.tapText('AI');
  await h.tap(
    inSheet(find.text('Translate this page')),
    what: 'translate page',
    rounds: 12,
  );
  expectRoute(h, '/translate');
  if (!await h.seeTextContaining('lazy dog number 3')) {
    h.fail('translate page text missing');
  }
  await h.back();
  // leaving with unsaved note asks
  await h.systemBack();
  if (h.has(find.text('Save annotations?'))) {
    await h.tap(inDialog(find.text('Discard changes')), what: 'discard');
  }
  await h.settle(6);

  // -------------------------------------------------------------- summary
  await h.home();
  await h.tab('Documents');
  await docAction(h, 'report.pdf', 'Summarize with AI');
  await consent(h);
  await h.settle(12);
  expectRoute(h, '/summary');
  if (!await h.seeText('Overview')) h.fail('summary overview');
  await h.shot('24_summary');
  aiMode = 'socket';
  await h.tapText('Detailed', rounds: 12);
  if (!await h.seeTextContaining('No internet connection')) {
    h.fail('summary offline error');
  }
  await h.shot('25_summary_error');
  aiMode = '429';
  await h.tapText('Retry', rounds: 12);
  if (!await h.seeTextContaining('free-tier limit')) {
    h.fail('summary quota error');
  }
  aiMode = '500';
  final before = aiCalls;
  await h.tapText('Retry', rounds: 12);
  if (aiCalls - before < 2) h.fail('5xx not retried');
  if (!await h.seeTextContaining('having problems')) {
    h.fail('summary 500 error');
  }
  aiMode = 'garbage';
  await h.tapText('Retry', rounds: 12);
  if (!await h.seeTextContaining('unreadable')) {
    h.fail('garbage response error');
  }
  aiMode = 'ok';
  await h.tapText('Retry', rounds: 12);
  if (!await h.seeText('Important terms')) h.fail('detailed summary content');
  await h.tapText('Key points', rounds: 12);
  await h.tapTip('Copy');
  await h.tapTip('Share');
  for (final f in ['Export TXT', 'Export DOCX']) {
    await h.tapTip('Export');
    await h.tapText(f, rounds: 10);
  }
  await h.tapText('Regenerate', rounds: 12);
  await h.tapText('Ask questions', rounds: 12);
  expectRoute(h, '/chat');
  await h.home();

  // ----------------------------------------------------------------- chat
  await h.tab('Documents');
  await docAction(h, 'report.pdf', 'Chat with document');
  expectRoute(h, '/chat');
  await h.shot('26_chat_empty');
  if (!await h.seeTextContaining('into French')) {
    h.fail('chat translate suggestion ignores settings');
  }
  await h.tapText('What is this document about?', rounds: 10);
  await consent(h);
  await h.settle(10);
  if (!await h.seeTextContaining('foxes')) h.fail('chat answer missing');
  if (!await h.seeText('Page 1')) h.fail('chat page chip missing');
  await h.shot('27_chat_answer');
  aiMode = 'socket';
  await h.type(last: true, 'And the dogs?');
  await h.tapTip('Send', rounds: 10);
  if (!await h.seeTextContaining('No internet connection')) {
    h.fail('chat offline error');
  }
  aiMode = 'ok';
  await h.tapText('Retry', rounds: 10);
  if (find.textContaining('No internet connection').evaluate().isNotEmpty) {
    h.fail('chat retry did not replace error');
  }
  await h.type(last: true, '   ');
  await h.tapTip('Send');
  await h.tapTip('Copy');
  await h.tapTip('Regenerate', rounds: 10);
  await h.tapText('Page 1', rounds: 12);
  expectRoute(h, '/reader');
  await h.back();
  expectRoute(h, '/chat');
  // keyboard: composer stays visible above the inset
  t.view.viewInsets = const FakeViewPadding(bottom: 600);
  await h.settle(3);
  final composer = h.rect(find.byType(TextField).last) ?? Rect.largest;
  if (composer.bottom > cfg.size.height - 300 + 1) {
    h.fail('chat composer hidden by keyboard (${composer.bottom})');
  }
  await h.shot('28_chat_keyboard');
  t.view.resetViewInsets();
  await h.settle(3);
  final saved = await t.runAsync(
    () => Get.find<ChatRepository>().load(
      repo.docs.firstWhere((d) => d.name == 'report.pdf').id,
    ),
  );
  if ((saved ?? []).length < 2) h.fail('chat not persisted');
  await h.tapTip('Clear conversation');
  await h.tap(
    inDialog(find.text('Clear conversation')),
    what: 'clear chat',
    rounds: 6,
  );
  if (!await h.seeText('What is this document about?')) {
    h.fail('chat not cleared');
  }
  await h.home();

  // AI tab: previous conversations refresh, pickers
  await h.tab('AI');
  await h.tapText('Chat with a document');
  await h.tap(
    inSheet(find.text('people.csv')),
    what: 'pick people.csv',
    rounds: 10,
  );
  expectRoute(h, '/chat');
  await h.waitFor(
    () => h.hasText('Summarise the main conclusions'),
    what: 'chat ready',
  );
  await h.tapText('Summarise the main conclusions', rounds: 6);
  await consent(h);
  await h.waitFor(() => h.hasTextContaining('foxes'), what: 'csv chat answer');
  await h.back();
  await h.settle(6);
  if (!await h.seeText('people.csv')) {
    h.fail('previous conversations not refreshed');
  }
  await h.shot('29_ai_tab');
  await h.tapText('Summarize');
  await h.tap(inSheet(find.text('notes.txt')), what: 'pick notes', rounds: 12);
  await consent(h);
  await h.settle(8);
  expectRoute(h, '/summary');
  await h.back();
  await h.tap(find.text('Translate').last, what: 'AI translate card');
  await h.tap(inSheet(find.text('notes.txt')), what: 'pick notes', rounds: 12);
  expectRoute(h, '/translate');
  await h.back();

  // ------------------------------------------------------------- translate
  await h.tab('Home');
  await h.tapText('Translate', rounds: 6);
  expectRoute(h, '/translate');
  await h.shot('30_translate_empty');
  await h.tap(
    find.widgetWithText(FilledButton, 'Translate'),
    what: 'translate empty',
  );
  if (!await h.seeTextContaining('Type or paste some text')) {
    h.fail('empty translate gives no hint');
  }
  await h.tapTip('Swap languages');
  if (!await h.seeTextContaining('Pick a source language')) {
    h.fail('swap with auto gives no hint');
  }
  await h.type('Hello world. This is a test.');
  await h.settle(2);
  // keyboard open: Translate button must stay on screen
  t.view.viewInsets = const FakeViewPadding(bottom: 600);
  await h.settle(3);
  final btn =
      h.rect(find.widgetWithText(FilledButton, 'Translate')) ?? Rect.largest;
  if (btn.bottom > cfg.size.height - 300 + 1) {
    h.fail('translate button hidden by keyboard');
  }
  await h.shot('31_translate_keyboard');
  t.view.resetViewInsets();
  await h.settle(3);
  aiMode = '429';
  await h.tap(
    find.widgetWithText(FilledButton, 'Translate'),
    what: 'translate',
    rounds: 10,
  );
  await consent(h);
  await h.settle(8);
  if (!await h.seeTextContaining('free-tier limit')) {
    h.fail('translate quota error');
  }
  await h.shot('32_translate_error');
  aiMode = 'ok';
  await h.tapText('Retry', rounds: 10);
  if (!await h.seeTextContaining('Bonjour')) h.fail('translation missing');
  await h.shot('33_translate_done');
  await h.tap(
    find.text('Original'),
    what: 'Original seg',
    warnIfMissing: cfg.size.width <= 720,
  );
  await h.tap(
    find.text('Translated'),
    what: 'Translated seg',
    warnIfMissing: cfg.size.width <= 720,
  );
  await h.tapTip('Copy');
  await h.tapTip('Share');
  await h.tapTip('Save as');
  await h.tapText('Save as TXT', rounds: 10);
  await h.tapTip('Swap languages');
  await h.tap(find.text('French').first, what: 'target picker');
  if (h.has(find.byType(BottomSheet))) {
    await h.tap(inSheet(find.text('German')), what: 'German');
  }
  await h.tapTip('Clear');
  await h.home();
  // The translation shows up in Home's recent activity and reopens there.
  await h.tab('Home');
  if (await h.seeTextContaining('Translated to French')) {
    await h.tap(
      find.textContaining('Translated to French').first,
      what: 'translation activity',
    );
    expectRoute(h, '/translate');
    if (!await h.seeTextContaining('Bonjour')) {
      h.fail('activity did not restore the translation');
    }
    await h.home();
  } else {
    h.fail('translation missing from home activity');
  }

  // ----------------------------------------------------------------- tools
  await h.tab('Home');
  await h.tapText('PDF tools');
  expectRoute(h, '/tools');
  await h.shot('34_tools');
  await h.tapText('Merge PDFs');
  await h.tap(inSheet(find.text('report.pdf')), what: 'merge pick 1');
  await h.tap(inSheet(find.text('notes.pdf')), what: 'merge pick 2');
  await h.tap(inSheet(find.text('Merge 2')), what: 'Merge 2');
  await h.answerPrompt('Merged', ok: 'Save PDF');
  await h.settle(15);
  expectRoute(h, '/reader');
  if (!repo.docs.any((d) => d.name == 'Merged.pdf')) h.fail('merge');
  await h.back();
  await h.tapText('Split PDF');
  await h.tap(inSheet(find.text('report.pdf')), what: 'split pick');
  await h.answerPrompt('0', ok: 'Split PDF');
  if (!await h.seeText('Enter a number from 1')) h.fail('split 0 not rejected');
  await h.answerPrompt('2', ok: 'Split PDF');
  await h.settle(15);
  if (!repo.docs.any((d) => d.name == 'report - part 2.pdf')) h.fail('split');
  await h.tapText('Extract pages');
  await h.tap(inSheet(find.text('report.pdf')), what: 'extract pick');
  await h.answerPrompt('1, x', ok: 'Extract pages');
  if (!await h.seeTextContaining('Use numbers and ranges')) {
    h.fail('bad pages not rejected');
  }
  await h.answerPrompt('7', ok: 'Extract pages');
  if (!await h.seeTextContaining('has 3 pages')) {
    h.fail('out of range pages not rejected');
  }
  await h.answerPrompt('1, 3', ok: 'Extract pages');
  await h.settle(15);
  expectRoute(h, '/reader');
  await h.back();
  await h.tapText('Compress PDF');
  await h.tap(
    inSheet(find.text('report.pdf')),
    what: 'compress pick',
    rounds: 15,
  );
  // A smaller copy opens in the reader (report.pdf now carries the saved
  // note, so it compresses); an already-small file only shows a toast.
  await h.settle(6);
  if (Get.currentRoute == '/reader') await h.back();
  await h.tapText('Images to PDF');
  h.ip.images = [repo.docs.firstWhere((d) => d.name == 'photo.png').path];
  await h.tapText('Images to PDF');
  await h.answerPrompt('Album', ok: 'Save PDF');
  await h.settle(15);
  expectRoute(h, '/reader');
  await h.back();
  await h.tapText('PDF to images');
  await h.tap(
    inSheet(find.text('report.pdf')),
    what: 'pdf2img pick',
    rounds: 15,
  );
  if (!await h.seeTextContaining('Saved 3 images')) h.fail('pdf to images');
  await h.tapText('Document info');
  await h.tap(inSheet(find.text('report.pdf')), what: 'info pick', rounds: 10);
  await h.closeOverlays();
  // repeated taps on one tool open one picker only
  if (!await h.reveal(find.text('Split PDF')) ||
      !await h.bringIntoView(find.text('Split PDF'))) {
    h.fail('Split PDF not reachable for the double-tap check');
  }
  final splitAt = t.getCenter(find.text('Split PDF'));
  await t.tap(find.text('Split PDF'));
  // A second tap at the same spot: it lands on the picker sheet's barrier
  // once the first tap opened it, which is what this check proves.
  await t.tapAt(splitAt);
  await h.settle(4);
  if (find.byType(BottomSheet).evaluate().length > 1) {
    h.fail('tool opened twice');
  }
  await h.closeOverlays();
  await h.home();

  // ------------------------------------------------------------------ scan
  await h.tab('Scan');
  await h.tapText('Scan a document', rounds: 10);
  expectRoute(h, '/scan-editor');
  await h.shot('35_scan_editor');
  await h.tapText('Grayscale', rounds: 10);
  await h.tapText('B & W', rounds: 10);
  await h.tapText('Enhance', rounds: 10);
  await h.tapTip('Rotate', rounds: 10);
  await h.tapTip('Crop', rounds: 10);
  if (!await h.waitFor(() => h.has(find.byType(RawImage)), what: 'crop')) {
    h.dumpTexts();
  }
  await h.shot('35b_crop');
  final cropImage = h.rect(find.byType(RawImage)) ?? Rect.zero;
  await t.dragFrom(
    cropImage.topLeft + const Offset(2, 2),
    Offset(cropImage.width / 4, cropImage.height / 4),
  );
  await h.tapText('Apply', rounds: 10);
  expectRoute(h, '/scan-editor');
  await h.tapTip('Add pages', rounds: 8);
  if (!await h.seeText('2 pages')) h.fail('add pages');
  // Delete is immediate with Undo (no dialog).
  await h.tap(find.text('2').last, what: 'select page 2');
  await h.tapTip('Delete page');
  if (!await h.seeText('1 page')) h.fail('delete page');
  if (!h.has(find.text('Undo'))) h.fail('delete page offers no Undo');
  await t.tap(find.text('Undo'));
  await h.settle(4);
  if (!await h.seeText('2 pages')) h.fail('undo delete page');
  await h.tapTip('Delete page');
  if (!await h.seeText('1 page')) h.fail('delete page again');
  await h.tapTip('Delete page');
  if (!await h.seeTextContaining('at least one page')) {
    h.fail('last page remove guard');
  }
  await h.tapTip('Extract text', rounds: 10);
  expectRoute(h, '/text-result');
  await h.back();
  await h.tapText('Save PDF');
  await h.answerPrompt('', ok: 'Save PDF');
  if (!await h.seeText('Enter a name')) h.fail('empty scan name not rejected');
  await h.answerPrompt('My scan', ok: 'Save PDF');
  await h.settle(15);
  expectRoute(h, '/reader');
  if (!repo.docs.any((d) => d.name == 'My scan.pdf')) {
    h.fail('scan pdf not saved');
  }
  await h.home();
  await h.tab('Scan');
  await h.tapText('Import photos instead', rounds: 10);
  expectRoute(h, '/scan-editor');
  await h.tapText('Save images');
  await h.answerPrompt('Snap', ok: 'Save images');
  await h.settle(10);
  if (!repo.docs.any((d) => d.name == 'Snap.jpg')) {
    h.fail('scan images not saved');
  }
  expectRoute(h, '/');
  // cancelled picker -> stays
  h.ip.images = [];
  await h.tapText('Import photos instead', rounds: 6);
  expectRoute(h, '/');

  // ------------------------------------------------------- home OCR & lists
  await h.tab('Home');
  h.ip.images = [repo.docs.firstWhere((d) => d.name == 'photo.png').path];
  await h.tapText('Image to text', rounds: 12);
  expectRoute(h, '/text-result');
  await h.back();
  await h.tapText('Ask AI');
  await h.tab('Home');
  await h.type('report.pdf');
  await h.settle(3);
  if (!h.has(find.widgetWithText(DocumentRow, 'report.pdf'))) {
    h.fail('home search');
    h.dumpTexts();
  }
  await h.type('qqqq');
  await h.settle(3);
  if (!await h.seeText('No files match.')) h.fail('home search empty');
  await h.type('');
  await h.settle(3);
  await h.shot('36_home_populated');
  final seeAll = find.text('See all');
  if (await h.reveal(seeAll)) {
    await h.tap(seeAll.first, what: 'see all recent');
    expectRoute(h, '/folder');
    await h.shot('37_history');
    await h.back();
  } else {
    h.fail('recent See all missing');
  }
  if (find.text('See all').evaluate().length > 1) {
    await h.tap(find.text('See all').last, what: 'see all favorites');
    if (!await h.seeText('Favorites')) h.fail('favorites list');
    await h.back();
  }
  // Recent activity lists the newest stored events (imports, scans…).
  if (!await h.seeText('Recent activity')) h.fail('home activity section');
  if (!await h.seeTextContaining('Added ')) h.fail('home activity entries');
  await h.shot('38_home_activity');
  // back on another tab goes Home first
  await h.tab('Settings');
  await h.systemBack();
  if (Get.find<ShellController>().index.value != 0) {
    h.fail('back on tab did not go home');
  }

  // ------------------------------------------------------- restart/persist
  final countBefore = repo.docs.length;
  final langBefore = s.targetLang;
  await h.tapText('Your name', warnIfMissing: false);
  await h.restart();
  final repo2 = Get.find<DocumentRepository>();
  if (repo2.docs.length != countBefore) {
    h.fail('docs not persisted (${repo2.docs.length} vs $countBefore)');
  }
  if (!repo2.docs.any((d) => d.name == 'people.csv' && d.isFavorite)) {
    h.fail('favorite not persisted');
  }
  if (Get.find<StorageService>().userName != 'Ada') {
    h.fail('name not persisted');
  }
  if (Get.find<StorageService>().targetLang != langBefore) {
    h.fail('target lang not persisted');
  }
  final conv = await t.runAsync(
    () => Get.find<ChatRepository>().conversations(),
  );
  if ((conv ?? []).isEmpty) h.fail('chats not persisted');
  final boxFile = File('${h.dir}/docs/${h.storageBox}.gs');
  if (!boxFile.existsSync() ||
      !boxFile.readAsStringSync().contains('people.csv')) {
    h.fail('GetStorage file on disk missing docs');
  }
  if (!await h.seeTextContaining('Ada')) h.fail('greeting after restart');
  if (!Get.find<AiService>().isConfigured) h.fail('api key not persisted');

  print('[${h.label}] ai calls: $aiCalls models: ${aiModels.toSet()}');
  print('[${h.label}] log: ${h.log.take(10).toList()}');
  final errs = List<String>.from(h.errors);
  await h.tearDown();
  print(
    '[${cfg.name}${dark ? ' dark' : ''}] ERRORS (${errs.length}):\n${errs.join('\n')}',
  );
  expect(errs, isEmpty);
}

Cfg cfgNamed(String name) => configs.firstWhere((c) => c.name == name);

/// Registers one journey; call from a test file of its own.
void journeyTest(String cfg, {required bool dark}) {
  testWidgets(
    'journey $cfg ${dark ? 'dark' : 'light'}',
    (t) => journey(t, cfgNamed(cfg), dark: dark),
  );
}
