/// One finished translation, kept in the on-device history.
class TranslationRecord {
  final String id;
  final DateTime at;
  final String title;
  final String sourceText;
  final String translatedText;

  /// Language names, e.g. "English" → "Urdu".
  final String from;
  final String to;

  /// Language code of the target, to restore the picker.
  final String toCode;

  const TranslationRecord({
    required this.id,
    required this.at,
    required this.title,
    required this.sourceText,
    required this.translatedText,
    required this.from,
    required this.to,
    required this.toCode,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': at.toIso8601String(),
    'title': title,
    'source': sourceText,
    'translation': translatedText,
    'from': from,
    'to': to,
    'toCode': toCode,
  };

  factory TranslationRecord.fromJson(Map<String, dynamic> j) =>
      TranslationRecord(
        id: j['id'] as String,
        at: DateTime.parse(j['at'] as String),
        title: j['title'] as String? ?? '',
        sourceText: j['source'] as String? ?? '',
        translatedText: j['translation'] as String? ?? '',
        from: j['from'] as String? ?? '',
        to: j['to'] as String? ?? '',
        toCode: j['toCode'] as String? ?? '',
      );
}
