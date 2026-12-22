import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import '../core/theme/app_icons.dart';
import '../core/theme/app_tokens.dart';
import '../core/utils/ui_helpers.dart';
import '../data/models/doc_note.dart';
import 'app_button.dart';
import 'common.dart';

/// The notes of one document in a sheet: add, read, edit, delete, and (in
/// the PDF reader) jump to the page a note is on. Reactive: it follows
/// [notes] so a note added or removed shows at once.
class NotesSheet {
  NotesSheet._();

  static Future<void> show({
    required RxList<DocNote> notes,
    required Future<void> Function() onAdd,
    required Future<void> Function(DocNote n, String text) onEdit,
    required Future<void> Function(DocNote n) onDelete,
    void Function(int page)? onJump,
    int? onlyPage,
    String addLabel = 'Add note',
  }) {
    return Ui.sheet(
      SafeArea(
        top: false,
        child: Obx(() {
          final list =
              onlyPage == null
                  ? notes.toList()
                  : notes.where((n) => n.page == onlyPage).toList();
          return ListView(
            shrinkWrap: true,
            children: [
              SheetHeader(
                onlyPage == null ? 'Notes' : 'Notes on page $onlyPage',
                subtitle:
                    list.isEmpty
                        ? null
                        : '${list.length} note${list.length == 1 ? '' : 's'}'
                            ' · kept on this device',
                trailing: AppIconButton(
                  tooltip: addLabel,
                  icon: Icons.add,
                  onPressed: () async {
                    Ui.back();
                    await onAdd();
                  },
                ),
              ),
              if (list.isEmpty)
                const ListTile(
                  leading: Icon(Icons.sticky_note_2_outlined),
                  title: Text('No notes yet'),
                  subtitle: Text(
                    'Tap + to add one. Notes stay after you close the app.',
                  ),
                )
              else
                for (final n in list) _tile(n, onEdit, onDelete, onJump),
              const SizedBox(height: AppSpace.m),
            ],
          );
        }),
      ),
    );
  }

  static Widget _tile(
    DocNote n,
    Future<void> Function(DocNote n, String text) onEdit,
    Future<void> Function(DocNote n) onDelete,
    void Function(int page)? onJump,
  ) {
    final when = DateFormat.yMMMd().add_jm().format(n.updatedAt);
    return Builder(
      builder: (context) {
        final t = context.tokens;
        return ListTile(
          leading: Icon(Icons.sticky_note_2_rounded, color: t.signal),
          title: Text(n.text),
          subtitle: Text(n.page == null ? when : 'Page ${n.page} · $when'),
          onTap:
              onJump == null || n.page == null
                  ? null
                  : () {
                    Ui.back();
                    onJump(n.page!);
                  },
          trailing: PopupMenuButton<String>(
            tooltip: 'Note options',
            icon: const Icon(AppIcons.more),
            onSelected: (v) async {
              if (v == 'edit') {
                final text = await Ui.prompt(
                  'Edit note',
                  initial: n.text,
                  hint: 'Your note',
                  ok: 'Save',
                );
                if (text != null && text.trim().isNotEmpty) {
                  await onEdit(n, text);
                }
              } else if (v == 'delete') {
                if (await Ui.confirm(
                  'Delete note?',
                  'This note will be removed.',
                  ok: 'Delete',
                  destructive: true,
                )) {
                  await onDelete(n);
                }
              }
            },
            itemBuilder:
                (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
          ),
        );
      },
    );
  }
}

/// A small chip over the page: "2 notes on this page". Tapping opens them.
class NotesChip extends StatelessWidget {
  const NotesChip({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      label: '$count note${count == 1 ? '' : 's'} on this page',
      child: Material(
        color: t.surface,
        elevation: AppElevation.floating,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.m,
              vertical: AppSpace.s,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.sticky_note_2_rounded, size: 18, color: t.signal),
                const SizedBox(width: AppSpace.xs),
                Text('$count', style: Theme.of(context).textTheme.labelLarge),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
