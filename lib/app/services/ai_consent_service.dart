import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../core/constants/app_strings.dart';
import '../core/utils/ui_helpers.dart';
import 'ai_service.dart';
import 'storage_service.dart';

/// Gate every call that sends document text off-device.
class AiConsentService extends GetxService {
  final _s = Get.find<StorageService>();
  final _aiService = Get.find<AiService>();

  Future<bool> ensure() async {
    if (!_aiService.isConfigured) {
      Ui.toast(AppStrings.noApiKey, error: true);
      return false;
    }
    if (!_s.askBeforeAi) return true;
    var dontAsk = false;
    final ok = await Get.dialog<bool>(
      StatefulBuilder(
        builder:
            (c, set) => AlertDialog(
              // Scrolls on small phones / large text instead of overflowing.
              scrollable: true,
              icon: const Icon(Icons.shield_outlined),
              iconColor: Theme.of(c).colorScheme.primary,
              title: const Text(AppStrings.aiDisclosureTitle),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(AppStrings.aiDisclosureBody),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: dontAsk,
                    onChanged: (v) => set(() => dontAsk = v ?? false),
                    title: const Text("Don't ask again"),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(c).colorScheme.onSurface,
                  ),
                  onPressed: () => Ui.back(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Ui.back(true),
                  child: const Text('Send to AI'),
                ),
              ],
            ),
      ),
    );
    if (ok == true && dontAsk) _s.askBeforeAi = false;
    return ok ?? false;
  }
}
