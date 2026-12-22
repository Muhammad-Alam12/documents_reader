import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import 'scan_controller.dart';

class ScanView extends GetView<ScanController> {
  const ScanView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    Widget step(IconData i, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(i, size: 20, color: t.signal),
          const SizedBox(width: AppSpace.m),
          Expanded(child: Text(text, style: tt.bodyMedium)),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Scan')),
      body: ListView(
        padding: pageInsets(context, top: AppSpace.s),
        children: [
          Obx(() => _hero(context, busy: controller.busy.value)),
          const SizedBox(height: AppSpace.m),
          AppButton.secondary(
            'Import photos instead',
            icon: AppIcons.photos,
            expand: true,
            onPressed: controller.gallery,
          ),
          const SizedBox(height: AppSpace.l),
          Card(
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
                  Semantics(
                    header: true,
                    child: Text(
                      'How it works',
                      style: tt.bodyLarge!.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.xs),
                  if (controller.scanner.hasSmartScanner) ...[
                    step(
                      Icons.crop_free_rounded,
                      'Edges are found and straightened automatically.',
                    ),
                    step(
                      Icons.crop_rotate_rounded,
                      'Crop, rotate and clean up each page in the scanner.',
                    ),
                  ] else
                    step(
                      AppIcons.camera,
                      'Take a photo of each page. Automatic edge detection '
                      'is available on Android.',
                    ),
                  step(
                    Icons.tune_rounded,
                    'Review pages: filters, brightness, contrast, crop and '
                    'rotate.',
                  ),
                  step(
                    Icons.reorder_rounded,
                    'Reorder or delete pages before saving.',
                  ),
                  step(
                    Icons.photo_library_outlined,
                    'Save as one PDF or as images, then extract the text.',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The big gradient "Scan a document" card.
  Widget _hero(BuildContext context, {required bool busy}) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      enabled: !busy,
      label: busy ? 'Scan a document, in progress' : null,
      child: Material(
        borderRadius: AppRadius.heroAll,
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(gradient: t.brandGradient),
          child: InkWell(
            onTap: busy ? null : controller.scan,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.xl,
                vertical: 28,
              ),
              child: Column(
                children: [
                  SizedBox.square(
                    dimension: 48,
                    child:
                        busy
                            ? Padding(
                              padding: const EdgeInsets.all(AppSpace.s),
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                color: t.onHero,
                              ),
                            )
                            : Icon(
                              AppIcons.scanSelected,
                              size: 48,
                              color: t.onHero,
                            ),
                  ),
                  const SizedBox(height: AppSpace.m),
                  Text(
                    'Scan a document',
                    textAlign: TextAlign.center,
                    style: tt.titleMedium!.copyWith(
                      color: t.onHero,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    'Turn paper into a searchable PDF. Pages are processed '
                    'on this device.',
                    textAlign: TextAlign.center,
                    style: tt.bodyMedium!.copyWith(color: t.onHeroMuted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
