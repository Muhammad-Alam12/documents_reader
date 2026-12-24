import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/activity_item.dart';
import '../../data/models/document_model.dart';
import '../../routes/app_routes.dart';
import '../../widgets/brand_mark.dart';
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
              _topBar(context, greeting),
              const SizedBox(height: AppSpace.l),
              Semantics(
                header: true,
                child: Text(
                  'What are we reading today?',
                  style: tt.headlineSmall,
                ),
              ),
              const SizedBox(height: 14),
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
              const SizedBox(height: AppSpace.l),
              _startCard(context),
              const SectionHeader('Tools'),
              _tools(context),
              const SizedBox(height: AppSpace.l),
              _aiStrip(context),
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

  /// Brand mark, app name and the greeting.
  Widget _topBar(BuildContext context, String greeting) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Row(
      children: [
        const BrandMark(size: 40),
        const SizedBox(width: AppSpace.m),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'DocuAI',
                style: tt.titleMedium!.copyWith(fontWeight: FontWeight.w800),
              ),
              Text(
                greeting,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.bodySmall!.copyWith(color: t.secondary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The first step: bring a file in, or scan paper.
  Widget _startCard(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: CustomPaint(
        painter: _FoldPainter(t.heroStart, t.heroEnd, t.aiAccent),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Start with a file',
                style: tt.titleLarge!.copyWith(
                  color: t.onHero,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 48),
                child: Text(
                  'Open any document from your phone, or scan paper '
                  'with the camera.',
                  style: tt.bodyMedium!.copyWith(color: t.onHeroMuted),
                ),
              ),
              const SizedBox(height: AppSpace.l),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Import, Any format',
                      excludeSemantics: true,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: t.onHero,
                          foregroundColor: t.heroStart,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: controller.import,
                        icon: const Icon(AppIcons.import, size: 20),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Import', maxLines: 1, softWrap: false),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.m),
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Scan, Camera',
                      excludeSemantics: true,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: t.onHero,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          side: BorderSide(color: t.onHeroMuted, width: 1.2),
                        ),
                        onPressed: controller.goScan,
                        icon: const Icon(AppIcons.scanSelected, size: 20),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Scan', maxLines: 1, softWrap: false),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Convert, PDF tools, Translate, Image to text, Bill to Excel, Ask AI.
  Widget _tools(BuildContext context) {
    final t = context.tokens;
    final items = <(IconData, String, String, Color, VoidCallback)>[
      (
        Icons.sync_alt_rounded,
        'Convert',
        'Word, Excel, PDF…',
        t.fileWord,
        () => Get.toNamed(Routes.converter),
      ),
      (
        Icons.handyman_rounded,
        'PDF tools',
        'Merge, split…',
        t.filePdf,
        () => Get.toNamed(Routes.tools),
      ),
      (
        AppIcons.translate,
        'Translate',
        'Text & docs',
        t.signal,
        () => Get.toNamed(Routes.translate),
      ),
      (
        AppIcons.ocr,
        'Image to text',
        'Photo or scan',
        t.fileImage,
        controller.ocrImage,
      ),
      (
        Icons.receipt_long_rounded,
        'Bill to Excel',
        'Scan a receipt',
        t.fileSheet,
        () => Get.toNamed(Routes.billScan),
      ),
      (
        AppIcons.chat,
        'Ask AI',
        'Chat with files',
        t.aiInk,
        controller.goAssistant,
      ),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final perRow = c.maxWidth >= 520 ? 6 : 3;
        final w = (c.maxWidth - (perRow - 1) * 10) / perRow;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final it in items)
              SizedBox(
                width: w,
                child: _ToolTile(
                  icon: it.$1,
                  label: it.$2,
                  sub: it.$3,
                  color: it.$4,
                  onTap: it.$5,
                ),
              ),
          ],
        );
      },
    );
  }

  /// A quiet strip that opens the AI assistant.
  Widget _aiStrip(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: 'AI Assistant, Open',
      excludeSemantics: true,
      child: Material(
        color: t.aiTint,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: controller.goAssistant,
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.l),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: t.aiAccent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_rounded,
                    color: Color(0xFF2B1A00),
                  ),
                ),
                const SizedBox(width: AppSpace.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI Assistant',
                        style: tt.titleSmall!.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Summaries, answers with page references and '
                        'translation.',
                        style: tt.bodySmall!.copyWith(color: t.mutedOnTint),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward_rounded, color: t.aiInk),
              ],
            ),
          ),
        ),
      ),
    );
  }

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

/// One tool: a tinted rounded square with its icon, the name under it.
class _ToolTile extends StatelessWidget {
  const _ToolTile({
    required this.icon,
    required this.label,
    required this.sub,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label, sub;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: '$label, $sub',
      excludeSemantics: true,
      child: Material(
        color: t.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: t.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: tt.labelMedium!.copyWith(
                    color: t.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The start card's background: a deep ink gradient with a folded page
/// corner at the top right and a saffron marker at the top edge.
class _FoldPainter extends CustomPainter {
  _FoldPainter(this.a, this.b, this.marker);
  final Color a, b, marker;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(
      r,
      Paint()
        ..shader = LinearGradient(
          colors: [a, b],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(r),
    );
    const f = 44.0;
    final w = size.width;
    // The folded-over flap.
    canvas.drawPath(
      Path()
        ..moveTo(w - f, 0)
        ..lineTo(w - f, f)
        ..lineTo(w, f)
        ..close(),
      Paint()..color = const Color(0x33FFFFFF),
    );
    // The cut corner shows the page behind as darker.
    canvas.drawPath(
      Path()
        ..moveTo(w - f, 0)
        ..lineTo(w, 0)
        ..lineTo(w, f)
        ..close(),
      Paint()..color = const Color(0x40000000),
    );
    // Saffron marker under the title.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(20, 0, 36, 4),
        const Radius.circular(2),
      ),
      Paint()..color = marker,
    );
  }

  @override
  bool shouldRepaint(_FoldPainter o) =>
      o.a != a || o.b != b || o.marker != marker;
}
