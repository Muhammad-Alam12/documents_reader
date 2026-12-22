import '../../core/constants/app_constants.dart';

enum DocKind { pdf, word, sheet, slide, image, text, ebook, html, other }

class DocumentModel {
  final String id;
  String name;
  String path;
  final String ext;
  int sizeBytes;
  final DateTime addedAt;
  DateTime modifiedAt;
  DateTime? lastOpenedAt;
  bool isFavorite;
  String folder; // '' = root
  List<int> bookmarks; // 1-based pages
  int lastPage;
  int? pageCount;

  DocumentModel({
    required this.id,
    required this.name,
    required this.path,
    required this.ext,
    required this.sizeBytes,
    required this.addedAt,
    required this.modifiedAt,
    this.lastOpenedAt,
    this.isFavorite = false,
    this.folder = '',
    List<int>? bookmarks,
    this.lastPage = 1,
    this.pageCount,
  }) : bookmarks = bookmarks ?? [];

  DocKind get kind => kindFor(ext);

  static DocKind kindFor(String ext) {
    final e = ext.toLowerCase();
    if (AppConstants.pdfExt.contains(e)) return DocKind.pdf;
    if (['doc', 'docx', 'odt', 'rtf'].contains(e)) return DocKind.word;
    if (['txt', 'md', 'json', 'xml'].contains(e)) return DocKind.text;
    if (AppConstants.sheetExt.contains(e)) return DocKind.sheet;
    if (AppConstants.slideExt.contains(e)) return DocKind.slide;
    if (AppConstants.imageExt.contains(e)) return DocKind.image;
    if (e == 'epub') return DocKind.ebook;
    if (e == 'html' || e == 'htm') return DocKind.html;
    return DocKind.other;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'ext': ext,
    // File family, for readers of the index; [kind] is derived from ext.
    'type': kind.name,
    'sizeBytes': sizeBytes,
    'addedAt': addedAt.toIso8601String(),
    'modifiedAt': modifiedAt.toIso8601String(),
    'lastOpenedAt': lastOpenedAt?.toIso8601String(),
    'isFavorite': isFavorite,
    'folder': folder,
    'bookmarks': bookmarks,
    'lastPage': lastPage,
    'pageCount': pageCount,
  };

  factory DocumentModel.fromJson(Map<String, dynamic> j) => DocumentModel(
    id: j['id'],
    name: j['name'],
    path: j['path'],
    ext: j['ext'],
    sizeBytes: j['sizeBytes'] ?? 0,
    addedAt: DateTime.parse(j['addedAt']),
    modifiedAt: DateTime.parse(j['modifiedAt']),
    lastOpenedAt:
        j['lastOpenedAt'] == null ? null : DateTime.parse(j['lastOpenedAt']),
    isFavorite: j['isFavorite'] ?? false,
    folder: j['folder'] ?? '',
    bookmarks: (j['bookmarks'] as List?)?.cast<int>() ?? [],
    lastPage: j['lastPage'] ?? 1,
    pageCount: j['pageCount'],
  );
}
