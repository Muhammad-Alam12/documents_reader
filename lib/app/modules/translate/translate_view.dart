import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/ui_helpers.dart';
import '../../services/export_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/feedback.dart';
import '../../widgets/language_picker.dart';
import 'translate_controller.dart';

class TranslateView extends GetView<TranslateController> {
  const TranslateView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Translate'),
        actions: [
          AppIconButton(
            tooltip: 'History',
            onPressed: _historySheet,
            icon: AppIcons.history,
          ),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
      body: Obx(() {
        final wide = MediaQuery.sizeOf(context).width > 720;
        Widget box(Widget w) => SliverToBoxAdapter(child: w);
        // The text panel fills what is left, but never less than room for
        // its header and a few lines: on a small phone with large text and
        // an error banner the page scrolls instead of squeezing it.
        final panelMin = MediaQuery.textScalerOf(context).scale(200);
        final upper = CustomScrollView(
          slivers: [
            // language bar
            box(
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.l,
                  AppSpace.xs,
                  AppSpace.l,
                  AppSpace.s,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _langButton(
                        context,
                        controller.source.value.code == 'auto' &&
                                controller.detected.isNotEmpty
                            ? 'Detected: ${controller.detected.value}'
                            : controller.source.value.name,
                        () async {
                          final l = await pickLanguage(
                            allowAuto: true,
                            current: controller.source.value,
                          );
                          if (l != null) controller.source.value = l;
                        },
                      ),
                    ),
                    AppIconButton(
                      tooltip: 'Swap languages',
                      onPressed: controller.swap,
                      icon: AppIcons.swap,
                    ),
                    Expanded(
                      child: _langButton(
                        context,
                        controller.target.value.name,
                        () async {
                          final l = await pickLanguage(
                            current: controller.target.value,
                          );
                          if (l != null) controller.setTarget(l);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!wide && controller.output.isNotEmpty)
              box(
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Original')),
                      ButtonSegment(value: true, label: Text('Translated')),
                    ],
                    selected: {controller.showTranslated.value},
                    onSelectionChanged:
                        (s) => controller.showTranslated.value = s.first,
                  ),
                ),
              ),
            if (controller.loadingDoc.value || controller.busy.value)
              box(
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.l,
                    AppSpace.s,
                    AppSpace.l,
                    0,
                  ),
                  child: ProgressPanel(
                    label:
                        controller.stage.value.isEmpty
                            ? (controller.loadingDoc.value
                                ? 'Reading document…'
                                : 'Translating…')
                            : controller.stage.value,
                    value: controller.fraction.value,
                  ),
                ),
              ),
            if (controller.error.value != null)
              box(
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.l,
                    AppSpace.s,
                    AppSpace.l,
                    0,
                  ),
                  child: StatusBanner(
                    icon:
                        controller.quotaError.value
                            ? AppIcons.quota
                            : AppIcons.error,
                    message: controller.error.value!,
                    actionLabel: 'Retry',
                    onAction: controller.retry,
                  ),
                ),
              ),
            SliverLayoutBuilder(
              builder:
                  (_, sc) => box(
                    SizedBox(
                      // Stable while scrolling: based on layout, not paint.
                      height: (sc.viewportMainAxisExtent -
                              sc.precedingScrollExtent)
                          .clamp(panelMin, double.infinity),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.l),
                        child:
                            wide
                                ? Row(
                                  children: [
                                    Expanded(child: _original(context)),
                                    const SizedBox(width: AppSpace.m),
                                    Expanded(child: _translated(context)),
                                  ],
                                )
                                : (controller.output.isNotEmpty &&
                                    controller.showTranslated.value)
                                ? _translated(context)
                                : _original(context),
                      ),
                    ),
                  ),
            ),
          ],
        );
        // In the body (not bottomNavigationBar) so it stays above the
        // keyboard while typing.
        final button = DecoratedBox(
          decoration: BoxDecoration(
            color: context.tokens.surface,
            border: Border(top: BorderSide(color: context.tokens.border)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.l,
                AppSpace.m,
                AppSpace.l,
                AppSpace.m,
              ),
              child: Obx(() {
                final busy = controller.busy.value;
                return AppButton.primary(
                  busy
                      ? (controller.progress.isEmpty
                          ? 'Translating…'
                          : 'Translating… ${controller.progress.value}')
                      : 'Translate',
                  icon: AppIcons.translate,
                  expand: true,
                  onPressed:
                      busy || controller.loadingDoc.value
                          ? null
                          : controller.translate,
                );
              }),
            ),
          ),
        );
        // Small phone + large text + keyboard/error banner: the Translate
        // button stays pinned and the rest scrolls instead of overflowing.
        return Column(children: [Expanded(child: upper), button]);
      }),
    );
  }

  Widget _langButton(BuildContext c, String label, VoidCallback onTap) =>
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
        ),
        onPressed: onTap,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: AppSpace.xs),
            const Icon(AppIcons.expand, size: 20),
          ],
        ),
      );

  Widget _panel(
    BuildContext c,
    String label,
    Widget child, {
    List<Widget> actions = const [],
  }) {
    final t = c.tokens;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.xs, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: kTouchTarget,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(c).textTheme.labelSmall,
                  ),
                ),
                ...actions,
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: AppSpace.l),
              child: child,
            ),
          ),
        ],
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: AppRadius.lgAll,
        border: Border.all(color: t.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  Widget _original(BuildContext c) => _panel(
    c,
    'Original',
    controller.loadingDoc.value
        ? const LoadingLines(lines: 8)
        : TextField(
          controller: controller.input,
          maxLines: null,
          expands: true,
          textAlignVertical: TextAlignVertical.top,
          decoration: const InputDecoration(
            hintText:
                'Type or paste text here, or open a document and choose Translate.',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
          ),
        ),
    actions: [
      AppIconButton(
        tooltip: 'Clear',
        onPressed: controller.clearInput,
        icon: AppIcons.close,
        size: 20,
      ),
    ],
  );

  Widget _translated(BuildContext c) => _panel(
    c,
    controller.target.value.name,
    controller.busy.value && controller.output.isEmpty
        ? const LoadingLines(lines: 8)
        : controller.output.isEmpty
        ? Center(
          child: Text(
            'The translation will appear here.',
            textAlign: TextAlign.center,
            style: Theme.of(
              c,
            ).textTheme.bodyMedium!.copyWith(color: c.tokens.secondary),
          ),
        )
        : SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (controller.engine.value == 'google')
                Text(
                  'Translated with Google Translate',
                  style: Theme.of(
                    c,
                  ).textTheme.labelMedium!.copyWith(color: c.tokens.secondary),
                )
              else
                const GeneratedLabel(),
              const SizedBox(height: AppSpace.s),
              SelectableText(
                controller.output.value,
                style: Theme.of(c).textTheme.bodyLarge,
              ),
              if (controller.engine.value != 'google') const AiNotice(),
            ],
          ),
        ),
    actions:
        controller.output.isEmpty || controller.busy.value
            ? []
            : [
              AppIconButton(
                tooltip: 'Copy',
                onPressed: controller.copy,
                icon: AppIcons.copy,
                size: 20,
              ),
              AppIconButton(
                tooltip: 'Share',
                onPressed: controller.share,
                icon: AppIcons.share,
                size: 20,
              ),
              PopupMenuButton<ExportFormat>(
                tooltip: 'Save as',
                icon: const Icon(AppIcons.export, size: 20),
                onSelected: controller.save,
                itemBuilder:
                    (_) => const [
                      PopupMenuItem(
                        value: ExportFormat.pdf,
                        child: Text('Save as new PDF'),
                      ),
                      PopupMenuItem(
                        value: ExportFormat.docx,
                        child: Text('Save as DOCX'),
                      ),
                      PopupMenuItem(
                        value: ExportFormat.txt,
                        child: Text('Save as TXT'),
                      ),
                    ],
              ),
            ],
  );

  void _historySheet() => Ui.sheet(
    Obx(() {
      final items = controller.history;
      return ListView(
        shrinkWrap: true,
        children: [
          const SheetHeader(
            'Translation history',
            subtitle: 'Kept on this device.',
          ),
          if (items.isEmpty)
            const StateView(
              compact: true,
              icon: AppIcons.history,
              title: 'No translations yet',
              message: 'Finished translations are listed here.',
            )
          else
            for (final r in items)
              ListTile(
                leading: const Icon(AppIcons.translate),
                title: Text(
                  r.sourceText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${r.from.isEmpty ? 'Detected' : r.from} → ${r.to} · ${Fmt.date(r.at)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () {
                  Ui.back();
                  controller.restore(r);
                },
                trailing: AppIconButton(
                  tooltip: 'Remove from history',
                  icon: AppIcons.close,
                  onPressed: () => controller.removeFromHistory(r),
                ),
              ),
        ],
      );
    }),
  );
}
