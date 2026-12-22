import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../core/theme/app_icons.dart';
import '../core/theme/app_tokens.dart';
import '../core/utils/formatters.dart';
import '../data/models/document_model.dart';
import '../data/repositories/document_repository.dart';
import 'app_button.dart';
import 'file_icon.dart';

/// "1.2 MB · Today, 9:41 · 3 pages" for a document.
String documentMeta(DocumentModel d, {bool folder = true}) {
  final parts = [
    Fmt.size(d.sizeBytes),
    Fmt.date(d.lastOpenedAt ?? d.modifiedAt),
    if ((d.pageCount ?? 0) > 0)
      '${d.pageCount} page${d.pageCount == 1 ? '' : 's'}',
    if (folder && d.folder.isNotEmpty) d.folder,
  ];
  return parts.join(' · ');
}

/// One document in a list: the whole row opens it; the trailing button
/// opens its actions. In selection mode a checkbox shows the state.
class DocumentRow extends StatelessWidget {
  final DocumentModel doc;
  final VoidCallback onTap;
  final VoidCallback? onMore;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool selecting;
  const DocumentRow({
    super.key,
    required this.doc,
    required this.onTap,
    this.onMore,
    this.onLongPress,
    this.selected = false,
    this.selecting = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final missing = Get.find<DocumentRepository>().isMissing(doc);
    return Semantics(
      selected: selecting ? selected : null,
      child: Material(
        color: selected ? t.signalTint : Colors.transparent,
        borderRadius: AppRadius.lgAll,
        child: InkWell(
          borderRadius: AppRadius.lgAll,
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpace.s,
                AppSpace.s,
                onMore != null && !selecting ? 0 : AppSpace.s,
                AppSpace.s,
              ),
              child: Row(
                children: [
                  if (selecting)
                    SizedBox(
                      width: 44,
                      child: Icon(
                        selected ? AppIcons.checkboxOn : AppIcons.checkboxOff,
                        color: selected ? t.signal : t.secondary,
                        semanticLabel: selected ? 'Selected' : 'Not selected',
                      ),
                    )
                  else
                    FileIcon(ext: doc.ext),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.titleSmall,
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Expanded(
                              child:
                                  missing
                                      ? Row(
                                        children: [
                                          Icon(
                                            AppIcons.missingFile,
                                            size: 14,
                                            color: t.error,
                                          ),
                                          const SizedBox(width: AppSpace.xs),
                                          Flexible(
                                            child: Text(
                                              'File missing on this device',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: tt.bodySmall!.copyWith(
                                                color: t.error,
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                      : Text(
                                        documentMeta(doc),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: tt.bodySmall,
                                      ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (doc.isFavorite)
                    Padding(
                      padding: const EdgeInsets.only(left: AppSpace.s),
                      child: Icon(
                        AppIcons.favoriteActive,
                        size: 18,
                        color: t.favorite,
                        semanticLabel: 'Favourite',
                      ),
                    ),
                  if (onMore != null && !selecting)
                    AppIconButton(
                      icon: AppIcons.more,
                      tooltip: 'Actions for ${doc.name}',
                      onPressed: onMore,
                      color: t.ink,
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

/// One document as a grid tile (Documents grid, Home "Recently opened").
class DocumentTile extends StatelessWidget {
  final DocumentModel doc;
  final VoidCallback onTap;
  final VoidCallback? onMore;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool selecting;
  const DocumentTile({
    super.key,
    required this.doc,
    required this.onTap,
    this.onMore,
    this.onLongPress,
    this.selected = false,
    this.selecting = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      selected: selecting ? selected : null,
      child: Material(
        color: selected ? t.signalTint : t.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.lgAll,
          side: BorderSide(
            color: selected ? t.signal : t.border,
            width: selected ? AppStroke.focus : AppStroke.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 0, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (selecting)
                      Icon(
                        selected ? AppIcons.checkboxOn : AppIcons.checkboxOff,
                        color: selected ? t.signal : t.secondary,
                        semanticLabel: selected ? 'Selected' : 'Not selected',
                      )
                    else
                      FileIcon(ext: doc.ext, size: 40),
                    const Spacer(),
                    if (doc.isFavorite)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpace.xs),
                        child: Icon(
                          AppIcons.favoriteActive,
                          size: 18,
                          color: t.favorite,
                          semanticLabel: 'Favourite',
                        ),
                      ),
                    if (onMore != null && !selecting)
                      AppIconButton(
                        icon: Icons.more_vert_rounded,
                        tooltip: 'Actions for ${doc.name}',
                        onPressed: onMore,
                        color: t.ink,
                        size: 20,
                      )
                    else
                      const SizedBox(width: AppSpace.m),
                  ],
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Text(
                    doc.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleSmall,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Text(
                    Fmt.size(doc.sizeBytes),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall,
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
