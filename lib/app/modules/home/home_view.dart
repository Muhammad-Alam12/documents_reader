import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/activity_item.dart';
import '../../data/models/document_model.dart';
import '../../routes/app_routes.dart';
import '../../widgets/cards.dart';
import '../../widgets/common.dart';
import '../../widgets/document_row.dart';
import '../documents/doc_actions.dart';
import 'home_controller.dart';

class HomeView extends GetView<HomeController> {
  const HomeView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Obx(() {
          final t = context.tokens;
          final tt = Theme.of(context).textTheme;
          final q = controller.query.value.toLowerCase();
          final searchHits =
              q.isEmpty
                  ? <DocumentModel>[]
                  : controller.repo.docs
                      .where((d) => d.name.toLowerCase().contains(q))
                      .take(8)
                      .toList();
          final recent = controller.repo.recent.take(5).toList();
          final added = controller.repo.recentlyAdded.take(5).toList();
          final favs = controller.repo.favorites;
          final greeting =
              Fmt.greeting() +
              (controller.userName.isNotEmpty
                  ? ', ${controller.userName.value}'
                  : '');
          return ListView(
            padding: pageInsets(context, top: AppSpace.l),
            children: [
              Text(greeting, style: tt.bodyLarge!.copyWith(color: t.secondary)),
              const SizedBox(height: AppSpace.xs),
              Semantics(
                header: true,
                child: Text(
                  'Your documents, understood.',
                  style: tt.headlineSmall,
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(AppIcons.search),
                  hintText: 'Search your files',
                ),
                textInputAction: TextInputAction.search,
                onChanged: (v) => controller.query.value = v,
              ),
              if (searchHits.isNotEmpty) ...[
                const SizedBox(height: AppSpace.s),
                for (final d in searchHits)
                  DocumentRow(doc: d, onTap: () => DocOpener.open(d)),
              ] else if (q.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(AppSpace.l),
                  child: Text(
                    'No files match.',
                    style: tt.bodyMedium!.copyWith(color: t.secondary),
                  ),
                ),
              const SizedBox(height: AppSpace.xl),
              HeroCard(
                title: 'AI Assistant',
                message:
                    'Summaries, answers with page references, and '
                    'translation, by the Groq AI service.',
                action: HeroButton('Open', onPressed: controller.goAssistant),
              ),
              const SizedBox(height: 14),
              _actions(t),
              // Newest imports, scans, bills and converted files, opened or
              // not (Recently opened only lists files that were opened).
              if (added.isNotEmpty) ...[
                SectionHeader(
                  'Recent files',
                  action: 'All documents',
                  onAction: controller.goDocs,
                ),
                for (final d in added)
                  DocumentRow(
                    doc: d,
                    onTap: () => DocOpener.open(d),
                    onMore: () => DocActions.show(d),
                  ),
              ],
              SectionHeader(
                'Recently opened',
                action: recent.isEmpty ? null : 'See all',
                onAction: () => Get.toNamed(Routes.folder, arguments: 'recent'),
              ),
              if (recent.isEmpty)
                _hint(context, 'Documents you open will be listed here.')
              else
                _recentStrip(context, recent),
              SectionHeader(
                'Favorites',
                action: favs.isEmpty ? null : 'See all',
                onAction:
                    () => Get.toNamed(Routes.folder, arguments: 'favorites'),
              ),
              if (favs.isEmpty)
                _hint(
                  context,
                  'Add a document to favorites from its actions menu to keep it here.',
                )
              else
                for (final d in favs.take(4))
                  DocumentRow(
                    doc: d,
                    onTap: () => DocOpener.open(d),
                    onMore: () => DocActions.show(d),
                  ),
              const SectionHeader('Recent activity'),
              if (controller.activity.isEmpty)
                _hint(
                  context,
                  'Imports, translations and AI chats will show up here.',
                )
              else
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final a in controller.activity) _activityTile(a),
                    ],
                  ),
                ),
              const SectionHeader('Storage'),
              _storage(context),
            ],
          );
        }),
      ),
    );
  }

  /// Import, Scan, Translate, Image to text, PDF tools, Ask AI, Bill to
  /// Excel and Convert.
  Widget _actions(AppTokens t) => ActionGrid(
    children: [
      ActionCard(
        icon: AppIcons.import,
        label: 'Import',
        sub: 'Any format',
        onTap: controller.import,
      ),
      ActionCard(
        icon: AppIcons.scanSelected,
        label: 'Scan',
        sub: 'Camera',
        onTap: controller.goScan,
        color: t.aiInk,
      ),
      ActionCard(
        icon: AppIcons.translate,
        label: 'Translate',
        sub: 'Text & docs',
        onTap: () => Get.toNamed(Routes.translate),
        color: t.fileWord,
      ),
      ActionCard(
        icon: AppIcons.ocr,
        label: 'Image to text',
        sub: 'Photo or scan',
        onTap: controller.ocrImage,
        color: t.fileImage,
      ),
      ActionCard(
        icon: Icons.handyman_rounded,
        label: 'PDF tools',
        sub: 'Merge, split…',
        onTap: () => Get.toNamed(Routes.tools),
        color: t.fileSlide,
      ),
      ActionCard(
        icon: AppIcons.chat,
        label: 'Ask AI',
        sub: 'Chat with files',
        onTap: controller.goAssistant,
        color: t.signalPressed,
      ),
      ActionCard(
        icon: Icons.receipt_long_rounded,
        label: 'Bill to Excel',
        sub: 'Scan a receipt',
        onTap: () => Get.toNamed(Routes.billScan),
        color: t.fileSheet,
      ),
      ActionCard(
        icon: Icons.sync_alt_rounded,
        label: 'Convert',
        sub: 'Word, Excel, PDF…',
        onTap: () => Get.toNamed(Routes.converter),
        color: t.fileWord,
      ),
    ],
  );

  /// Recently opened documents as a horizontal strip of cards.
  Widget _recentStrip(BuildContext context, List<DocumentModel> docs) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return SizedBox(
      height: 110 + 38 * scale.clamp(1.0, 2.0),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: docs.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpace.m),
        itemBuilder:
            (_, i) => SizedBox(
              width: 140,
              child: DocumentTile(
                doc: docs[i],
                onTap: () => DocOpener.open(docs[i]),
                onMore: () => DocActions.show(docs[i]),
              ),
            ),
      ),
    );
  }

  Widget _activityTile(ActivityItem a) => ListTile(
    leading: Icon(switch (a.kind) {
      ActivityKind.added => AppIcons.import,
      ActivityKind.opened => Icons.menu_book_rounded,
      ActivityKind.translated => AppIcons.translate,
      ActivityKind.chatted => AppIcons.chat,
    }),
    title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(Fmt.date(a.at)),
    onTap: () => controller.openActivity(a),
  );

  Widget _hint(BuildContext c, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
    child: Text(
      text,
      style: Theme.of(
        c,
      ).textTheme.bodyMedium!.copyWith(color: c.tokens.secondary),
    ),
  );

  /// Library size, a bar split by file type and the app cache.
  Widget _storage(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final docs = controller.repo.docs;
    final byKind = <String, int>{};
    for (final d in docs) {
      final k = d.ext.toUpperCase();
      byKind[k] = (byKind[k] ?? 0) + d.sizeBytes;
    }
    final total = controller.libraryBytes.value;
    final top =
        byKind.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    Color colorOf(String ext) => t.fileColor(DocumentModel.kindFor(ext).name);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Wraps instead of overflowing on narrow screens / large text.
            Wrap(
              spacing: AppSpace.s,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                Text(
                  Fmt.size(total),
                  style: tt.titleLarge!.copyWith(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    'in ${docs.length} document${docs.length == 1 ? '' : 's'}',
                    style: tt.bodyMedium!.copyWith(color: t.secondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.m),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 10,
                child:
                    total == 0 || top.isEmpty
                        ? ColoredBox(color: t.border)
                        : Row(
                          children: [
                            for (final e in top)
                              Expanded(
                                flex: (e.value * 1000 ~/ total).clamp(1, 1000),
                                child: ColoredBox(color: colorOf(e.key)),
                              ),
                          ],
                        ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                for (final e in top.take(5))
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: colorOf(e.key),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${e.key} ${Fmt.size(e.value)}',
                        style: tt.bodySmall!.copyWith(color: t.ink),
                      ),
                    ],
                  ),
                Text(
                  'App cache ${Fmt.size(controller.cacheBytes.value)}',
                  style: tt.bodySmall!.copyWith(color: t.ink),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
