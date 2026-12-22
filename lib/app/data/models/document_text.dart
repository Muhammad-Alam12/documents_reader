/// Extracted text of a document, kept per page so AI answers can cite pages.
class DocumentText {
  final List<String> pages; // for non-paged formats: sections / sheets / slides
  final bool fromOcr;
  DocumentText(this.pages, {this.fromOcr = false});

  String get full => pages
      .asMap()
      .entries
      .map(
        (e) => pages.length > 1 ? '[Page ${e.key + 1}]\n${e.value}' : e.value,
      )
      .join('\n\n');
  bool get isEmpty => pages.every((p) => p.trim().isEmpty);
  int get length => pages.fold(0, (a, p) => a + p.length);

  Map<String, dynamic> toJson() => {'pages': pages, 'fromOcr': fromOcr};
  factory DocumentText.fromJson(Map<String, dynamic> j) => DocumentText(
    (j['pages'] as List).cast<String>(),
    fromOcr: j['fromOcr'] ?? false,
  );
}
