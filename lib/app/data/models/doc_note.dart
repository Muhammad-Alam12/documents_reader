/// A note the user added to a document (v1.0.15).
///
/// Notes live in the app's own notes file (see `NotesStore`), not only
/// inside the PDF, so they survive an app restart even when writing the
/// PDF failed, and they also work for documents that are not PDFs.
class DocNote {
  final String id;

  /// Library id of the document the note belongs to. Re-pointed when the
  /// same file comes back under a new id (see `NotesStore.attach`).
  String docId;

  /// The document's name when the note was last seen with it (helps to
  /// find the notes again if the library index is lost).
  String docName;

  /// Content fingerprint of the document file (size + head + tail hash),
  /// refreshed every time the document is opened or saved.
  String? fingerprint;

  /// 1-based page, or null for a note on the whole document.
  int? page;
  String text;
  final DateTime createdAt;
  DateTime updatedAt;

  DocNote({
    required this.id,
    required this.docId,
    required this.docName,
    required this.text,
    this.fingerprint,
    this.page,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'id': id,
    'docId': docId,
    'docName': docName,
    'fingerprint': fingerprint,
    'page': page,
    'text': text,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  static DocNote? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j['id'], docId = j['docId'], text = j['text'];
    if (id is! String || docId is! String || text is! String) return null;
    final created = DateTime.tryParse('${j['createdAt']}');
    return DocNote(
      id: id,
      docId: docId,
      docName: j['docName'] is String ? j['docName'] as String : '',
      fingerprint:
          j['fingerprint'] is String ? j['fingerprint'] as String : null,
      page: j['page'] is int ? j['page'] as int : null,
      text: text,
      createdAt: created,
      updatedAt: DateTime.tryParse('${j['updatedAt']}') ?? created,
    );
  }
}
