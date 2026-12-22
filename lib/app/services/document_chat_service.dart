import 'package:get/get.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/text_chunker.dart';
import '../data/models/chat_message.dart';
import '../data/models/document_text.dart';
import 'ai_service.dart';

/// Grounded Q&A over one document. Small docs are sent whole; long docs go
/// through keyword retrieval so only the most relevant pages are sent.
class DocumentChatService extends GetxService {
  final _ai = Get.find<AiService>();

  String _system(String docName) => '''
You are a document assistant answering questions about "$docName".
Rules:
- Answer ONLY from the DOCUMENT EXCERPTS provided. Do not use outside knowledge for facts about the document.
- Cite page numbers from the [Page N] tags, like (p. 3) or (pp. 4–5). Only cite pages that appear in the excerpts.
- If the excerpts do not contain the answer, say clearly: "The document does not contain this information." You may then suggest what to ask instead.
- For translation, explanation, quiz-question or comparison requests, work from the excerpt text.
- Be concise and well structured; use markdown lists where helpful.''';

  static const _historyChars = 5000;

  /// Streams the answer as the AI writes it. Long documents send only the
  /// best-matching excerpts (keyword retrieval) within
  /// [AppConstants.chatContextChars].
  Stream<String> ask({
    required String docName,
    required DocumentText doc,
    required List<ChatMessage> history,
    required String question,
    String? focusText,
  }) {
    final chunks = TextChunker.chunkPages(doc.pages, size: 4000, overlap: 200);
    final full = doc.length <= AppConstants.chatContextChars;
    final selected =
        full
            ? chunks
            : TextChunker.topChunks(
              chunks,
              '$question ${_recentUserText(history)}',
              budget: AppConstants.chatContextChars,
            );
    final excerpts = selected.map((c) => c.text).join('\n---\n');

    // Newest turns first, within a character budget, so prompt plus answer
    // stay inside the AI's per-minute token limit.
    final turns = <AiTurn>[];
    var used = 0;
    for (final m in history
        .where((m) => !m.isError)
        .toList()
        .reversed
        .take(AppConstants.maxHistoryTurns * 2)) {
      used += m.text.length;
      if (used > _historyChars) break;
      turns.insert(
        0,
        AiTurn(m.role == ChatRole.user ? 'user' : 'model', m.text),
      );
    }

    final prompt =
        StringBuffer()
          ..writeln(
            full
                ? 'DOCUMENT EXCERPTS (complete document):'
                : 'DOCUMENT EXCERPTS (most relevant parts of a longer document):',
          )
          ..writeln(excerpts);
    if (focusText != null && focusText.trim().isNotEmpty) {
      prompt
        ..writeln('\nTHE USER SELECTED THIS TEXT:')
        ..writeln(
          focusText.length > 3000 ? focusText.substring(0, 3000) : focusText,
        );
    }
    prompt
      ..writeln('\nQUESTION:')
      ..writeln(question);

    // Merge consecutive same-role turns (keeps the conversation alternating).
    final contents = <AiTurn>[];
    for (final t in [...turns, AiTurn('user', prompt.toString())]) {
      if (contents.isNotEmpty && contents.last.role == t.role) {
        contents[contents.length - 1] = AiTurn(
          t.role,
          '${contents.last.text}\n\n${t.text}',
        );
      } else {
        contents.add(t);
      }
    }
    if (contents.first.role != 'user') contents.removeAt(0);

    return _ai.stream(
      system: _system(docName),
      contents: contents,
      temperature: 0.2,
      maxOutputTokens: 1500,
    );
  }

  String _recentUserText(List<ChatMessage> h) => h
      .where((m) => m.role == ChatRole.user)
      .toList()
      .reversed
      .take(2)
      .map((m) => m.text)
      .join(' ');

  static const suggestions = [
    'What is this document about?',
    'Summarise the main conclusions',
    'What are the important dates?',
    'List the key people and organisations',
    'Generate 5 quiz questions from this document',
    'Explain the hardest concept in simple words',
    'Compare the first and the last section',
  ];
}
