enum SummaryMode { quick, detailed, keyPoints, simple }

extension SummaryModeX on SummaryMode {
  String get label => switch (this) {
    SummaryMode.quick => 'Quick',
    SummaryMode.detailed => 'Detailed',
    SummaryMode.keyPoints => 'Key points',
    SummaryMode.simple => 'Simple',
  };
}

class NamedText {
  final String title;
  final String body;
  NamedText(this.title, this.body);
  Map<String, dynamic> toJson() => {'title': title, 'body': body};
  factory NamedText.fromJson(Map<String, dynamic> j) =>
      NamedText('${j['title'] ?? ''}', '${j['body'] ?? ''}');
}

class SummaryResult {
  final String overview;
  final List<String> keyTakeaways;
  final List<String> importantPoints;
  final List<NamedText> chapters;
  final List<NamedText> terms;
  final List<String> dates;
  final List<String> names;
  final List<String> actionItems;
  final String conclusion;
  final SummaryMode mode;
  final DateTime createdAt;

  SummaryResult({
    required this.overview,
    required this.keyTakeaways,
    required this.importantPoints,
    required this.chapters,
    required this.terms,
    required this.dates,
    required this.names,
    required this.actionItems,
    required this.conclusion,
    required this.mode,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  static List<String> _ls(dynamic v) =>
      (v as List? ?? [])
          .map((e) => '$e')
          .where((e) => e.trim().isNotEmpty)
          .toList();
  static List<NamedText> _nt(dynamic v) =>
      (v as List? ?? [])
          .map((e) => NamedText.fromJson(Map<String, dynamic>.from(e)))
          .toList();

  factory SummaryResult.fromJson(Map<String, dynamic> j, SummaryMode mode) =>
      SummaryResult(
        overview: '${j['overview'] ?? ''}',
        keyTakeaways: _ls(j['keyTakeaways']),
        importantPoints: _ls(j['importantPoints']),
        chapters: _nt(j['chapters']),
        terms: _nt(j['terms']),
        dates: _ls(j['dates']),
        names: _ls(j['names']),
        actionItems: _ls(j['actionItems']),
        conclusion: '${j['conclusion'] ?? ''}',
        mode: mode,
        createdAt:
            j['createdAt'] != null ? DateTime.tryParse(j['createdAt']) : null,
      );

  Map<String, dynamic> toJson() => {
    'overview': overview,
    'keyTakeaways': keyTakeaways,
    'importantPoints': importantPoints,
    'chapters': chapters.map((e) => e.toJson()).toList(),
    'terms': terms.map((e) => e.toJson()).toList(),
    'dates': dates,
    'names': names,
    'actionItems': actionItems,
    'conclusion': conclusion,
    'mode': mode.name,
    'createdAt': createdAt.toIso8601String(),
  };

  String toPlainText(String title) {
    final b = StringBuffer(
      '$title — AI summary (${mode.label})\n\n$overview\n',
    );
    void sec(String h, List<String> xs) {
      if (xs.isEmpty) return;
      b.writeln('\n$h');
      for (final x in xs) {
        b.writeln('• $x');
      }
    }

    sec('Key takeaways', keyTakeaways);
    sec('Important points', importantPoints);
    if (chapters.isNotEmpty) {
      b.writeln('\nChapters');
      for (final c in chapters) {
        b.writeln('• ${c.title}: ${c.body}');
      }
    }
    if (terms.isNotEmpty) {
      b.writeln('\nImportant terms');
      for (final t in terms) {
        b.writeln('• ${t.title}: ${t.body}');
      }
    }
    sec('Dates', dates);
    sec('Names', names);
    sec('Action items', actionItems);
    if (conclusion.isNotEmpty) b.writeln('\nConclusion\n$conclusion');
    b.writeln('\n(AI-generated.)');
    return b.toString();
  }
}
