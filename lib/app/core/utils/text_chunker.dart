import 'dart:math' as math;

import '../constants/app_constants.dart';

class TextChunk {
  final String text;
  final int startPage; // 1-based
  final int endPage;
  TextChunk(this.text, this.startPage, this.endPage);
  String get pageLabel =>
      startPage == endPage ? 'Page $startPage' : 'Pages $startPage–$endPage';
}

/// Splits per-page text into chunks that never lose their page numbers.
class TextChunker {
  TextChunker._();

  static List<TextChunk> chunkPages(
    List<String> pages, {
    int size = AppConstants.chunkChars,
    int overlap = AppConstants.chunkOverlap,
  }) {
    final chunks = <TextChunk>[];
    var buf = StringBuffer();
    var start = 1;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i].trim();
      if (page.isEmpty) continue;
      final tagged = '[Page ${i + 1}]\n$page\n\n';
      if (tagged.length > size) {
        // very long page: flush, then split it on paragraph boundaries
        if (buf.isNotEmpty) {
          chunks.add(TextChunk(buf.toString(), start, i));
          buf = StringBuffer();
        }
        for (final part in splitText(page, size: size, overlap: overlap)) {
          chunks.add(TextChunk('[Page ${i + 1}]\n$part', i + 1, i + 1));
        }
        start = i + 2;
        continue;
      }
      if (buf.length + tagged.length > size && buf.isNotEmpty) {
        chunks.add(TextChunk(buf.toString(), start, i));
        buf = StringBuffer();
        start = i + 1;
      }
      if (buf.isEmpty) start = i + 1;
      buf.write(tagged);
    }
    if (buf.isNotEmpty) {
      chunks.add(TextChunk(buf.toString(), start, pages.length));
    }
    return chunks;
  }

  static List<String> splitText(
    String text, {
    int size = AppConstants.chunkChars,
    int overlap = AppConstants.chunkOverlap,
  }) {
    if (text.length <= size) return [text];
    final out = <String>[];
    var i = 0;
    while (i < text.length) {
      var end = (i + size).clamp(0, text.length);
      if (end < text.length) {
        final para = text.lastIndexOf('\n', end);
        final sentence = text.lastIndexOf('. ', end);
        final cut =
            para > i + size ~/ 2
                ? para
                : (sentence > i + size ~/ 2 ? sentence + 1 : end);
        end = cut;
      }
      out.add(text.substring(i, end).trim());
      if (end >= text.length) break;
      i = (end - overlap).clamp(i + 1, text.length);
    }
    return out;
  }

  /// Lightweight keyword retrieval (BM25-style) so long documents can be
  /// chatted with without embeddings or a vector DB.
  static List<TextChunk> topChunks(
    List<TextChunk> chunks,
    String query, {
    int budget = 24000,
  }) {
    final terms = _tokens(query).toSet();
    if (terms.isEmpty || chunks.isEmpty) return chunks.take(2).toList();
    final docs = chunks.map((c) => _tokens(c.text)).toList();
    final avgLen = docs.fold<int>(0, (a, d) => a + d.length) / docs.length;
    final df = <String, int>{};
    for (final d in docs) {
      for (final t in d.toSet()) {
        if (terms.contains(t)) df[t] = (df[t] ?? 0) + 1;
      }
    }
    final scored = <MapEntry<int, double>>[];
    for (var i = 0; i < docs.length; i++) {
      final tf = <String, int>{};
      for (final t in docs[i]) {
        if (terms.contains(t)) tf[t] = (tf[t] ?? 0) + 1;
      }
      var s = 0.0;
      tf.forEach((t, f) {
        final idf = _ln(1 + (docs.length - df[t]! + 0.5) / (df[t]! + 0.5));
        s +=
            idf *
            (f * 2.2) /
            (f + 1.2 * (0.25 + 0.75 * docs[i].length / avgLen));
      });
      scored.add(MapEntry(i, s));
    }
    scored.sort((a, b) => b.value.compareTo(a.value));
    final picked = <int>[];
    var used = 0;
    for (final e in scored) {
      final c = chunks[e.key];
      if (used + c.text.length > budget) continue;
      picked.add(e.key);
      used += c.text.length;
    }
    if (!picked.contains(0) && used + chunks[0].text.length <= budget * 1.2) {
      picked.add(0);
    }
    picked.sort();
    return picked.map((i) => chunks[i]).toList();
  }

  static double _ln(double x) => x <= 0 ? 0 : math.log(x);

  static final _stop = {
    'the',
    'a',
    'an',
    'and',
    'or',
    'of',
    'to',
    'in',
    'on',
    'for',
    'is',
    'are',
    'was',
    'what',
    'which',
    'who',
    'how',
    'does',
    'do',
    'this',
    'that',
    'it',
    'about',
    'with',
    'by',
    'be',
    'as',
    'at',
    'from',
    'document',
    'say',
    'says',
    'me',
    'please',
    'tell',
  };
  static List<String> _tokens(String s) =>
      s
          .toLowerCase()
          .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
          .where((w) => w.length > 1 && !_stop.contains(w))
          .toList();
}
