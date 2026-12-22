import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/constants/app_strings.dart';
import '../assistant/assistant_view.dart';
import '../documents/documents_controller.dart';
import '../documents/documents_view.dart';
import '../home/home_view.dart';
import '../scanner/scan_view.dart';
import '../settings/settings_view.dart';
import 'shell_controller.dart';

class ShellView extends GetView<ShellController> {
  const ShellView({super.key});

  @override
  Widget build(BuildContext context) {
    const pages = [
      HomeView(),
      DocumentsView(),
      ScanView(),
      AssistantView(),
      SettingsView(),
    ];
    return Obx(
      () => PopScope(
        // Back on another tab returns to Home before leaving the app.
        canPop: controller.index.value == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          // The Documents tab uses back to clear its selection first.
          if (controller.index.value == 1 &&
              Get.find<DocumentsController>().selecting) {
            return;
          }
          controller.go(0);
        },
        child: Scaffold(
          body: IndexedStack(index: controller.index.value, children: pages),
          // Labels stay on one line at large font sizes; the bar itself
          // handles the bottom safe area (gesture / 3-button navigation).
          bottomNavigationBar: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.15,
            child: NavigationBar(
              selectedIndex: controller.index.value,
              onDestinationSelected: controller.go,
              destinations: const [
                NavigationDestination(
                  icon: Icon(AppIcons.home),
                  selectedIcon: Icon(AppIcons.homeSelected),
                  label: AppStrings.home,
                ),
                NavigationDestination(
                  icon: Icon(AppIcons.documents),
                  selectedIcon: Icon(AppIcons.documentsSelected),
                  label: AppStrings.documents,
                ),
                NavigationDestination(
                  icon: Icon(AppIcons.scan),
                  selectedIcon: Icon(AppIcons.scanSelected),
                  label: AppStrings.scan,
                ),
                NavigationDestination(
                  icon: Icon(AppIcons.ai),
                  selectedIcon: Icon(AppIcons.aiSelected),
                  label: 'AI',
                ),
                NavigationDestination(
                  icon: Icon(AppIcons.settings),
                  selectedIcon: Icon(AppIcons.settingsSelected),
                  label: AppStrings.settings,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
