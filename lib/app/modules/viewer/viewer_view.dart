import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../routes/app_routes.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/notes_sheet.dart';
import '../documents/doc_actions.dart';
import 'sheet_grid.dart';
import 'slide_deck_view.dart';
import 'viewer_controller.dart';

class ViewerView extends GetView<ViewerController> {
  const ViewerView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    final d = controller.doc;
    return Scaffold(
      appBar: AppBar(
        // Reactive so a rename from the ⋯ sheet shows immediately.
        title: Obx(() {
          controller.repo.docs.length;
          return Text(
            d.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          );
        }),
        actions: [
          Obx(
            () =>
                !controller.hasVisual
                    ? const SizedBox.shrink()
                    : AppIconButton(
                      tooltip:
                          controller.showingVisual
                              ? 'Show as text'
                              : (controller.isGrid
                                  ? 'Show as spreadsheet'
                                  : controller.isWord
                                  ? 'Show pages'
                                  : 'Show as slides'),
                      onPressed: controller.toggleVisual,
                      icon:
                          controller.showingVisual
                              ? Icons.notes_rounded
                              : (controller.isGrid
                                  ? Icons.grid_on_rounded
                                  : controller.isWord
                                  ? Icons.article_rounded
                                  : Icons.slideshow_rounded),
                    ),
          ),
          Obx(
            () =>
                controller.text.value == null || controller.showingVisual
                    ? const SizedBox.shrink()
                    : PopupMenuButton<double>(
                      tooltip: 'Text size',
                      icon: const Icon(AppIcons.textSize),
                      onSelected: controller.zoomText,
                      itemBuilder:
                          (_) => const [
                            PopupMenuItem(value: 2, child: Text('Larger text')),
                            PopupMenuItem(
                              value: -2,
                              child: Text('Smaller text'),
                            ),
                          ],
                    ),
          ),
          if (controller.notesAvailable)
            Obx(
              () => AppIconButton(
                tooltip:
                    controller.notes.isEmpty
                        ? 'Notes'
                        : 'Notes (${controller.notes.length})',
                selected: controller.notes.isNotEmpty,
                onPressed:
                    () => NotesSheet.show(
                      notes: controller.notes,
                      onAdd: controller.addNote,
                      onEdit: controller.editNote,
                      onDelete: controller.deleteNote,
                    ),
                icon: Icons.sticky_note_2_outlined,
                selectedIcon: Icons.sticky_note_2_rounded,
              ),
            ),
          AppIconButton(
            tooltip: 'Open in app',
            onPressed: controller.openExternal,
            icon: AppIcons.open,
          ),
          AppIconButton(
            tooltip: 'More',
            onPressed: () => DocActions.show(d),
            icon: AppIcons.more,
          ),
        ],
      ),
      body: Obx(() {
        if (controller.loading.value) {
          return const Padding(
            padding: EdgeInsets.all(AppSpace.xxl),
            child: LoadingLines(lines: 12),
          );
        }
        if (controller.error.value != null) {
          return StateView(
            icon: Icons.insert_drive_file_outlined,
            title: 'Preview not available',
            message: controller.error.value!,
            actionLabel: 'Open in another app',
            actionIcon: AppIcons.open,
            onAction: controller.openExternal,
          );
        }
        if (controller.showingVisual) {
          final pg = controller.pages.value;
          if (pg != null) {
            return SfPdfViewer.memory(
              pg,
              canShowScrollHead: true,
              pageSpacing: 8,
            );
          }
          final wb = controller.workbook.value;
          if (wb != null) return SheetGrid(workbook: wb);
          return SlideDeckView(
            deck: controller.deck.value!,
            onOpenExternal: controller.openExternal,
          );
        }
        if (controller.isImage && controller.text.value == null) {
          return InteractiveViewer(
            maxScale: 6,
            child: Center(
              child: Image.file(
                File(d.path),
                errorBuilder: (_, _, _) => _heicFallback(),
              ),
            ),
          );
        }
        final t = controller.text.value!;
        if (t.isEmpty && controller.pagesLoading.value) {
          return const Padding(
            padding: EdgeInsets.all(AppSpace.xxl),
            child: LoadingLines(lines: 12),
          );
        }
        if (t.isEmpty) {
          return StateView(
            icon: AppIcons.ocr,
            title: 'No text in this file',
            message: 'The file is empty or has no readable text.',
            actionLabel: 'Open in another app',
            actionIcon: AppIcons.open,
            onAction: controller.openExternal,
          );
        }
        final q = controller.query.value.toLowerCase();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.l,
                AppSpace.xs,
                AppSpace.l,
                AppSpace.s,
              ),
              child: TextField(
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(AppIcons.search),
                  hintText: 'Search text',
                  suffixText:
                      q.isEmpty
                          ? null
                          : '${_count(t.full.toLowerCase(), q)} found',
                ),
                onChanged: (v) => controller.query.value = v,
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: pageInsets(context, bottom: 120),
                itemCount: t.pages.length,
                itemBuilder:
                    (_, i) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (t.pages.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: AppSpace.l,
                              bottom: AppSpace.s,
                            ),
                            child: Text(
                              _sectionLabel(i),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        _highlighted(context, t.pages[i], q),
                      ],
                    ),
              ),
            ),
          ],
        );
      }),
      bottomNavigationBar: Obx(() {
        final t = context.tokens;
        final hasText = controller.text.value != null;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: t.surface,
            border: Border(top: BorderSide(color: t.border)),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.s,
                vertical: AppSpace.xs,
              ),
              child: Row(
                children: [
                  if (controller.isImage && !hasText)
                    Expanded(
                      flex: 2,
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.xs),
                        child: AppButton.primary(
                          'Extract text',
                          icon: AppIcons.ocr,
                          expand: true,
                          onPressed: controller.ocrImage,
                        ),
                      ),
                    ),
                  if (hasText) ...[
                    _act(
                      context,
                      AppIcons.summary,
                      'Summary',
                      () =>
                          Get.toNamed(Routes.summary, arguments: {'id': d.id}),
                    ),
                    _act(
                      context,
                      AppIcons.chat,
                      'Ask AI',
                      () => Get.toNamed(Routes.chat, arguments: {'id': d.id}),
                    ),
                    _act(
                      context,
                      AppIcons.translate,
                      'Translate',
                      () => Get.toNamed(
                        Routes.translate,
                        arguments: {'id': d.id},
                      ),
                    ),
                  ],
                  _act(
                    context,
                    AppIcons.pdf,
                    'To PDF',
                    controller.convertToPdf,
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  String _sectionLabel(int i) => switch (controller.doc.ext) {
    'pptx' || 'ppt' || 'odp' => 'Slide ${i + 1}',
    'xlsx' || 'xls' || 'ods' => 'Sheet ${i + 1}',
    'epub' => 'Chapter ${i + 1}',
    _ => 'Page ${i + 1}',
  };

  Widget _act(BuildContext context, IconData i, String l, VoidCallback f) =>
      Expanded(
        child: InkWell(
          borderRadius: AppRadius.mdAll,
          onTap: f,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(i),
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
                    color: context.tokens.secondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _heicFallback() => StateView(
    icon: Icons.image_not_supported_outlined,
    title: 'Can\'t display this image here',
    message:
        'HEIC preview depends on your device. You can still extract text or open it in another app.',
    actionLabel: 'Open in another app',
    onAction: controller.openExternal,
  );

  int _count(String hay, String needle) {
    if (needle.isEmpty) return 0;
    var c = 0, i = 0;
    while ((i = hay.indexOf(needle, i)) != -1) {
      c++;
      i += needle.length;
    }
    return c;
  }

  Widget _highlighted(BuildContext context, String text, String q) {
    final style = Theme.of(context).textTheme.bodyLarge!.copyWith(
      fontSize: controller.fontSize.value,
      height: 1.6,
    );
    if (q.isEmpty) return SelectableText(text, style: style);
    final spans = <TextSpan>[];
    final lower = text.toLowerCase();
    var start = 0;
    int idx;
    while ((idx = lower.indexOf(q, start)) != -1) {
      spans.add(TextSpan(text: text.substring(start, idx)));
      spans.add(
        TextSpan(
          text: text.substring(idx, idx + q.length),
          style: TextStyle(
            backgroundColor: context.tokens.signal.withValues(alpha: 0.3),
          ),
        ),
      );
      start = idx + q.length;
    }
    spans.add(TextSpan(text: text.substring(start)));
    return SelectableText.rich(
      TextSpan(
        style: style.copyWith(color: Theme.of(context).colorScheme.onSurface),
        children: spans,
      ),
    );
  }
}
