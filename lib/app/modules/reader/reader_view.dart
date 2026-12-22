import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:signature/signature.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../routes/app_routes.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/notes_sheet.dart';
import '../../services/pdf_reader_service.dart';
import 'reader_controller.dart';
import 'thumbnails_sheet.dart';

class ReaderView extends GetView<ReaderController> {
  const ReaderView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  static const _invert = ColorFilter.matrix([
    -1, 0, 0, 0, 255, //
    0, -1, 0, 0, 255, //
    0, 0, -1, 0, 255, //
    0, 0, 0, 1, 0,
  ]);
  static const _identity = ColorFilter.matrix([
    1, 0, 0, 0, 0, //
    0, 1, 0, 0, 0, //
    0, 0, 1, 0, 0, //
    0, 0, 0, 1, 0,
  ]);
  static const _sepia = ColorFilter.matrix([
    0.393, 0.769, 0.189, 0, 0, //
    0.349, 0.686, 0.168, 0, 0, //
    0.272, 0.534, 0.131, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await controller.handleBack();
      },
      child: Obx(
        () => Scaffold(
          // Dialogs (go to page, notes) must not squeeze the PDF viewport.
          resizeToAvoidBottomInset: false,
          // Night reading keeps a true black backdrop around the pages.
          backgroundColor:
              controller.theme.value == ReadingTheme.night
                  ? Colors.black
                  : context.tokens.subtle,
          appBar: controller.chrome.value ? _appBar(context) : null,
          // Without toolbars the page would sit under the status and
          // navigation bars (edge-to-edge is enforced on Android 15+).
          body: SafeArea(
            top: !controller.chrome.value,
            bottom: !controller.chrome.value,
            child: Stack(
              children: [
                Positioned.fill(child: _viewer()),
                if (!controller.loaded.value &&
                    !controller.rasterMode &&
                    controller.loadError.value == null)
                  const Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                if (controller.loadError.value != null)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: StateView(
                        kind: StateKind.error,
                        icon: AppIcons.error,
                        title: 'Can\'t open this PDF',
                        message: controller.loadError.value!,
                        actionLabel: 'Go back',
                        onAction: () => Ui.back(),
                      ),
                    ),
                  ),
                if (controller.selectedText.isNotEmpty)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: _selectionBar(context),
                  ),
                // Notes on the current page, shown as soon as one is added
                // and again whenever the document is reopened.
                if (controller.loadError.value == null &&
                    controller.notesOn(controller.page.value).isNotEmpty)
                  Positioned(
                    top: AppSpace.s,
                    right: AppSpace.s,
                    child: NotesChip(
                      count: controller.notesOn(controller.page.value).length,
                      onTap: () => _notesSheet(onlyPage: controller.page.value),
                    ),
                  ),
              ],
            ),
          ),
          bottomNavigationBar:
              controller.chrome.value ? _bottomBar(context) : null,
        ),
      ),
    );
  }

  Widget _viewer() {
    final filter = switch (controller.theme.value) {
      ReadingTheme.night => _invert,
      ReadingTheme.sepia => _sepia,
      _ => _identity,
    };
    if (controller.rasterMode) {
      return ColorFiltered(colorFilter: filter, child: _rasterView());
    }
    final mem = controller.loadStage.value == 1 ? controller.memoryBytes : null;
    final key = controller.keyFor(controller.viewerVersion.value);
    final v =
        mem != null
            ? SfPdfViewer.memory(
              mem,
              key: key,
              controller: controller.pdf,
              undoController: controller.undo,
              password: controller.password.value,
              canShowPasswordDialog: false,
              canShowTextSelectionMenu: false,
              enableTextSelection: true,
              pageLayoutMode:
                  controller.continuous.value
                      ? PdfPageLayoutMode.continuous
                      : PdfPageLayoutMode.single,
              scrollDirection:
                  controller.horizontal.value
                      ? PdfScrollDirection.horizontal
                      : PdfScrollDirection.vertical,
              maxZoomLevel: 5,
              onDocumentLoaded: controller.onLoaded,
              onDocumentLoadFailed: controller.onLoadFailed,
              onPageChanged: controller.onPageChanged,
              onTextSelectionChanged: controller.onSelection,
              onAnnotationAdded: (_) => controller.onAnnotationChanged(),
              onAnnotationRemoved: (_) => controller.onAnnotationChanged(),
              onAnnotationEdited: (_) => controller.onAnnotationChanged(),
              onTap: (_) {
                if (controller.selectedText.isEmpty &&
                    controller.annotationMode.value == PdfAnnotationMode.none) {
                  controller.toggleChrome();
                }
              },
            )
            : SfPdfViewer.file(
              File(controller.doc.path),
              key: key,
              controller: controller.pdf,
              undoController: controller.undo,
              password: controller.password.value,
              canShowPasswordDialog: false,
              canShowTextSelectionMenu: false,
              enableTextSelection: true,
              pageLayoutMode:
                  controller.continuous.value
                      ? PdfPageLayoutMode.continuous
                      : PdfPageLayoutMode.single,
              scrollDirection:
                  controller.horizontal.value
                      ? PdfScrollDirection.horizontal
                      : PdfScrollDirection.vertical,
              maxZoomLevel: 5,
              onDocumentLoaded: controller.onLoaded,
              onDocumentLoadFailed: controller.onLoadFailed,
              onPageChanged: controller.onPageChanged,
              onTextSelectionChanged: controller.onSelection,
              onAnnotationAdded: (_) => controller.onAnnotationChanged(),
              onAnnotationRemoved: (_) => controller.onAnnotationChanged(),
              onAnnotationEdited: (_) => controller.onAnnotationChanged(),
              onTap: (_) {
                if (controller.selectedText.isEmpty &&
                    controller.annotationMode.value == PdfAnnotationMode.none) {
                  controller.toggleChrome();
                }
              },
            );
    // Same widget structure for every theme so the viewer keeps its state.
    return ColorFiltered(colorFilter: filter, child: v);
  }

  /// Simple view: the pages as pictures, for PDFs the full reader can't
  /// open. Zoom with two fingers; tap to show or hide the toolbars.
  Widget _rasterView() {
    return Builder(
      builder:
          (context) => Obx(() {
            final t = context.tokens;
            final pages = controller.rasterPages;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.l,
                    AppSpace.s,
                    AppSpace.l,
                    AppSpace.xs,
                  ),
                  child: StatusBanner(
                    kind: StateKind.empty,
                    icon: AppIcons.info,
                    message:
                        'Simple view: this PDF is shown as pictures, so text '
                        'selection, search and notes are off.',
                    actionLabel: 'Open in another app',
                    onAction: controller.openExternal,
                  ),
                ),
                Expanded(
                  child: InteractiveViewer(
                    maxScale: 5,
                    child: GestureDetector(
                      onTap: controller.toggleChrome,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(AppSpace.m),
                        itemCount:
                            pages.length +
                            (controller.rasterDone.value ? 0 : 1),
                        itemBuilder: (_, i) {
                          if (i >= pages.length) {
                            return const Padding(
                              padding: EdgeInsets.all(AppSpace.xxl),
                              child: Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              ),
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.only(bottom: AppSpace.m),
                            child: Semantics(
                              label: 'Page ${i + 1}',
                              image: true,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: t.surface,
                                  border: Border.all(color: t.border),
                                ),
                                child: Image.memory(
                                  pages[i],
                                  fit: BoxFit.fitWidth,
                                  gaplessPlayback: true,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            );
          }),
    );
  }

  PreferredSizeWidget _appBar(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    if (controller.searching.value) {
      return AppBar(
        leading: AppIconButton(
          tooltip: 'Close search',
          onPressed: controller.endSearch,
          icon: AppIcons.back,
        ),
        titleSpacing: 0,
        title: TextField(
          autofocus: true,
          textInputAction: TextInputAction.search,
          style: tt.bodyLarge,
          decoration: const InputDecoration(
            hintText: 'Search in document',
            border: InputBorder.none,
            filled: false,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
          onSubmitted: controller.search,
        ),
        actions: [
          Center(child: Text(controller.searchInfo.value, style: tt.bodySmall)),
          AppIconButton(
            tooltip: 'Previous match',
            onPressed: controller.prevHit,
            icon: Icons.keyboard_arrow_up,
          ),
          AppIconButton(
            tooltip: 'Next match',
            onPressed: controller.nextHit,
            icon: Icons.keyboard_arrow_down,
          ),
        ],
      );
    }
    PopupMenuItem<String> item(String v, IconData i, String label) =>
        PopupMenuItem(
          value: v,
          child: Row(
            children: [
              Icon(i, size: 20, color: t.secondary),
              const SizedBox(width: AppSpace.m),
              Flexible(child: Text(label)),
            ],
          ),
        );
    return AppBar(
      backgroundColor: t.surface,
      shape: Border(bottom: BorderSide(color: t.border)),
      titleSpacing: 0,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            controller.doc.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.titleSmall!.copyWith(fontWeight: FontWeight.w600),
          ),
          if (controller.loaded.value)
            Text(
              'Page ${controller.page.value} of ${controller.pageCount.value}',
              style: tt.bodySmall,
            ),
        ],
      ),
      actions: [
        if (controller.dirty.value)
          Padding(
            padding: const EdgeInsets.only(right: AppSpace.xs),
            child: TextButton(
              onPressed: controller.saveAnnotations,
              child: const Text('Save'),
            ),
          ),
        AppIconButton(
          tooltip: 'Search',
          onPressed: controller.startSearch,
          icon: AppIcons.search,
        ),
        Obx(() {
          controller.bookmarksVersion.value;
          controller.page.value;
          return AppIconButton(
            tooltip: 'Bookmark page',
            onPressed: controller.toggleBookmark,
            selected: controller.isBookmarked,
            icon: AppIcons.bookmark,
            selectedIcon: AppIcons.bookmarkActive,
          );
        }),
        PopupMenuButton<String>(
          tooltip: 'More',
          icon: const Icon(AppIcons.more),
          onSelected:
              (v) => switch (v) {
                'goto' => controller.goToPage(),
                'text' => controller.extractText(),
                'img' => controller.exportPageImage(),
                'print' => controller.printDoc(),
                'share' => controller.share(),
                'sign' => _signature(context),
                'notes' => _notesSheet(),
                'tools' => Get.toNamed(
                  Routes.tools,
                  arguments: {'id': controller.doc.id},
                ),
                _ => null,
              },
          itemBuilder:
              (_) => [
                item('goto', AppIcons.goToPage, 'Go to page'),
                item('text', AppIcons.ocr, 'Extract text (OCR if scanned)'),
                item('sign', AppIcons.signature, 'Add signature'),
                item(
                  'notes',
                  Icons.sticky_note_2_outlined,
                  controller.notes.isEmpty
                      ? 'Notes'
                      : 'Notes (${controller.notes.length})',
                ),
                item('img', AppIcons.image, 'Export page as image'),
                item('tools', AppIcons.tools, 'PDF tools'),
                item('print', AppIcons.print, 'Print'),
                item('share', AppIcons.share, 'Share'),
              ],
        ),
      ],
    );
  }

  Widget _bottomBar(BuildContext context) {
    final t = context.tokens;
    Widget btn(IconData i, String l, VoidCallback f, {bool active = false}) =>
        Expanded(
          child: Semantics(
            button: true,
            selected: active,
            child: InkWell(
              onTap: f,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(i, color: active ? t.signal : t.ink),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      l,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: MediaQuery.textScalerOf(
                        context,
                      ).clamp(maxScaleFactor: 1.15),
                      style: Theme.of(context).textTheme.labelMedium!.copyWith(
                        fontSize: 12,
                        color: active ? t.signal : t.secondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.border)),
      ),
      child: SafeArea(
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              btn(
                AppIcons.pages,
                'Pages',
                () => ThumbnailsSheet.show(controller),
              ),
              btn(AppIcons.contents, 'Contents', () => _contentsSheet(context)),
              btn(
                AppIcons.annotate,
                'Annotate',
                () => _annotateSheet(context),
                active:
                    controller.annotationMode.value != PdfAnnotationMode.none,
              ),
              btn(AppIcons.ai, 'AI', () => _aiSheet(context)),
              btn(AppIcons.view, 'View', () => _viewSheet(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectionBar(BuildContext context) {
    final t = context.tokens;
    Widget a(IconData i, String label, VoidCallback f) => TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: t.ink),
      onPressed: f,
      icon: Icon(i, size: 20),
      label: Text(label),
    );
    return Material(
      color: t.surface,
      elevation: AppElevation.floating,
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgAll),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
        child: Row(
          children: [
            a(AppIcons.copy, 'Copy', controller.copySelection),
            a(
              Icons.border_color_outlined,
              'Highlight',
              () => controller.markSelection('highlight'),
            ),
            a(
              Icons.format_underlined,
              'Underline',
              () => controller.markSelection('underline'),
            ),
            a(AppIcons.translate, 'Translate', controller.translateSelection),
            a(
              Icons.lightbulb_outline,
              'Explain',
              () => _aiResult(context, 'explain'),
            ),
            a(
              AppIcons.summary,
              'Summarize',
              () => _aiResult(context, 'summarize'),
            ),
            a(AppIcons.chat, 'Ask AI', controller.askAiSelection),
            a(AppIcons.share, 'Share', () {
              final txt = controller.selectedText.value;
              controller.pdf.clearSelection();
              _shareText(txt);
            }),
          ],
        ),
      ),
    );
  }

  void _shareText(String t) => Get.toNamed(
    Routes.textResult,
    arguments: {'title': 'Selection', 'text': t, 'source': 'PDF'},
  );

  Future<void> _aiResult(BuildContext context, String task) async {
    // Ask for consent before opening the sheet so a "Cancel" never leaves an
    // empty sheet behind.
    final text = await controller.takeSelectionForAi();
    if (text == null) return;
    _showAiSheet(text, task);
  }

  void _showAiSheet(String text, String task) {
    final future = controller.explain(text, task: task);
    final title = task == 'summarize' ? 'Summary of selection' : 'Explanation';
    Ui.sheet(
      SafeArea(
        child: SizedBox(
          height: Get.height * 0.6,
          child: FutureBuilder<String>(
            future: future,
            builder: (c, s) {
              if (s.connectionState != ConnectionState.done) {
                return ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.xl,
                    0,
                    AppSpace.xl,
                    AppSpace.xl,
                  ),
                  children: [
                    Text(title, style: Theme.of(c).textTheme.titleLarge),
                    const SizedBox(height: AppSpace.l),
                    const GeneratedBlock(child: LoadingLines(lines: 5)),
                  ],
                );
              }
              if (s.hasError) {
                return StateView.error(
                  message: '${s.error}',
                  onAction: () {
                    Ui.back();
                    _showAiSheet(text, task);
                  },
                );
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  0,
                  AppSpace.xl,
                  AppSpace.xl,
                ),
                children: [
                  Text(title, style: Theme.of(c).textTheme.titleLarge),
                  const SizedBox(height: AppSpace.l),
                  GeneratedBlock(child: Md(s.data ?? '')),
                  const AiNotice(),
                ],
              );
            },
          ),
        ),
      ),
      isScrollControlled: true,
    );
  }

  void _contentsSheet(BuildContext context) {
    final c = controller;
    final future = c.outline();
    Ui.sheet(
      SafeArea(
        top: false,
        child: FutureBuilder<List<OutlineEntry>>(
          future: future,
          builder: (ctx, s) {
            final cs = Theme.of(ctx).colorScheme;
            final marks = c.doc.bookmarks.toList()..sort();
            Widget header(String t) => SheetHeader(t);
            final items = <Widget>[
              header('Contents'),
              if (s.connectionState != ConnectionState.done)
                const Padding(
                  padding: EdgeInsets.all(AppSpace.xl),
                  child: LoadingLines(lines: 4),
                )
              else if (s.hasError)
                ListTile(
                  leading: Icon(AppIcons.error, color: cs.error),
                  title: const Text('Could not read the table of contents'),
                  subtitle: Text('${s.error}', maxLines: 3),
                )
              else if ((s.data ?? []).isEmpty)
                const ListTile(
                  leading: Icon(AppIcons.info),
                  title: Text('This PDF has no table of contents'),
                  subtitle: Text('Use Pages or Go to page to move around.'),
                )
              else
                for (final e in s.data!)
                  ListTile(
                    contentPadding: EdgeInsets.only(
                      left: AppSpace.xl + AppSpace.l * e.depth.clamp(0, 4),
                      right: AppSpace.l,
                    ),
                    title: Text(
                      e.title.isEmpty ? '(untitled)' : e.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight:
                            e.depth == 0 ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    trailing:
                        e.page == null
                            ? null
                            : Text(
                              '${e.page}',
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                    enabled: e.page != null,
                    onTap: () {
                      Ui.back();
                      c.jumpTo(e.page!);
                    },
                  ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpace.m),
                child: Divider(),
              ),
              header('Your bookmarks'),
              if (marks.isEmpty)
                const ListTile(
                  leading: Icon(AppIcons.bookmark),
                  title: Text('No bookmarks yet'),
                  subtitle: Text(
                    'Tap the bookmark icon at the top to save a page.',
                  ),
                )
              else
                for (final p in marks)
                  ListTile(
                    leading: const Icon(AppIcons.bookmarkActive),
                    title: Text('Page $p'),
                    onTap: () {
                      Ui.back();
                      c.jumpTo(p);
                    },
                    trailing: AppIconButton(
                      tooltip: 'Remove bookmark for page $p',
                      icon: AppIcons.close,
                      onPressed: () {
                        Ui.back();
                        c.removeBookmark(p);
                      },
                    ),
                  ),
            ];
            return ListView(shrinkWrap: true, children: items);
          },
        ),
      ),
    );
  }

  void _notesSheet({int? onlyPage}) => NotesSheet.show(
    notes: controller.notes,
    onlyPage: onlyPage,
    onAdd: controller.addNote,
    onEdit: controller.editNote,
    onDelete: controller.deleteNote,
    onJump: controller.jumpTo,
    addLabel: 'Add note to this page',
  );

  void _annotateSheet(BuildContext context) {
    Widget tool(IconData i, String label, PdfAnnotationMode m) => Obx(
      () => SheetAction(
        icon: i,
        label: label,
        selected: controller.annotationMode.value == m,
        onTap: () {
          controller.setAnnotationMode(m);
          Ui.back();
        },
      ),
    );
    Ui.sheet(
      SheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader(
              'Annotate',
              subtitle:
                  'Pick a tool, then select text on the page. Pick it again to stop.',
            ),
            tool(
              Icons.border_color_outlined,
              'Highlight',
              PdfAnnotationMode.highlight,
            ),
            tool(
              Icons.format_underlined,
              'Underline',
              PdfAnnotationMode.underline,
            ),
            tool(
              Icons.format_strikethrough,
              'Strikethrough',
              PdfAnnotationMode.strikethrough,
            ),
            tool(Icons.gesture, 'Squiggly', PdfAnnotationMode.squiggly),
            const Divider(),
            SheetAction(
              icon: Icons.sticky_note_2_outlined,
              label: 'Add note to this page',
              onTap: () {
                Ui.back();
                controller.addNote();
              },
            ),
            SheetAction(
              icon: Icons.notes_rounded,
              label:
                  controller.notes.isEmpty
                      ? 'Your notes'
                      : 'Your notes (${controller.notes.length})',
              onTap: () {
                Ui.back();
                _notesSheet();
              },
            ),
            SheetAction(
              icon: AppIcons.signature,
              label: 'Draw signature',
              onTap: () {
                Ui.back();
                _signature(context);
              },
            ),
            SheetAction(
              icon: AppIcons.undo,
              label: 'Undo last annotation',
              onTap: () {
                Ui.back();
                controller.undo.undo();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _aiSheet(BuildContext context) {
    final c = controller;
    Widget item(IconData i, String label, VoidCallback f) => SheetAction(
      icon: i,
      label: label,
      onTap: () {
        Ui.back();
        f();
      },
    );
    Ui.sheet(
      SheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader(
              'AI tools',
              subtitle: 'Text from this PDF is sent to the AI service.',
            ),
            item(
              AppIcons.summary,
              'Summarize whole document',
              () => Get.toNamed(Routes.summary, arguments: {'id': c.doc.id}),
            ),
            item(
              Icons.article_outlined,
              'Summarize this page (${c.page.value})',
              () => c.summarizePages(c.page.value, c.page.value),
            ),
            item(Icons.filter_none, 'Summarize a page range…', () async {
              final re = RegExp(r'^(\d+)\s*[-–]\s*(\d+)$');
              final r = await Ui.prompt(
                'Page range',
                hint: 'e.g. 3-7 (1–${c.pageCount.value})',
                ok: 'Summarize',
                validate: (v) {
                  final m = re.firstMatch(v);
                  if (m == null) return 'Use the form 3-7';
                  final a = int.parse(m[1]!), b = int.parse(m[2]!);
                  if (a < 1 || b < a || b > c.pageCount.value) {
                    return 'Pages must be within 1–${c.pageCount.value}';
                  }
                  return null;
                },
              );
              final m = re.firstMatch(r ?? '');
              if (m == null) return;
              c.summarizePages(int.parse(m[1]!), int.parse(m[2]!));
            }),
            item(
              AppIcons.chat,
              'Chat with this document',
              () => Get.toNamed(Routes.chat, arguments: {'id': c.doc.id}),
            ),
            const Divider(),
            item(AppIcons.translate, 'Translate this page', c.translatePage),
            item(
              AppIcons.translate,
              'Translate whole document',
              () => Get.toNamed(Routes.translate, arguments: {'id': c.doc.id}),
            ),
          ],
        ),
      ),
    );
  }

  void _viewSheet(BuildContext context) {
    final c = controller;
    Ui.sheet(
      SheetBody(
        child: Obx(
          () => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHeader('Reading view'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
                child: SegmentedButton<ReadingTheme>(
                  segments: const [
                    ButtonSegment(
                      value: ReadingTheme.light,
                      label: Text('Light'),
                      icon: Icon(Icons.light_mode_outlined),
                    ),
                    ButtonSegment(
                      value: ReadingTheme.sepia,
                      label: Text('Sepia'),
                      icon: Icon(Icons.local_cafe_outlined),
                    ),
                    ButtonSegment(
                      value: ReadingTheme.night,
                      label: Text('Night'),
                      icon: Icon(Icons.dark_mode_outlined),
                    ),
                  ],
                  selected: {c.theme.value},
                  onSelectionChanged: (s) => c.theme.value = s.first,
                ),
              ),
              const SizedBox(height: AppSpace.s),
              SwitchListTile(
                secondary: const Icon(Icons.view_day_outlined),
                title: const Text('Continuous scroll'),
                subtitle: const Text('Off shows one page at a time'),
                value: c.continuous.value,
                onChanged: (v) => c.continuous.value = v,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.view_carousel_outlined),
                title: const Text('Horizontal scrolling'),
                value: c.horizontal.value,
                onChanged: (v) => c.horizontal.value = v,
              ),
              ListTile(
                leading: const Icon(AppIcons.zoomIn),
                title: const Text('Zoom'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIconButton(
                      tooltip: 'Zoom out',
                      onPressed: c.zoomOut,
                      icon: AppIcons.zoomOut,
                    ),
                    AppIconButton(
                      tooltip: 'Zoom in',
                      onPressed: c.zoomIn,
                      icon: AppIcons.zoomIn,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _signature(BuildContext context) {
    if (!controller.loaded.value) return;
    // The pad stands for paper, so it is light (with dark ink) in both
    // themes, like the page the signature is stamped on.
    const paper = AppTokens.light;
    final sig = SignatureController(
      penStrokeWidth: 3,
      penColor: paper.ink,
      exportBackgroundColor: Colors.transparent,
    );
    Ui.sheet(
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            0,
            AppSpace.xl,
            AppSpace.l,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                'Add signature',
                padding: const EdgeInsets.only(bottom: AppSpace.m),
                subtitle:
                    'Sign below. It is placed at the bottom right of page ${controller.page.value}.',
              ),
              Container(
                decoration: BoxDecoration(
                  borderRadius: AppRadius.lgAll,
                  border: Border.all(color: paper.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Signature(
                  controller: sig,
                  height: 200,
                  backgroundColor: paper.subtle,
                ),
              ),
              const SizedBox(height: AppSpace.m),
              Row(
                children: [
                  Expanded(
                    child: AppButton.secondary(
                      'Clear',
                      expand: true,
                      onPressed: sig.clear,
                    ),
                  ),
                  const SizedBox(width: AppSpace.m),
                  Expanded(
                    flex: 2,
                    child: AppButton.primary(
                      'Place signature',
                      expand: true,
                      onPressed: () async {
                        if (sig.isEmpty) {
                          Ui.toast('Draw your signature first');
                          return;
                        }
                        final png = await sig.toPngBytes();
                        Ui.back();
                        if (png != null) await controller.stampSignature(png);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      isScrollControlled: true,
    ).whenComplete(
      // Dispose after the closing animation has stopped using it.
      () => Future.delayed(const Duration(milliseconds: 600), sig.dispose),
    );
  }
}
