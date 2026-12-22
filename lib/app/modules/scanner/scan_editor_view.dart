import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../services/document_scanner_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import 'scan_editor_controller.dart';

class ScanEditorView extends GetView<ScanEditorController> {
  const ScanEditorView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    if (controller.pages.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Review scan')),
        body: StateView(
          icon: AppIcons.scan,
          title: 'No pages',
          message: 'Nothing was scanned. Go back and scan or import again.',
          actionLabel: 'Go back',
          onAction: () => Ui.back(),
        ),
      );
    }
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      // The preview shrinks instead of overflowing when a name dialog opens.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Obx(
          () => Text(
            '${controller.pages.length} page${controller.pages.length == 1 ? '' : 's'}',
          ),
        ),
        actions: [
          AppIconButton(
            tooltip: 'Add pages',
            onPressed: controller.addMore,
            icon: AppIcons.addPage,
          ),
          AppIconButton(
            tooltip: 'Extract text',
            onPressed: controller.extractText,
            icon: AppIcons.ocr,
          ),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
      body: Obx(() {
        if (controller.pages.isEmpty) return const SizedBox.shrink();
        final p = controller.page;
        final busy = controller.working.value;
        return Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: InteractiveViewer(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.l),
                        child: Semantics(
                          image: true,
                          label: 'Page ${controller.current.value + 1} preview',
                          child:
                              p.processed != null
                                  ? Image.memory(
                                    p.processed!,
                                    fit: BoxFit.contain,
                                    gaplessPlayback: true,
                                  )
                                  : Image.file(
                                    File(p.src),
                                    fit: BoxFit.contain,
                                  ),
                        ),
                      ),
                    ),
                  ),
                  if (busy) const Center(child: CircularProgressIndicator()),
                ],
              ),
            ),
            // Reversible edits on the left, delete set apart on the right.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: AppSpace.s),
                      child: Text(
                        'Page ${controller.current.value + 1} of ${controller.pages.length}',
                        style: tt.labelMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  AppIconButton(
                    tooltip: 'Rotate',
                    onPressed: busy ? null : () => controller.apply(rotate: 1),
                    icon: AppIcons.rotate,
                  ),
                  AppIconButton(
                    tooltip: 'Crop',
                    onPressed: busy ? null : controller.cropPage,
                    icon: AppIcons.crop,
                  ),
                  Container(
                    width: 1,
                    height: 24,
                    margin: const EdgeInsets.symmetric(horizontal: AppSpace.s),
                    color: t.border,
                  ),
                  AppIconButton(
                    tooltip: 'Delete page',
                    onPressed: busy ? null : controller.deleteCurrent,
                    icon: AppIcons.delete,
                    color: t.error,
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
                children: [
                  for (final f in ScanFilter.values)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.xs,
                      ),
                      child: ChoiceChip(
                        label: Text(switch (f) {
                          ScanFilter.original => 'Original',
                          ScanFilter.enhance => 'Enhance',
                          ScanFilter.grayscale => 'Grayscale',
                          ScanFilter.blackWhite => 'B & W',
                        }),
                        selected: p.filter == f,
                        onSelected:
                            busy ? null : (_) => controller.apply(filter: f),
                      ),
                    ),
                ],
              ),
            ),
            _slider(
              context,
              'Brightness',
              p.brightness,
              -60,
              60,
              (v) => controller.apply(brightness: v),
            ),
            _slider(
              context,
              'Contrast',
              p.contrast,
              60,
              160,
              (v) => controller.apply(contrast: v),
            ),
            _strip(context),
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.xs),
              child: Text(
                'Tap a page to edit it · hold and drag to reorder',
                style: tt.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        );
      }),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: t.surface,
          border: Border(top: BorderSide(color: t.border)),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.l,
              AppSpace.m,
              AppSpace.l,
              AppSpace.m,
            ),
            child: Row(
              children: [
                Expanded(
                  child: AppButton.secondary(
                    'Save images',
                    expand: true,
                    onPressed: controller.saveImages,
                  ),
                ),
                const SizedBox(width: AppSpace.m),
                Expanded(
                  child: AppButton.primary(
                    'Save PDF',
                    icon: AppIcons.pdf,
                    expand: true,
                    onPressed: controller.savePdf,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Page thumbnails; the selected one has a thick signal frame and a
  /// check badge (not colour alone).
  Widget _strip(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      height: 104,
      child: ReorderableListView.builder(
        scrollDirection: Axis.horizontal,
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.m,
          vertical: AppSpace.s,
        ),
        itemCount: controller.pages.length,
        onReorderItem: controller.reorderItem,
        itemBuilder: (_, i) {
          final pg = controller.pages[i];
          final sel = i == controller.current.value;
          return ReorderableDelayedDragStartListener(
            key: ValueKey(pg),
            index: i,
            child: Semantics(
              button: true,
              selected: sel,
              label: 'Page ${i + 1}',
              child: GestureDetector(
                onTap: () => controller.current.value = i,
                child: Container(
                  width: 64,
                  margin: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
                  decoration: BoxDecoration(
                    color: t.subtle,
                    borderRadius: AppRadius.smAll,
                    border: Border.all(
                      color: sel ? t.signal : t.border,
                      width: sel ? 3 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      pg.processed != null
                          ? Image.memory(pg.processed!, fit: BoxFit.cover)
                          : Image.file(
                            File(pg.src),
                            fit: BoxFit.cover,
                            cacheWidth: 128,
                          ),
                      Positioned(
                        left: 3,
                        bottom: 3,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: sel ? t.signal : t.surface,
                            borderRadius: AppRadius.smAll,
                          ),
                          child: Text(
                            '${i + 1}',
                            style: Theme.of(context).textTheme.labelSmall!
                                .copyWith(color: sel ? t.onSignal : t.ink),
                          ),
                        ),
                      ),
                      if (sel)
                        Positioned(
                          right: 3,
                          top: 3,
                          child: Icon(
                            Icons.check_circle,
                            size: 18,
                            color: t.signal,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _slider(
    BuildContext context,
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onEnd,
  ) {
    final v = value.obs;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Obx(
              () => Slider(
                semanticFormatterCallback: (x) => '$label ${x.round()}',
                value: v.value.clamp(min, max),
                min: min,
                max: max,
                onChanged: (x) => v.value = x,
                onChangeEnd: onEnd,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
