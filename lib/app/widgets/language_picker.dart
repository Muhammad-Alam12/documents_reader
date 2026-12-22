import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../data/models/language.dart';
import '../core/theme/app_icons.dart';
import '../core/theme/app_tokens.dart';
import '../core/utils/ui_helpers.dart';
import 'common.dart';

/// Searchable language bottom sheet.
Future<Language?> pickLanguage({bool allowAuto = false, Language? current}) {
  final query = ''.obs;
  return Ui.sheet<Language>(
    SafeArea(
      child: SizedBox(
        height: Get.height * 0.75,
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SheetHeader(allowAuto ? 'Translate from' : 'Translate to'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.l,
                0,
                AppSpace.l,
                AppSpace.s,
              ),
              child: TextField(
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  prefixIcon: Icon(AppIcons.search),
                  hintText: 'Search language',
                ),
                onChanged: (v) => query.value = v.toLowerCase(),
              ),
            ),
            Expanded(
              child: Obx(() {
                final list =
                    [if (allowAuto) Language.auto, ...Language.all]
                        .where(
                          (l) => l.name.toLowerCase().contains(query.value),
                        )
                        .toList();
                if (list.isEmpty) {
                  return const StateView(
                    icon: AppIcons.search,
                    title: 'No language matches',
                    message: 'Check the spelling or try the English name.',
                  );
                }
                return ListView.builder(
                  // Keep the last rows reachable above the keyboard.
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(Get.context!).bottom,
                  ),
                  itemCount: list.length,
                  itemBuilder:
                      (_, i) => ListTile(
                        title: Text(list[i].name),
                        selected: list[i] == current,
                        trailing:
                            list[i] == current
                                ? const Icon(
                                  AppIcons.check,
                                  semanticLabel: 'Selected',
                                )
                                : null,
                        onTap: () => Ui.back(list[i]),
                      ),
                );
              }),
            ),
          ],
        ),
      ),
    ),
    isScrollControlled: true,
  );
}
