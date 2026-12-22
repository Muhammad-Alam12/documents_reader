// Regression: on devices every bottom sheet rendered with a transparent
// surface (GetX's `Get.bottomSheet` defaults backgroundColor to
// Colors.transparent) and the reader's sheets sat under its bottom toolbar.
// These checks read real pixels: a point inside each sheet must show the
// app's opaque surface colour, not the dimmed screen behind it.
//
// Screenshots: --dart-define=SHOTS=/some/dir
import 'package:docu_ai/app/modules/reader/reader_controller.dart';
import 'package:docu_ai/app/modules/reader/reader_view.dart';
import 'package:docu_ai/app/widgets/document_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'support/harness.dart';
import 'support/journey.dart';

void main() {
  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets('sheets paint an opaque surface above the bars ($mode)', (
      t,
    ) async {
      final h = Harness(t, 'sheets-$mode');
      if (shotsRoot.isNotEmpty) h.shotsDir = '$shotsRoot/sheets';
      await h.boot(size: const Size(360, 800), dark: dark, fonts: true);
      final surface = Theme.of(Get.context!).colorScheme.surface;

      Future<void> expectOpaqueSheet(String what) async {
        final sheet = find.byType(BottomSheet);
        expect(sheet, findsOneWidget, reason: '$what sheet is open');
        final r = t.getRect(sheet);
        final screen = t.view.physicalSize / t.view.devicePixelRatio;
        // Sits above everything and is never taller than ~85 % of the screen.
        expect(r.bottom, closeTo(screen.height, 1), reason: what);
        expect(r.height, lessThanOrEqualTo(screen.height * 0.85 + 1));
        final img = await h.capture();
        // Left gutter of the sheet, near its top and its bottom edge (the
        // bottom one is where the reader toolbar used to show through).
        for (final p in [
          // 16dp in: clear of the sheet's hand-drawn outline.
          Offset(r.left + 16, r.top + 40),
          Offset(r.left + 16, r.bottom - 6),
        ]) {
          final c = await h.pixel(img, p);
          expect(
            _close(c, surface),
            isTrue,
            reason: '$what sheet at $p is $c, expected surface $surface',
          );
        }
        img.dispose();
      }

      // ---- Home: document ⋯ menu
      h.fp.next = () => [ContentFile('Guide.pdf', makePdf(pages: 4))];
      await h.tapText('Import', rounds: 6);
      await h.waitFor(() => Get.currentRoute == '/reader', what: 'reader');
      await h.home();
      await h.shot('home_$mode');
      await h.tab('Documents');
      await h.shot('documents_$mode');
      await h.tab('Settings');
      await h.shot('settings_$mode');
      await h.tab('Home');
      // The "Recently opened" row's ⋮ on Home.
      await h.tap(
        find.descendant(
          of: find.byType(DocumentTile),
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
        what: 'recent card menu',
      );
      await expectOpaqueSheet('Home document menu');
      await h.shot('home_doc_menu_$mode');
      await h.closeOverlays();

      // ---- Reader sheets, normal and Night reading theme
      await h.tap(find.text('Guide.pdf').first, what: 'open', rounds: 6);
      await h.waitFor(() => Get.currentRoute == '/reader', what: 'reader');
      final reader = t.widget<ReaderView>(find.byType(ReaderView)).controller;
      await h.waitFor(() => reader.loaded.value, what: 'pdf loaded');
      for (final theme in [ReadingTheme.light, ReadingTheme.night]) {
        reader.theme.value = theme;
        await h.settle(3);
        final suffix = '${mode}_${theme.name}';
        for (final tab in ['AI', 'Annotate', 'View', 'Contents', 'Pages']) {
          await h.tap(find.text(tab).last, what: tab, rounds: 6);
          await expectOpaqueSheet('Reader $tab ($suffix)');
          await h.shot('reader_${tab.toLowerCase()}_$suffix');
          await h.closeOverlays();
        }
      }
      // Contents lists the outline and the user's bookmarks in the app theme.
      reader.theme.value = ReadingTheme.light;
      await h.tap(find.text('Contents').last, what: 'Contents', rounds: 6);
      expect(find.text('Your bookmarks'), findsOneWidget);
      await h.closeOverlays();
      // Translate (from the AI sheet) opens its own page (not a sheet).
      await h.tap(find.text('AI').last, what: 'AI', rounds: 6);
      await h.tap(
        find.text('Translate this page'),
        what: 'Translate',
        rounds: 6,
      );
      await h.waitFor(() => Get.currentRoute == '/translate', what: 'page');
      await h.shot('reader_translate_$mode');

      expect(h.errors, isEmpty);
      await h.tearDown();
    });
  }
}

bool _close(Color a, Color b) {
  int ch(double v) => (v * 255).round();
  return (ch(a.r) - ch(b.r)).abs() <= 6 &&
      (ch(a.g) - ch(b.g)).abs() <= 6 &&
      (ch(a.b) - ch(b.b)).abs() <= 6 &&
      ch(a.a) == 255;
}
