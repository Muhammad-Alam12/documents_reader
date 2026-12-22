import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/utils/doc_opener.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../data/repositories/document_repository.dart';
import '../../routes/app_routes.dart';
import '../../services/file_manager_service.dart';
import '../../services/pdf_reader_service.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/document_row.dart';
import '../../widgets/file_icon.dart';

/// Bottom sheet with every action for one document.
class DocActions {
  DocActions._();
  static FileManagerService get _files => Get.find<FileManagerService>();
  static DocumentRepository get _repo => Get.find<DocumentRepository>();

  static Future<void> show(DocumentModel d) => Ui.sheet(
    SheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: FileIcon(ext: d.ext),
            title: Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(documentMeta(d)),
          ),
          const Divider(),
          _item(AppIcons.open, 'Open', () => DocOpener.open(d)),
          _item(
            AppIcons.summary,
            'Summarize with AI',
            () => Get.toNamed(Routes.summary, arguments: {'id': d.id}),
          ),
          _item(
            AppIcons.chat,
            'Chat with document',
            () => Get.toNamed(Routes.chat, arguments: {'id': d.id}),
          ),
          _item(
            AppIcons.translate,
            'Translate document',
            () => Get.toNamed(Routes.translate, arguments: {'id': d.id}),
          ),
          const Divider(),
          _item(
            d.isFavorite ? AppIcons.favoriteActive : AppIcons.favorite,
            d.isFavorite ? 'Remove from favorites' : 'Add to favorites',
            () => _files.toggleFavorite(d),
          ),
          _item(AppIcons.rename, 'Rename', () => rename(d)),
          _item(AppIcons.move, 'Move to folder', () => moveTo([d])),
          _item(AppIcons.copy, 'Make a copy', () async {
            final c = await Ui.busy(
              () => _files.duplicate(d),
              label: 'Copying…',
            );
            if (c != null) Ui.toast('Created ${c.name}', success: true);
          }),
          _item(AppIcons.share, 'Share', () async {
            try {
              await _files.share([d]);
            } catch (e) {
              Ui.toast('Could not share: $e', error: true);
            }
          }),
          _item(
            Icons.open_in_browser_outlined,
            'Open in another app',
            () async {
              if (!await _files.openExternal(d.path)) {
                Ui.toast('No app found to open .${d.ext} files', error: true);
              }
            },
          ),
          _item(AppIcons.info, 'Details', () => details(d)),
          const Divider(),
          _item(AppIcons.delete, 'Delete', () => delete([d]), danger: true),
        ],
      ),
    ),
    isScrollControlled: true,
  );

  static Widget _item(
    IconData i,
    String t,
    VoidCallback f, {
    bool danger = false,
  }) => SheetAction(
    icon: i,
    label: t,
    destructive: danger,
    onTap: () {
      Ui.back();
      f();
    },
  );

  static Future<void> rename(DocumentModel d) async {
    final base = d.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    final n = await Ui.prompt(
      'Rename document',
      initial: base,
      validate: (v) {
        if (v.isEmpty) return 'Enter a name';
        if (RegExp(r'[\\/:*?"<>|]').hasMatch(v)) {
          return 'Name can\'t contain \\ / : * ? " < > |';
        }
        return null;
      },
    );
    if (n == null || n.isEmpty || n == base) return;
    try {
      await _files.rename(d, n);
      Ui.toast('Renamed to ${d.name}', success: true);
    } catch (e) {
      Ui.toast('Could not rename: $e', error: true);
    }
  }

  /// Returns true when the documents were moved.
  static Future<bool> moveTo(List<DocumentModel> docs) async {
    final target = await Ui.sheet<String>(
      SheetBody(
        child: Obx(
          () => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                'Move to folder',
                subtitle:
                    docs.length == 1
                        ? docs.first.name
                        : '${docs.length} documents',
              ),
              SheetAction(
                icon: AppIcons.allFiles,
                label: 'No folder (All documents)',
                onTap: () => Ui.back(''),
              ),
              ..._repo.folders.map(
                (f) => SheetAction(
                  icon: AppIcons.folder,
                  label: f,
                  onTap: () => Ui.back(f),
                ),
              ),
              SheetAction(
                icon: AppIcons.newFolder,
                label: 'New folder…',
                onTap: () async {
                  final n = await Ui.prompt(
                    'New folder',
                    hint: 'Folder name',
                    ok: 'Create folder',
                    validate:
                        (v) =>
                            v.isEmpty
                                ? 'Enter a name'
                                : (_repo.folders.contains(v)
                                    ? 'A folder with this name exists'
                                    : null),
                  );
                  if (n != null && n.isNotEmpty) {
                    await _repo.addFolder(n);
                    Ui.back(n);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (target == null) return false;
    for (final d in docs) {
      await _files.move(d, target);
    }
    Ui.toast(
      target.isEmpty ? 'Moved to All documents' : 'Moved to $target',
      success: true,
    );
    return true;
  }

  /// Returns true when the documents were deleted.
  static Future<bool> delete(List<DocumentModel> docs) async {
    final one = docs.length == 1;
    final ok = await Ui.confirm(
      one ? 'Delete "${docs.first.name}"?' : 'Delete ${docs.length} documents?',
      'This removes the app\'s copy, its bookmarks and its AI history. This '
      'can\'t be undone. Original files elsewhere on your device are not '
      'affected.',
      ok: one ? 'Delete document' : 'Delete ${docs.length} documents',
      destructive: true,
    );
    if (!ok) return false;
    final ids = docs.map((d) => d.id).toSet();
    final done = await Ui.busy(() async {
      for (final d in docs) {
        await _files.delete(d);
      }
      return true;
    }, label: 'Deleting…');
    if (done != true) return false;
    // Leave a viewer that was showing the deleted file.
    final args = Get.arguments;
    if ((Get.currentRoute == Routes.viewer ||
            Get.currentRoute == Routes.reader) &&
        args is Map &&
        ids.contains(args['id'])) {
      Ui.back();
    }
    Ui.toast(
      docs.length == 1
          ? 'Document deleted'
          : 'Deleted ${docs.length} documents',
    );
    return true;
  }

  static Future<void> details(DocumentModel d) async {
    final rows = <MapEntry<String, String>>[
      MapEntry('Name', d.name),
      MapEntry('Type', d.ext.toUpperCase()),
      MapEntry('Size', Fmt.size(d.sizeBytes)),
      MapEntry('Added', Fmt.date(d.addedAt)),
      MapEntry('Modified', Fmt.date(d.modifiedAt)),
      MapEntry('Folder', d.folder.isEmpty ? '—' : d.folder),
    ];
    if (d.kind == DocKind.pdf) {
      try {
        final info = await Get.find<PdfReaderService>().info(d.path);
        rows.addAll([
          MapEntry('Pages', '${info.pageCount}'),
          if (info.title.isNotEmpty) MapEntry('Title', info.title),
          if (info.author.isNotEmpty) MapEntry('Author', info.author),
          if (info.subject.isNotEmpty) MapEntry('Subject', info.subject),
          if (info.creator.isNotEmpty) MapEntry('Creator', info.creator),
          if (info.producer.isNotEmpty) MapEntry('Producer', info.producer),
          if (info.created != null)
            MapEntry('Created', Fmt.date(info.created!)),
        ]);
      } catch (_) {
        rows.add(const MapEntry('Pages', 'Protected or unreadable'));
      }
    }
    Ui.sheet(
      SheetBody(
        child: Builder(
          builder: (c) {
            final tt = Theme.of(c).textTheme;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHeader('Details'),
                for (final r in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.xl,
                      vertical: AppSpace.s,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 96,
                          child: Text(r.key, style: tt.bodySmall),
                        ),
                        Expanded(
                          child: SelectableText(r.value, style: tt.bodyMedium),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
      isScrollControlled: true,
    );
  }
}
