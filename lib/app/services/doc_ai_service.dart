import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:get/get.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/text_chunker.dart';
import '../data/models/summary_result.dart';
import 'ai_service.dart';
import 'storage_service.dart';

/// Summaries and explanations with the AI service.
/// Large documents: map (summarise each chunk with page tags) → reduce
/// (merge chunk notes into one structured summary).
class DocAiService extends GetxService {
  final _ai = Get.find<AiService>();
  final _s = Get.find<StorageService>();

  static const _grounding =
      'You summarise documents. Use ONLY information present in the provided text. '
      'Never invent facts, names, dates or numbers. If something is not in the text, leave it out. '
      'Keep the document\'s meaning; write in the same language as the document unless asked otherwise.';

  static const _schema = {
    'type': 'OBJECT',
    'properties': {
      'overview': {'type': 'STRING'},
      'keyTakeaways': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
      'importantPoints': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
      'chapters': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'title': {'type': 'STRING'},
            'body': {'type': 'STRING'},
          },
        },
      },
      'terms': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'title': {'type': 'STRING'},
            'body': {'type': 'STRING'},
          },
        },
      },
      'dates': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
      'names': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
      'actionItems': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
      'conclusion': {'type': 'STRING'},
    },
    'required': ['overview', 'keyTakeaways', 'importantPoints', 'conclusion'],
  };

  static const _parallelParts = 3;

  static int _words(StringBuffer b) =>
      RegExp(r'[^\s"{}\[\],:]+').allMatches(b.toString()).length;

  String _modeInstruction(SummaryMode m) => switch (m) {
    SummaryMode.quick =>
      'QUICK summary: overview of 3–4 sentences, 3–5 key takeaways, few important points, '
          'chapters only if the document clearly has sections, a one-sentence conclusion.',
    SummaryMode.detailed =>
      'DETAILED summary: thorough overview (2–3 paragraphs), 6–10 key takeaways, detailed important points, '
          'a summary per chapter/section (title = the section heading as written), important terms with '
          'plain-language definitions, a full conclusion.',
    SummaryMode.keyPoints =>
      'KEY POINTS: short overview (2 sentences), then as many concise bullet-style key takeaways and important '
          'points as needed to cover all important information.',
    SummaryMode.simple =>
      'SIMPLE explanation: explain the document in plain, everyday words and short sentences, as if to someone '
          'new to the subject. One short overview paragraph, 4–6 plain-language key takeaways, and every hard word '
          'the document uses explained in "terms". No jargon in your own wording.',
  };

  /// [pages] are per-page texts. [label] e.g. "Pages 3–7" for partial summaries.
  Future<SummaryResult> summarize(
    String docId,
    List<String> pages,
    SummaryMode mode, {
    String label = 'whole document',
    bool force = false,
    void Function(String)? onStage,
  }) async {
    final text = pages.join('\n');
    final key =
        'sum_${docId}_${mode.name}_${sha1.convert(utf8.encode(text)).toString().substring(0, 12)}';
    if (!force) {
      final c = await _s.readJson(_s.aiCache, key);
      if (c != null) return SummaryResult.fromJson(c, mode);
    }

    String material;
    if (text.length <= AppConstants.maxDirectContextChars) {
      material =
          TextChunker.chunkPages(
            pages,
            size: AppConstants.maxDirectContextChars,
          ).map((c) => c.text).join();
    } else {
      final chunks = TextChunker.chunkPages(pages);
      final notes = List.filled(chunks.length, '');
      var finished = 0;
      onStage?.call('Reading part 1 of ${chunks.length}…');
      // A few parts at a time, each on a different model (every model has
      // its own free-tier rate limit).
      for (var start = 0; start < chunks.length; start += _parallelParts) {
        final end = (start + _parallelParts).clamp(0, chunks.length);
        await Future.wait([
          for (var i = start; i < end; i++)
            _ai
                .generate(
                  system: _grounding,
                  rotate: i,
                  maxOutputTokens: 1200,
                  contents: [
                    AiTurn(
                      'user',
                      'Write short, dense factual notes on this part of a document (${chunks[i].pageLabel}). Keep every heading, '
                          'key fact, name, date, number, definition and action item. Prefix each note with its page tag like (p. 4).\n\n'
                          '${chunks[i].text}',
                    ),
                  ],
                )
                .then((n) {
                  notes[i] = '### ${chunks[i].pageLabel}\n$n';
                  finished++;
                  onStage?.call('Read $finished of ${chunks.length} parts…');
                }),
        ]);
      }
      material = await _condense(notes, onStage);
    }

    onStage?.call('Writing summary…');
    final out = StringBuffer();
    await for (final piece in _ai.stream(
      system: _grounding,
      json: true,
      schema: _schema,
      temperature: 0.2,
      maxOutputTokens: 3000,
      contents: [
        AiTurn(
          'user',
          '${_modeInstruction(mode)}\nScope: $label.\n'
              'Fill "dates", "names" and "actionItems" only with items that appear in the text (empty arrays otherwise).\n\n'
              '$material',
        ),
      ],
    )) {
      out.write(piece);
      onStage?.call('Writing summary… ${_words(out)} words');
    }
    final result = SummaryResult.fromJson(_ai.parseJson('$out'), mode);
    await _s.writeJson(_s.aiCache, key, result.toJson());
    return result;
  }

  /// Merges part notes until they fit in one request, so the final summary
  /// stays inside the per-request token limit.
  Future<String> _condense(
    List<String> notes,
    void Function(String)? onStage,
  ) async {
    var parts = notes;
    var round = 0;
    while (parts.join('\n\n').length > AppConstants.maxDirectContextChars &&
        round < 4) {
      round++;
      final groups = <String>[];
      var buf = StringBuffer();
      for (final n in parts) {
        if (buf.isNotEmpty &&
            buf.length + n.length > AppConstants.maxDirectContextChars) {
          groups.add('$buf');
          buf = StringBuffer();
        }
        buf.writeln(n);
      }
      if (buf.isNotEmpty) groups.add('$buf');
      if (groups.length == parts.length && round > 1) break;
      onStage?.call('Combining notes (${groups.length} groups)…');
      final out = List.filled(groups.length, '');
      for (var start = 0; start < groups.length; start += _parallelParts) {
        final end = (start + _parallelParts).clamp(0, groups.length);
        await Future.wait([
          for (var i = start; i < end; i++)
            _ai
                .generate(
                  system: _grounding,
                  rotate: i,
                  maxOutputTokens: 1500,
                  contents: [
                    AiTurn(
                      'user',
                      'Merge these notes into one shorter set of notes. Keep the most important facts, names, '
                          'dates, numbers and page tags. Drop repetition.\n\n${groups[i]}',
                    ),
                  ],
                )
                .then((n) => out[i] = n),
        ]);
      }
      parts = out;
    }
    return 'NOTES FROM EACH PART OF THE DOCUMENT:\n\n${parts.join('\n\n')}';
  }

  /// Plain-language explanation / summary of a selection. Returns markdown.
  Future<String> explain(
    String selection, {
    String? context,
    String task = 'explain',
  }) {
    final ask = switch (task) {
      'summarize' =>
        'Summarise the selected text in a few clear bullet points.',
      _ =>
        'Explain the selected text in simple, plain language. Define difficult terms. Use short paragraphs.',
    };
    return _ai.generate(
      system: _grounding,
      temperature: 0.3,
      maxOutputTokens: 2000,
      contents: [
        AiTurn(
          'user',
          '$ask\n\nSELECTED TEXT:\n${selection.length > AppConstants.chatContextChars ? selection.substring(0, AppConstants.chatContextChars) : selection}${context != null ? '\n\nSURROUNDING CONTEXT (for reference only):\n$context' : ''}',
        ),
      ],
    );
  }
}
