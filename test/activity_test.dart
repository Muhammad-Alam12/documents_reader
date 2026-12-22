// Home "Recent activity" is built from stored data only.
import 'package:docu_ai/app/data/models/activity_item.dart';
import 'package:docu_ai/app/data/models/document_model.dart';
import 'package:docu_ai/app/data/models/translation_record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 11, 20, 9);
  DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

  DocumentModel doc(String id, int added, [int? opened]) => DocumentModel(
    id: id,
    name: '$id.pdf',
    path: '/lib/$id.pdf',
    ext: 'pdf',
    sizeBytes: 1,
    addedAt: at(added),
    modifiedAt: at(added),
    lastOpenedAt: opened == null ? null : at(opened),
  );

  TranslationRecord translation(String id, int minute) => TranslationRecord(
    id: id,
    at: at(minute),
    title: 'Translation',
    sourceText: 'Hello',
    translatedText: 'Bonjour',
    from: 'English',
    to: 'French',
    toCode: 'fr',
  );

  test('merges documents, chats and translations newest first', () {
    final items = ActivityItem.compose(
      docs: [doc('a', 0, 5), doc('b', 1)],
      translations: [translation('t1', 3)],
      chats: [MapEntry('a', at(7)), MapEntry('gone', at(9))],
    );
    expect(items.map((i) => i.title), [
      'Asked AI about a.pdf',
      'Opened a.pdf',
      'Translated to French',
      'Added b.pdf',
    ]);
    expect(items.map((i) => i.kind), [
      ActivityKind.chatted,
      ActivityKind.opened,
      ActivityKind.translated,
      ActivityKind.added,
    ]);
    expect(items[0].docId, 'a');
    expect(items[2].translationId, 't1');
  });

  test('is capped and empty without data', () {
    expect(
      ActivityItem.compose(
        docs: const [],
        translations: const [],
        chats: const [],
      ),
      isEmpty,
    );
    final many = ActivityItem.compose(
      docs: [for (var i = 0; i < 9; i++) doc('d$i', i)],
      translations: const [],
      chats: const [],
    );
    expect(many, hasLength(5));
    expect(many.first.title, 'Added d8.pdf');
  });
}
