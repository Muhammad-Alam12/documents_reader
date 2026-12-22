import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/constants/app_strings.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/document_model.dart';
import '../../routes/app_routes.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/document_row.dart';
import '../../widgets/file_icon.dart';
import '../home/home_controller.dart';
import '../shell/shell_controller.dart';
import 'assistant_controller.dart';
import '../../core/utils/ui_helpers.dart';

class AssistantView extends GetView<AssistantController> {
  const AssistantView({super.key});

  static bool _picking = false;
  Future<DocumentModel?> _pickDoc() async {
    if (_picking) return null;
    _picking = true;
    try {
      return await _sheet();
    } finally {
      _picking = false;
    }
  }

  Future<DocumentModel?> _sheet() => Ui.sheet<DocumentModel>(
    SafeArea(
      child: SizedBox(
        height: Get.height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader('Choose a document'),
            Expanded(
              child:
                  controller.chatable.isEmpty
                      ? StateView(
                        icon: AppIcons.documents,
                        title: AppStrings.emptyDocs,
                        message: AppStrings.emptyDocsSub,
                        actionLabel: AppStrings.importFile,
                        actionIcon: AppIcons.import,
                        onAction: () {
                          Ui.back();
                          Get.find<HomeController>().import();
                        },
                      )
                      : ListView(
                        children: [
                          for (final d in controller.chatable)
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

  Future<void> _chat() async {
    final d = await _pickDoc();
    if (d != null) {
      await Get.toNamed(Routes.chat, arguments: {'id': d.id});
      controller.refreshConversations();
    }
  }

  Future<void> _summarize() async {
    final d = await _pickDoc();
    if (d != null) Get.toNamed(Routes.summary, arguments: {'id': d.id});
  }

  Future<void> _translateDoc() async {
    final d = await _pickDoc();
    if (d != null) Get.toNamed(Routes.translate, arguments: {'id': d.id});
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.assistant)),
      body: RefreshIndicator(
        onRefresh: controller.refreshConversations,
        child: ListView(
          padding: pageInsets(context, top: AppSpace.xs),
          children: [
            Obx(
              () =>
                  controller.configured
                      ? const SizedBox.shrink()
                      : Padding(
                        padding: const EdgeInsets.only(bottom: AppSpace.s),
                        child: StatusBanner(
                          kind: StateKind.empty,
                          icon: Icons.key_outlined,
                          message: AppStrings.noApiKey,
                          actionLabel: 'Open Settings',
                          onAction: () => Get.find<ShellController>().go(4),
                        ),
                      ),
            ),
            const SizedBox(height: AppSpace.s),
            HeroCard(
              leading: Icon(AppIcons.chat, color: t.onHero, size: 34),
              title: 'Chat with a document',
              message: 'Grounded answers with page references',
              action: Icon(Icons.arrow_forward_rounded, color: t.onHero),
              onTap: _chat,
            ),
            const SizedBox(height: AppSpace.m),
            ActionGrid(
              children: [
                ActionCard(
                  icon: AppIcons.summary,
                  label: 'Summarize',
                  sub: 'A document',
                  onTap: _summarize,
                ),
                ActionCard(
                  icon: AppIcons.translate,
                  label: 'Translate',
                  sub: 'A document',
                  onTap: _translateDoc,
                  color: t.fileWord,
                ),
                ActionCard(
                  icon: AppIcons.ocr,
                  label: 'Image to text',
                  sub: 'Photo or scan',
                  color: t.fileImage,
                  onTap: () => Get.find<HomeController>().ocrImage(),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xs,
                AppSpace.m,
                AppSpace.xs,
                0,
              ),
              child: Text(
                'Summaries, answers and translations from your documents, '
                'by the Groq AI service.',
                style: tt.bodySmall,
              ),
            ),
            const SectionHeader('Previous conversations'),
            Obx(
              () =>
                  controller.conversations.isEmpty
                      ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xs,
                        ),
                        child: Text(
                          'Your document chats will be listed here.',
                          style: tt.bodyMedium!.copyWith(color: t.secondary),
                        ),
                      )
                      : Column(
                        children: [
                          for (final e in controller.conversations)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: FileIcon(ext: e.key.ext, size: 40),
                              title: Text(
                                e.key.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                'Last message ${Fmt.date(e.value)}',
                              ),
                              trailing: const Icon(AppIcons.chevron),
                              onTap: () async {
                                await Get.toNamed(
                                  Routes.chat,
                                  arguments: {'id': e.key.id},
                                );
                                controller.refreshConversations();
                              },
                            ),
                        ],
                      ),
            ),
          ],
        ),
      ),
    );
  }
}
