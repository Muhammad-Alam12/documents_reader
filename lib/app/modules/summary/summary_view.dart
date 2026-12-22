import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/summary_result.dart';
import '../../routes/app_routes.dart';
import '../../services/export_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import 'summary_controller.dart';

class SummaryView extends GetView<SummaryController> {
  const SummaryView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Summary'),
        actions: [
          Obx(
            () =>
                controller.result.value == null
                    ? const SizedBox()
                    : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIconButton(
                          tooltip: 'Copy',
                          onPressed: controller.copy,
                          icon: AppIcons.copy,
                        ),
                        AppIconButton(
                          tooltip: 'Share',
                          onPressed: controller.share,
                          icon: AppIcons.share,
                        ),
                        PopupMenuButton<ExportFormat>(
                          tooltip: 'Export',
                          icon: const Icon(AppIcons.export),
                          onSelected: controller.export,
                          itemBuilder:
                              (_) => const [
                                PopupMenuItem(
                                  value: ExportFormat.pdf,
                                  child: Text('Export PDF'),
                                ),
                                PopupMenuItem(
                                  value: ExportFormat.docx,
                                  child: Text('Export DOCX'),
                                ),
                                PopupMenuItem(
                                  value: ExportFormat.txt,
                                  child: Text('Export TXT'),
                                ),
                              ],
                        ),
                      ],
                    ),
          ),
        ],
      ),
      body: Obx(() {
        final r = controller.result.value;
        final t = context.tokens;
        final tt = Theme.of(context).textTheme;
        return ListView(
          padding: pageInsets(context, top: AppSpace.xs, bottom: AppSpace.x4),
          children: [
            Text(controller.title, style: tt.headlineMedium),
            const SizedBox(height: AppSpace.xs),
            Text('Scope: ${controller.scope}', style: tt.bodySmall),
            const SizedBox(height: AppSpace.l),
            // Four modes do not fit narrow phones at large text sizes.
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<SummaryMode>(
                showSelectedIcon: false,
                segments:
                    SummaryMode.values
                        .map(
                          (m) => ButtonSegment(value: m, label: Text(m.label)),
                        )
                        .toList(),
                selected: {controller.mode.value},
                onSelectionChanged:
                    controller.loading.value
                        ? null
                        : (s) => controller.setMode(s.first),
              ),
            ),
            const SizedBox(height: AppSpace.xxl),
            if (controller.loading.value)
              GeneratedBlock(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: AppSpace.m),
                        Expanded(
                          child: Text(
                            controller.stage.value.isEmpty
                                ? 'Summarizing…'
                                : controller.stage.value,
                            style: tt.bodyMedium!.copyWith(color: t.secondary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.l),
                    const LoadingLines(lines: 8),
                  ],
                ),
              )
            else if (controller.error.value != null)
              StateView.error(
                title: 'Couldn\'t summarize',
                message: controller.error.value!,
                onAction: controller.retry,
                compact: true,
              )
            else if (r != null)
              ..._content(context, r),
          ],
        );
      }),
    );
  }

  List<Widget> _content(BuildContext context, SummaryResult r) {
    final tt = Theme.of(context).textTheme;
    final body = tt.bodyLarge!.copyWith(fontSize: 15);
    final accent = context.tokens.signal;
    Widget section(IconData icon, String title, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.m),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.l,
            14,
            AppSpace.l,
            AppSpace.s,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: accent),
                  const SizedBox(width: AppSpace.s),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: tt.bodyLarge!.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.s),
              child,
            ],
          ),
        ),
      ),
    );
    Widget bullets(List<String> xs) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final x in xs)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.s),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('•', style: body),
                const SizedBox(width: AppSpace.s),
                Expanded(child: SelectableText(x, style: body)),
              ],
            ),
          ),
      ],
    );
    Widget named(List<NamedText> xs) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final x in xs)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  x.title,
                  style: tt.titleSmall!.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                SelectableText(x.body, style: body),
              ],
            ),
          ),
      ],
    );

    return [
      GeneratedBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            section(
              Icons.visibility_outlined,
              'Overview',
              SelectableText(r.overview, style: body),
            ),
            if (r.keyTakeaways.isNotEmpty)
              section(
                Icons.lightbulb_outline_rounded,
                'Key takeaways',
                bullets(r.keyTakeaways),
              ),
            if (r.importantPoints.isNotEmpty)
              section(
                Icons.checklist_rounded,
                'Important points',
                bullets(r.importantPoints),
              ),
            if (r.chapters.isNotEmpty)
              section(
                Icons.menu_book_rounded,
                'Chapter by chapter',
                named(r.chapters),
              ),
            if (r.terms.isNotEmpty)
              section(
                Icons.spellcheck_rounded,
                'Important terms',
                named(r.terms),
              ),
            if (r.dates.isNotEmpty)
              section(Icons.event_rounded, 'Dates', bullets(r.dates)),
            if (r.names.isNotEmpty)
              section(Icons.people_outline_rounded, 'Names', bullets(r.names)),
            if (r.actionItems.isNotEmpty)
              section(
                Icons.task_alt_rounded,
                'Action items',
                bullets(r.actionItems),
              ),
            if (r.conclusion.isNotEmpty)
              section(
                Icons.flag_outlined,
                'Conclusion',
                SelectableText(r.conclusion, style: body),
              ),
          ],
        ),
      ),
      const AiNotice(),
      const SizedBox(height: AppSpace.l),
      Wrap(
        spacing: AppSpace.m,
        runSpacing: AppSpace.s,
        children: [
          AppButton.secondary(
            'Regenerate',
            icon: AppIcons.refresh,
            onPressed: () => controller.run(force: true),
          ),
          if (controller.doc != null)
            AppButton.primary(
              'Ask questions',
              icon: AppIcons.chat,
              onPressed:
                  () => Get.toNamed(
                    Routes.chat,
                    arguments: {'id': controller.doc!.id},
                  ),
            ),
        ],
      ),
    ];
  }
}
