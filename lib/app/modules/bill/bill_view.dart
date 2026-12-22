import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/rows.dart';
import '../viewer/sheet_grid.dart';
import 'bill_controller.dart';

/// Scan bill to Excel.
class BillView extends GetView<BillController> {
  const BillView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Obx(
      () => Scaffold(
        appBar: AppBar(
          title: Text(
            switch (c.stage.value) {
              BillStage.edit => 'Check the bill',
              BillStage.done => 'Excel file ready',
              _ => 'Scan bill to Excel',
            },
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (c.stage.value == BillStage.done)
              AppIconButton(
                icon: AppIcons.add,
                tooltip: 'Scan another bill',
                onPressed: c.startOver,
              ),
          ],
        ),
        body: switch (c.stage.value) {
          BillStage.start => _start(context),
          BillStage.working => StateView.loading(
            title: c.status.value,
            message: 'This takes a few seconds.',
          ),
          BillStage.edit => _edit(context),
          BillStage.done => _done(context),
        },
        bottomNavigationBar: switch (c.stage.value) {
          BillStage.edit => _bar(
            context,
            AppButton.primary(
              'Create Excel file',
              icon: Icons.grid_on_rounded,
              expand: true,
              onPressed: c.createExcel,
            ),
          ),
          BillStage.done => _bar(context, _doneActions()),
          _ => null,
        },
      ),
    );
  }

  Widget _bar(BuildContext context, Widget child) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.page,
        AppSpace.s,
        AppSpace.page,
        AppSpace.m,
      ),
      child: child,
    ),
  );

  // ------------------------------------------------------------------ start
  Widget _start(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final c = controller;
    Widget step(IconData icon, String title, String body, Color color) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconBadge(icon, color: color),
              const SizedBox(width: AppSpace.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: tt.titleSmall),
                    const SizedBox(height: 2),
                    Text(body, style: tt.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        );
    return ListView(
      padding: pageInsets(context, top: AppSpace.l),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBadge(Icons.receipt_long_rounded, color: t.fileSheet),
                const SizedBox(height: AppSpace.m),
                Text('Turn a bill into a spreadsheet', style: tt.titleLarge),
                const SizedBox(height: AppSpace.xs),
                Text(
                  'Photograph a bill, receipt or invoice. DocuAI reads it and '
                  'makes an Excel file with the shop, date, items, quantities, '
                  'prices and totals. You can check and edit everything first.',
                  style: tt.bodyMedium!.copyWith(color: t.secondary),
                ),
                const SizedBox(height: AppSpace.l),
                AppButton.primary(
                  'Scan with camera',
                  icon: AppIcons.camera,
                  expand: true,
                  onPressed: c.fromCamera,
                ),
                const SizedBox(height: AppSpace.s),
                AppButton.secondary(
                  'Choose a photo',
                  icon: AppIcons.photos,
                  expand: true,
                  onPressed: c.fromGallery,
                ),
                const SizedBox(height: AppSpace.xs),
                Center(
                  child: AppButton.tertiary(
                    'Type it in instead',
                    onPressed: c.enterManually,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SectionHeader('How it works'),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.l,
              vertical: AppSpace.s,
            ),
            child: Column(
              children: [
                step(
                  AppIcons.ocr,
                  'Read the text',
                  'Text recognition runs on this phone (or with AI, if you '
                      'chose All languages in Settings).',
                  t.fileImage,
                ),
                step(
                  AppIcons.ai,
                  'Organise it',
                  'With your OK, only the text (not the photo) is sent to the '
                      'Groq AI to put it into columns. Without AI, each line '
                      'becomes a row.',
                  t.aiInk,
                ),
                step(
                  Icons.grid_on_rounded,
                  'Get an Excel file',
                  'Saved in Documents. Open it, save it to your phone, or '
                      'share it.',
                  t.fileSheet,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------- edit
  Widget _field(
    TextEditingController ctl,
    String label, {
    bool number = false,
    TextInputAction action = TextInputAction.next,
  }) => TextField(
    controller: ctl,
    decoration: InputDecoration(labelText: label, isDense: true),
    textInputAction: action,
    keyboardType:
        number
            ? const TextInputType.numberWithOptions(decimal: true, signed: true)
            : TextInputType.text,
    inputFormatters:
        number
            ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]'))]
            : null,
  );

  Widget _edit(BuildContext context) {
    final c = controller;
    final tt = Theme.of(context).textTheme;
    const gap = SizedBox(height: AppSpace.m);
    const hgap = SizedBox(width: AppSpace.s);
    return ListView(
      padding: pageInsets(context, top: AppSpace.m),
      children: [
        if (c.note.value != null) ...[
          StatusBanner(message: c.note.value!, kind: StateKind.empty),
          gap,
        ],
        Text('Details', style: tt.titleMedium),
        const SizedBox(height: AppSpace.s),
        _field(c.shop, 'Shop'),
        gap,
        Row(
          children: [
            Expanded(child: _field(c.date, 'Date')),
            hgap,
            Expanded(child: _field(c.currency, 'Currency')),
          ],
        ),
        gap,
        _field(c.billNo, 'Bill / invoice no.'),
        SectionHeader(
          'Items (${c.items.length})',
          action: 'Add item',
          onAction: c.addItem,
        ),
        for (var i = 0; i < c.items.length; i++)
          Card(
            key: ObjectKey(c.items[i]),
            margin: const EdgeInsets.only(bottom: AppSpace.s),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.m,
                AppSpace.m,
                AppSpace.xs,
                AppSpace.m,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        _field(c.items[i].description, 'Item ${i + 1}'),
                        const SizedBox(height: AppSpace.s),
                        Row(
                          children: [
                            Expanded(
                              child: _field(
                                c.items[i].qty,
                                'Qty',
                                number: true,
                              ),
                            ),
                            hgap,
                            Expanded(
                              child: _field(
                                c.items[i].unitPrice,
                                'Unit price',
                                number: true,
                              ),
                            ),
                            hgap,
                            Expanded(
                              child: _field(
                                c.items[i].amount,
                                'Amount',
                                number: true,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  AppIconButton(
                    icon: AppIcons.delete,
                    tooltip: 'Remove item ${i + 1}',
                    onPressed: () => c.removeItem(i),
                  ),
                ],
              ),
            ),
          ),
        const SectionHeader('Totals'),
        Row(
          children: [
            Expanded(child: _field(c.subtotal, 'Subtotal', number: true)),
            hgap,
            Expanded(child: _field(c.tax, 'Tax', number: true)),
          ],
        ),
        gap,
        Row(
          children: [
            Expanded(child: _field(c.discount, 'Discount', number: true)),
            hgap,
            Expanded(
              child: _field(
                c.total,
                'Total',
                number: true,
                action: TextInputAction.done,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.m),
        Text(
          c.byAi.value
              ? 'Organised by AI. Check the numbers against your bill.'
              : 'Leave a field empty when the bill does not show it.',
          style: tt.bodySmall,
        ),
      ],
    );
  }

  // ------------------------------------------------------------------- done
  Widget _doneActions() {
    final c = controller;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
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
        const SizedBox(height: AppSpace.s),
        Row(
          children: [
            Expanded(
              child: AppButton.tertiary(
                'Edit',
                icon: AppIcons.rename,
                expand: true,
                onPressed: c.editAgain,
              ),
            ),
            const SizedBox(width: AppSpace.s),
            Expanded(
              child: AppButton.primary(
                'Open',
                icon: AppIcons.open,
                expand: true,
                onPressed: c.open,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _done(BuildContext context) {
    final c = controller;
    final tt = Theme.of(context).textTheme;
    final wb = c.preview.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.page,
            AppSpace.m,
            AppSpace.page,
            AppSpace.s,
          ),
          child: StatusBanner(
            kind: StateKind.success,
            icon: AppIcons.success,
            message:
                '${c.saved.value?.name ?? 'The file'} is in Documents. '
                'Tap Edit to change it.',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.page),
          child: Text('Preview', style: tt.titleSmall),
        ),
        const SizedBox(height: AppSpace.xs),
        Expanded(
          child: wb == null ? const SizedBox.shrink() : SheetGrid(workbook: wb),
        ),
      ],
    );
  }
}
