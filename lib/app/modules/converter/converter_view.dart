import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../services/convert/pdf_to_pptx.dart';
import '../../services/converter_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/document_row.dart';
import '../../widgets/feedback.dart';
import '../../widgets/file_icon.dart';
import 'converter_controller.dart';

/// Select file -> Select format -> Convert -> Save / Share.
class ConverterView extends GetView<ConverterController> {
  const ConverterView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Obx(() {
        final t = context.tokens;
        final tt = Theme.of(context).textTheme;
        final src = c.source.value;
        final res = c.result.value;
        return ListView(
          padding: pageInsets(context, top: AppSpace.s),
          children: [
            _stepTitle(context, 1, 'Select a file', done: src != null),
            if (src == null) ...[
              Text(
                c.from == ConvFrom.any
                    ? 'PDF, Word, Excel, CSV, PowerPoint, images or text.'
                    : 'Choose a ${c.from.label} file.',
                style: tt.bodySmall,
              ),
              const SizedBox(height: AppSpace.m),
              AppButton.primary(
                'Choose from Documents',
                icon: AppIcons.documents,
                expand: true,
                onPressed: () => _pickSheet(context),
              ),
              const SizedBox(height: AppSpace.s),
              AppButton.secondary(
                'Import from phone',
                icon: AppIcons.import,
                expand: true,
                onPressed: c.importFromDevice,
              ),
            ] else
              DocumentRow(
                doc: src,
                onTap: () => _pickSheet(context),
                onMore: () => _pickSheet(context),
              ),
            if (src != null) ...[
              _stepTitle(
                context,
                2,
                'Convert to',
                done: c.target.value != null,
              ),
              Wrap(
                spacing: AppSpace.s,
                runSpacing: AppSpace.s,
                children: [
                  for (final target in c.targets)
                    ChoiceChip(
                      label: Text(target.label),
                      avatar: Icon(_icon(target), size: 18),
                      selected: c.target.value == target,
                      onSelected:
                          c.working.value ? null : (_) => c.choose(target),
                    ),
                ],
              ),
              if (c.limits != null) ...[
                const SizedBox(height: AppSpace.m),
                StatusBanner(
                  message: c.limits!,
                  kind: StateKind.empty,
                  icon: AppIcons.info,
                ),
              ],
              if (c.showsPdfWordModes) ...[
                const SizedBox(height: AppSpace.s),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Keep exact look'),
                  subtitle: const Text(
                    'Each page as a picture, identical to the PDF. The text '
                    'is kept as hidden text. Off: editable text and tables.',
                  ),
                  value: c.exactLook.value,
                  onChanged:
                      c.working.value ? null : (v) => c.exactLook.value = v,
                ),
              ],
              if (c.showsPdfSlideModes) ...[
                const SizedBox(height: AppSpace.s),
                Text('Slides', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: AppSpace.xs),
                Wrap(
                  spacing: AppSpace.s,
                  runSpacing: AppSpace.xs,
                  children: [
                    for (final (m, label) in const [
                      (PdfSlideMode.layered, 'Page + editable text'),
                      (PdfSlideMode.editable, 'Editable only'),
                      (PdfSlideMode.picture, 'Picture only'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: c.slideMode.value == m,
                        onSelected:
                            c.working.value
                                ? null
                                : (_) => c.slideMode.value = m,
                      ),
                  ],
                ),
                const SizedBox(height: AppSpace.s),
              ],
              _stepTitle(context, 3, 'Convert', done: res != null),
              AppButton.primary(
                c.working.value
                    ? c.status.value
                    : (c.target.value == null
                        ? 'Choose a format'
                        : 'Convert to ${c.target.value!.label}'),
                icon: Icons.sync_alt_rounded,
                expand: true,
                loading: c.working.value,
                onPressed:
                    c.target.value == null || c.working.value
                        ? null
                        : c.convert,
              ),
              if (c.working.value) ...[
                const SizedBox(height: AppSpace.m),
                ProgressPanel(
                  label:
                      c.status.value.isEmpty ? 'Converting…' : c.status.value,
                  value: c.fraction.value,
                ),
              ] else if (c.error.value != null && res == null) ...[
                const SizedBox(height: AppSpace.m),
                StatusBanner(
                  message: c.error.value!,
                  actionLabel: 'Retry',
                  onAction: c.convert,
                ),
              ],
            ],
            if (res != null) ...[
              _stepTitle(context, 4, 'Save or share', done: false),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.l),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(AppIcons.success, color: t.success),
                          const SizedBox(width: AppSpace.s),
                          Expanded(
                            child: Text(
                              res.docs.length == 1
                                  ? res.docs.first.name
                                  : '${res.docs.length} files created',
                              style: tt.titleSmall,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.xs),
                      Text('Saved in Documents.', style: tt.bodySmall),
                      if (res.note != null) ...[
                        const SizedBox(height: AppSpace.xs),
                        Text(res.note!, style: tt.bodySmall),
                      ],
                      const SizedBox(height: AppSpace.l),
                      AppButton.primary(
                        res.docs.length == 1 ? 'Open' : 'Open first file',
                        icon: AppIcons.open,
                        expand: true,
                        onPressed: c.open,
                      ),
                      const SizedBox(height: AppSpace.s),
                      Row(
                        children: [
                          Expanded(
                            child: AppButton.secondary(
                              'Save to device',
                              icon: AppIcons.export,
                              expand: true,
                              onPressed: c.saveToDevice,
                            ),
                          ),
                          const SizedBox(width: AppSpace.s),
                          Expanded(
                            child: AppButton.secondary(
                              'Share',
                              icon: AppIcons.share,
                              expand: true,
                              onPressed: c.share,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.xs),
                      AppButton.tertiary(
                        'Convert another file',
                        expand: true,
                        onPressed: c.again,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      }),
    );
  }

  static IconData _icon(ConvTarget t) => switch (t) {
    ConvTarget.pdf => AppIcons.pdf,
    ConvTarget.docx => Icons.description_rounded,
    ConvTarget.xlsx => Icons.grid_on_rounded,
    ConvTarget.pptx => Icons.slideshow_rounded,
    ConvTarget.images => AppIcons.image,
    ConvTarget.txt => AppIcons.ocr,
    ConvTarget.csv => Icons.table_rows_rounded,
  };

  Widget _stepTitle(
    BuildContext context,
    int n,
    String title, {
    required bool done,
  }) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xl, bottom: AppSpace.s),
      child: Row(
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: done ? t.signal : t.signalTint,
            foregroundColor: done ? t.onSignal : t.signal,
            child:
                done
                    ? const Icon(AppIcons.check, size: 16)
                    : Text(
                      '$n',
                      style: tt.labelLarge!.copyWith(
                        color: t.signal,
                        fontSize: 13,
                      ),
                    ),
          ),
          const SizedBox(width: AppSpace.m),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: tt.titleMedium),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickSheet(BuildContext context) async {
    final c = controller;
    final list = c.candidates;
    final picked = await Ui.sheet<DocumentModel>(
      SafeArea(
        child: SizedBox(
          height: Get.height * 0.7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                'Select a file',
                subtitle:
                    list.isEmpty
                        ? null
                        : 'Files in Documents that can be converted.',
              ),
              Expanded(
                child:
                    list.isEmpty
                        ? StateView(
                          title: 'No files to convert',
                          message:
                              'Import a ${c.from == ConvFrom.any ? '' : '${c.from.label} '}file from your phone first.',
                          icon: AppIcons.documents,
                          actionLabel: 'Import from phone',
                          actionIcon: AppIcons.import,
                          onAction: () {
                            Ui.back();
                            c.importFromDevice();
                          },
                        )
                        : ListView(
                          children: [
                            for (final d in list)
                              ListTile(
                                leading: FileIcon(ext: d.ext),
                                title: Text(
                                  d.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(documentMeta(d)),
                                onTap: () => Ui.back(d),
                              ),
                          ],
                        ),
              ),
            ],
          ),
        ),
      ),
      isScrollControlled: true,
    );
    if (picked != null) c.pick(picked);
  }
}
