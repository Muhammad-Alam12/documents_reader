import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../routes/app_routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/document_row.dart';
import 'doc_actions.dart';
import 'documents_controller.dart';

class DocumentsView extends GetView<DocumentsController> {
  const DocumentsView({super.key});

  static const _filters = <(String, DocKind?)>[
    ('All', null),
    ('PDF', DocKind.pdf),
    ('Word', DocKind.word),
    ('Sheets', DocKind.sheet),
    ('Slides', DocKind.slide),
    ('Images', DocKind.image),
    ('Text & eBooks', DocKind.text),
  ];

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final docs = controller.visible;
      return PopScope(
        // Back clears the selection first instead of leaving the app.
        canPop: !controller.selecting,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) controller.clearSelection();
        },
        child: Scaffold(
          appBar: controller.selecting ? _selectionBar() : _bar(context),
          floatingActionButton:
              controller.selecting
                  ? null
                  : FloatingActionButton.extended(
                    onPressed: controller.import,
                    icon: const Icon(AppIcons.import),
                    label: const Text(AppStrings.importFile),
                  ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.page,
                  AppSpace.xs,
                  AppSpace.page,
                  AppSpace.s,
                ),
                child: TextField(
                  controller: controller.search,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(AppIcons.search),
                    hintText: 'Search documents',
                  ),
                  onChanged: (v) => controller.query.value = v,
                ),
              ),
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
                  children:
                      _filters
                          .map(
                            (f) => Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpace.xs,
                              ),
                              child: ChoiceChip(
                                label: Text(f.$1),
                                selected: controller.filter.value == f.$2,
                                onSelected:
                                    (_) => controller.filter.value = f.$2,
                              ),
                            ),
                          )
                          .toList(),
                ),
              ),
              _folders(context),
              Expanded(
                child:
                    docs.isEmpty
                        ? (controller.repo.docs.isEmpty
                            ? StateView(
                              icon: AppIcons.documents,
                              title: AppStrings.emptyDocs,
                              message:
                                  'Import a PDF, Word file, spreadsheet, '
                                  'slides or image, or scan a paper document.',
                              actionLabel: AppStrings.importFile,
                              actionIcon: AppIcons.import,
                              onAction: controller.import,
                            )
                            : StateView(
                              icon: AppIcons.search,
                              title: 'No matches',
                              message:
                                  controller.folder.value != null
                                      ? 'Nothing in this folder matches. Choose All folders or another type.'
                                      : 'No document matches this name and type.',
                              actionLabel: 'Show all documents',
                              onAction: controller.resetFilters,
                            ))
                        : controller.grid.value
                        ? GridView.builder(
                          padding: pageInsets(
                            context,
                            top: AppSpace.s,
                            bottom: 100,
                          ),
                          gridDelegate:
                              SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 200,
                                mainAxisSpacing: AppSpace.m,
                                crossAxisSpacing: AppSpace.m,
                                // Grows with the text size (two name lines).
                                mainAxisExtent:
                                    120 +
                                    44 *
                                        MediaQuery.textScalerOf(
                                          context,
                                        ).scale(1).clamp(1.0, 2.0),
                              ),
                          itemCount: docs.length,
                          itemBuilder:
                              (_, i) => DocumentTile(
                                doc: docs[i],
                                selecting: controller.selecting,
                                selected: controller.selected.contains(
                                  docs[i].id,
                                ),
                                onTap: () => _tap(docs[i]),
                                onLongPress:
                                    () => controller.toggleSelect(docs[i]),
                                onMore: () => DocActions.show(docs[i]),
                              ),
                        )
                        : ListView.builder(
                          padding: pageInsets(
                            context,
                            top: AppSpace.xs,
                            bottom: 100,
                            gutter: AppSpace.m,
                          ),
                          itemCount: docs.length,
                          itemBuilder:
                              (_, i) => DocumentRow(
                                doc: docs[i],
                                selecting: controller.selecting,
                                selected: controller.selected.contains(
                                  docs[i].id,
                                ),
                                onTap: () => _tap(docs[i]),
                                onLongPress:
                                    () => controller.toggleSelect(docs[i]),
                                onMore: () => DocActions.show(docs[i]),
                              ),
                        ),
              ),
            ],
          ),
        ),
      );
    });
  }

  void _tap(DocumentModel d) =>
      controller.selecting ? controller.toggleSelect(d) : DocOpener.open(d);

  PreferredSizeWidget _bar(BuildContext context) => AppBar(
    title: const Text(AppStrings.documents),
    actions: [
      AppIconButton(
        tooltip: 'PDF tools',
        onPressed: () => Get.toNamed(Routes.tools),
        icon: AppIcons.tools,
      ),
      PopupMenuButton<String>(
        tooltip: 'Sort',
        icon: const Icon(AppIcons.sort),
        onSelected: (v) {
          if (v == 'dir') {
            controller.ascending.toggle();
          } else {
            controller.sortBy.value = SortBy.values.byName(v);
          }
        },
        itemBuilder:
            (_) => [
              for (final s in SortBy.values)
                CheckedPopupMenuItem(
                  value: s.name,
                  checked: controller.sortBy.value == s,
                  child: Text(switch (s) {
                    SortBy.modified => 'Date modified',
                    SortBy.name => 'Name',
                    SortBy.size => 'Size',
                  }),
                ),
              const PopupMenuDivider(),
              CheckedPopupMenuItem(
                value: 'dir',
                checked: controller.ascending.value,
                child: const Text('Ascending'),
              ),
            ],
      ),
      AppIconButton(
        tooltip: controller.grid.value ? 'List view' : 'Grid view',
        onPressed: controller.toggleGrid,
        icon: controller.grid.value ? AppIcons.listView : AppIcons.gridView,
      ),
      const SizedBox(width: AppSpace.xs),
    ],
  );

  PreferredSizeWidget _selectionBar() => AppBar(
    leading: AppIconButton(
      tooltip: 'Clear selection',
      onPressed: controller.clearSelection,
      icon: AppIcons.close,
    ),
    titleSpacing: 0,
    title: Text(
      '${controller.selected.length} selected',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    actions: [
      AppIconButton(
        tooltip: 'Favorite',
        onPressed: controller.favoriteSelected,
        icon: AppIcons.favorite,
      ),
      AppIconButton(
        tooltip: 'Move',
        onPressed: controller.moveSelected,
        icon: AppIcons.move,
      ),
      // Share, copy and delete live in an overflow so the count never
      // gets squeezed out on narrow phones or with large text.
      PopupMenuButton<String>(
        tooltip: 'More actions',
        icon: const Icon(AppIcons.more),
        onSelected:
            (v) => switch (v) {
              'copy' => controller.copySelected(),
              'share' => controller.shareSelected(),
              'delete' => controller.deleteSelected(),
              _ => null,
            },
        itemBuilder:
            (c) => [
              const PopupMenuItem(
                value: 'share',
                child: ListTile(
                  leading: Icon(AppIcons.share),
                  title: Text('Share'),
                ),
              ),
              const PopupMenuItem(
                value: 'copy',
                child: ListTile(
                  leading: Icon(AppIcons.copy),
                  title: Text('Copy'),
                ),
              ),
              PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  leading: Icon(AppIcons.delete, color: c.tokens.error),
                  title: Text(
                    'Delete',
                    style: TextStyle(color: c.tokens.error),
                  ),
                ),
              ),
            ],
      ),
    ],
  );

  Widget _folders(BuildContext context) {
    final folders = controller.repo.folders;
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.l,
          vertical: AppSpace.xs,
        ),
        children: [
          _folderChip(context, 'All folders', null, AppIcons.allFiles),
          ...folders.map(
            (f) => GestureDetector(
              onLongPress: () => _folderMenu(f),
              child: _folderChip(context, f, f, AppIcons.folder),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
            child: ActionChip(
              avatar: const Icon(AppIcons.newFolder, size: 18),
              label: const Text('New folder'),
              onPressed: controller.newFolder,
            ),
          ),
        ],
      ),
    );
  }

  Widget _folderChip(
    BuildContext c,
    String label,
    String? value,
    IconData icon,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
    child: FilterChip(
      avatar: Icon(icon, size: 18),
      label: Text(label),
      selected: controller.folder.value == value,
      onSelected: (_) => controller.folder.value = value,
    ),
  );

  void _folderMenu(String f) => Ui.sheet(
    SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(f, subtitle: 'Folder'),
          SheetAction(
            icon: AppIcons.rename,
            label: 'Rename folder',
            onTap: () {
              Ui.back();
              controller.renameFolder(f);
            },
          ),
          SheetAction(
            icon: Icons.folder_delete_outlined,
            label: 'Delete folder (keeps files)',
            subtitle: 'Its documents move back to All folders.',
            destructive: true,
            onTap: () {
              Ui.back();
              controller.deleteFolder(f);
            },
          ),
        ],
      ),
    ),
  );
}
