import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/config/env.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/app_strings.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../services/ocr_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/language_picker.dart';
import '../../widgets/rows.dart';
import '../legal/legal_view.dart';
import 'ads_settings_view.dart';
import 'error_log_view.dart';
import 'settings_controller.dart';

class SettingsView extends GetView<SettingsController> {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    // Segment icons only where the labels still fit on one line.
    final roomy =
        MediaQuery.sizeOf(context).width /
            MediaQuery.textScalerOf(context).scale(1) >=
        380;
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.xl, 22, AppSpace.xl, 6),
      child: Semantics(
        header: true,
        child: Text(
          text.toUpperCase(),
          style: tt.labelSmall!.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
            color: t.signal,
          ),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.settings)),
      body: Obx(
        () => ListView(
          padding: const EdgeInsets.only(bottom: AppSpace.x3),
          children: [
            header('Profile'),
            SettingsRow.value(
              icon: Icons.person_outline_rounded,
              title: 'Your name',
              value:
                  controller.name.isEmpty ? 'Not set' : controller.name.value,
              onTap: controller.editName,
            ),
            header('Appearance'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: roomy,
                segments: [
                  ButtonSegment(
                    value: ThemeMode.system,
                    label: const Text('System'),
                    icon:
                        roomy
                            ? const Icon(Icons.brightness_auto_outlined)
                            : null,
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    label: const Text('Light'),
                    icon: roomy ? const Icon(Icons.light_mode_outlined) : null,
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    label: const Text('Dark'),
                    icon: roomy ? const Icon(Icons.dark_mode_outlined) : null,
                  ),
                ],
                selected: {controller.theme.value},
                onSelectionChanged: (v) => controller.setTheme(v.first),
              ),
            ),
            header('Language'),
            SettingsRow.value(
              icon: AppIcons.translate,
              title: 'Default translation language',
              value: controller.target.value.name,
              onTap: () async {
                final l = await pickLanguage(current: controller.target.value);
                if (l != null) controller.setTarget(l);
              },
            ),
            SettingsRow.value(
              icon: AppIcons.ocr,
              title: 'Text recognition (OCR)',
              value: OcrService.scripts[controller.ocrScript.value] ?? '',
              subtitle: 'Languages OCR can read',
              onTap: _ocrSheet,
            ),
            // Connection, key and model are developer settings. A release
            // build carries its key (or proxy) at build time, so people
            // using the app never see them.
            if (!Env.isAiConfigured) ...[
              header('AI (Groq)'),
              SettingsRow.action(
                icon: controller.configured ? AppIcons.success : AppIcons.error,
                iconColor: controller.configured ? t.success : t.error,
                title: 'Connection',
                subtitle: controller.connection,
                onTap: null,
                trailing:
                    controller.configured
                        ? AppButton.tertiary(
                          'Test',
                          loading: controller.testing.value,
                          onPressed: controller.testAi,
                        )
                        : null,
              ),
              SettingsRow.navigation(
                key: ValueKey(controller.keySet.value),
                icon: Icons.key_rounded,
                title: 'Groq API key',
                subtitle: controller.keyLabel,
                onTap: controller.editApiKey,
              ),
              SettingsRow.value(
                icon: Icons.memory_rounded,
                title: 'AI model',
                value: controller.model.value,
                onTap: controller.editModel,
              ),
            ],
            header('Ads'),
            const SettingsRow.navigation(
              icon: Icons.campaign_outlined,
              title: 'Ads settings',
              subtitle: 'Turn each ad on or off and set how often they show',
              onTap: AdsSettingsView.open,
            ),
            header('Privacy'),
            SettingsSwitchRow(
              icon: AppIcons.privacy,
              title: 'Ask before sending text to AI',
              subtitle: 'Shows what is shared with the AI service',
              value: controller.askAi.value,
              onChanged: controller.setAskAi,
            ),
            SettingsSwitchRow(
              icon: AppIcons.history,
              title: 'Keep reading & chat history',
              value: controller.keepHistory.value,
              onChanged: controller.setKeepHistory,
            ),
            SettingsRow.action(
              icon: Icons.forum_outlined,
              title: 'Delete chats & translation history',
              subtitle: 'Asks before deleting',
              destructive: true,
              onTap: controller.clearAiHistory,
            ),
            SettingsRow.action(
              icon: Icons.auto_delete_outlined,
              title: 'Clear AI result cache',
              subtitle: 'Saved summaries are created again when needed',
              onTap: controller.clearAiCache,
            ),
            SettingsRow.action(
              icon: Icons.manage_history_rounded,
              title: 'Clear reading history',
              subtitle: 'Empties Recently opened',
              onTap: controller.clearReadingHistory,
            ),
            SettingsRow.action(
              icon: Icons.cleaning_services_outlined,
              title: 'Clear text & thumbnail cache',
              subtitle: 'Frees space; rebuilt when you open files',
              onTap: controller.clearCaches,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xl,
                AppSpace.l,
                AppSpace.xl,
                0,
              ),
              child: Text(
                'Documents are stored only on this device. Text is sent to '
                'the Groq AI service only when you use an AI, translation '
                'or all-languages OCR feature.',
                style: tt.bodySmall,
              ),
            ),
            const SettingsRow.navigation(
              icon: Icons.bug_report_outlined,
              title: 'Error log',
              subtitle: 'See what went wrong and copy it to report',
              onTap: ErrorLogView.open,
            ),
            header('Legal'),
            SettingsRow.navigation(
              icon: Icons.privacy_tip_outlined,
              title: 'Privacy Policy',
              subtitle: 'What stays on your phone and what is shared',
              onTap: () => LegalView.open(LegalDoc.privacy),
            ),
            SettingsRow.navigation(
              icon: Icons.gavel_rounded,
              title: 'Terms & Conditions',
              onTap: () => LegalView.open(LegalDoc.terms),
            ),
            SettingsRow.navigation(
              icon: AppIcons.info,
              title: 'About DocuAI',
              subtitle: 'Version ${AppConstants.version}',
              onTap:
                  () => showAboutDialog(
                    context: context,
                    applicationName: AppStrings.appName,
                    applicationVersion: AppConstants.version,
                    applicationLegalese:
                        'Read, scan and understand documents. AI '
                        'features use the Groq AI service.',
                  ),
            ),
          ],
        ),
      ),
    );
  }

  void _ocrSheet() => Ui.sheet(
    SheetBody(
      child: Obx(
        () => RadioGroup<String>(
          groupValue: controller.ocrScript.value,
          onChanged: (v) {
            if (v == null) return;
            controller.setOcr(v);
            Ui.back();
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHeader(
                'Text recognition (OCR)',
                subtitle: 'Choose the languages of the text you scan.',
              ),
              ...OcrService.scripts.entries.map(
                (e) => SettingsRadioRow<String>(value: e.key, title: e.value),
              ),
              Builder(
                builder:
                    (c) => Padding(
                      padding: const EdgeInsets.all(AppSpace.l),
                      child: Text(
                        'For Urdu, Arabic, Hindi, Chinese and other '
                        'languages, choose All languages. The page image is '
                        'then sent to the AI, so it needs internet.',
                        style: Theme.of(c).textTheme.bodySmall,
                      ),
                    ),
              ),
            ],
          ),
        ),
      ),
    ),
    isScrollControlled: true,
  );
}
