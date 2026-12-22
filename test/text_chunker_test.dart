import 'package:docu_ai/app/core/utils/text_chunker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chunks keep page numbers', () {
    final pages = List.generate(10, (i) => 'Page body ${i + 1} ' * 200);
    final chunks = TextChunker.chunkPages(pages, size: 5000);
    expect(chunks.first.startPage, 1);
    expect(chunks.last.endPage, 10);
    expect(chunks.every((c) => c.text.contains('[Page ')), isTrue);
  });

  test('splitText covers whole text', () {
    final t = List.generate(500, (i) => 'Sentence number $i.').join(' ');
    final parts = TextChunker.splitText(t, size: 1000, overlap: 0);
    expect(parts.length, greaterThan(1));
    expect(parts.join(' ').contains('Sentence number 499.'), isTrue);
  });

  test('retrieval prefers chunk with the query terms', () {
    final pages = [
      'Introduction about general topics.',
      'The invoice deadline is 14 March 2026 for vendor Acme.',
      'Appendix with tables.',
    ];
    final chunks = TextChunker.chunkPages(pages, size: 60);
    final top = TextChunker.topChunks(
      chunks,
      'When is the invoice deadline?',
      budget: 80,
    );
    expect(top.any((c) => c.text.contains('invoice deadline')), isTrue);
  });
}
