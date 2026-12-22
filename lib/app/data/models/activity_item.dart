import 'document_model.dart';
import 'translation_record.dart';

enum ActivityKind { added, opened, translated, chatted }

/// One entry of the Home "Recent activity" feed, derived from data the app
/// already stores (the document index, chat files, translation history).
class ActivityItem {
  final ActivityKind kind;
  final DateTime at;
  final String title;

  /// The document this entry is about (added, opened, chatted).
  final String? docId;

  /// The translation history entry (translated).
  final String? translationId;

  const ActivityItem({
    required this.kind,
    required this.at,
    required this.title,
    this.docId,
    this.translationId,
  });

  /// Newest first, at most [limit] entries. A document contributes only its
  /// latest of "added" / "opened" so one import-and-open is a single line;
  /// chats are listed only for documents that still exist.
  static List<ActivityItem> compose({
    required Iterable<DocumentModel> docs,
    required Iterable<TranslationRecord> translations,
    required Iterable<MapEntry<String, DateTime>> chats,
    int limit = 5,
  }) {
    final byId = {for (final d in docs) d.id: d};
    final items = <ActivityItem>[
      for (final d in docs)
        if (d.lastOpenedAt != null && !d.lastOpenedAt!.isBefore(d.addedAt))
          ActivityItem(
            kind: ActivityKind.opened,
            at: d.lastOpenedAt!,
            title: 'Opened ${d.name}',
            docId: d.id,
          )
        else
          ActivityItem(
            kind: ActivityKind.added,
            at: d.addedAt,
            title: 'Added ${d.name}',
            docId: d.id,
          ),
      for (final c in chats)
        if (byId[c.key] case final d?)
          ActivityItem(
            kind: ActivityKind.chatted,
            at: c.value,
            title: 'Asked AI about ${d.name}',
            docId: d.id,
          ),
      for (final r in translations)
        ActivityItem(
          kind: ActivityKind.translated,
          at: r.at,
          title: 'Translated to ${r.to}',
          translationId: r.id,
        ),
    ]..sort((a, b) => b.at.compareTo(a.at));
    return items.take(limit).toList();
  }
}
