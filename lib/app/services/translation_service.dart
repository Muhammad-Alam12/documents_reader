import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../core/utils/text_chunker.dart';
import '../data/models/language.dart';
import 'ai_service.dart';
import 'google_translate.dart';
import 'storage_service.dart';

class TranslationCancelled implements Exception {
  const TranslationCancelled();
}

class TranslationResult {
  final String text;
  final String detectedLanguage;

  /// 'google' or 'ai' (empty for results from the cache of older builds).
  final String engine;
  TranslationResult(this.text, this.detectedLanguage, {this.engine = ''});
}

/// Google Translate could not be reached and the AI fallback was not
/// allowed (the user declined sending text to the AI).
class TranslationUnavailable implements Exception {
  final String message;
  const TranslationUnavailable(this.message);
  @override
  String toString() => message;
}

/// Translation. Google's free web translator is used first (no key, no
/// cost, every language the app lists); when it fails (offline, blocked,
/// rate limited) the AI service translates instead, after the usual AI
/// consent. Long text is chunked; results are cached on device by content
/// hash.
class TranslationService extends GetxService {
  TranslationService({http.Client? client})
    : google = GoogleTranslator(client: client);

  final _ai = Get.find<AiService>();
  final _s = Get.find<StorageService>();

  /// The primary translator (public for tests: `google.sleep`).
  final GoogleTranslator google;

  static const _system =
      'You are a professional translator. Translate faithfully and completely. '
      'Preserve line breaks, lists, numbers, names and formatting. '
      'Do not add explanations, notes or commentary. Never summarise or omit content.';

  static final _languageLine = RegExp(r'^\s*Language:\s*(.+?)\s*$');

  /// Translates [text]. [onText] receives the translation so far while it
  /// streams in; [onProgress] reports parts of long texts. Results are
  /// cached by content hash, so repeating a translation is instant. When
  /// [cancelled] turns true the request is dropped and [TranslationCancelled]
  /// is thrown.
  ///
  /// Google Translate is tried first. If it fails, [allowAi] is asked
  /// (show the AI consent there); when it returns true the AI translates,
  /// otherwise [TranslationUnavailable] is thrown. Without [allowAi] the AI
  /// fallback runs directly.
  Future<TranslationResult> translate(
    String text,
    Language target, {
    Language source = Language.auto,
    void Function(int, int)? onProgress,
    void Function(String)? onText,
    bool Function()? cancelled,
    Future<bool> Function()? allowAi,
  }) async {
    final key =
        sha1
            .convert(utf8.encode('${source.code}|${target.code}|$text'))
            .toString();
    final cached = await _s.readJson(_s.aiCache, 'tr_$key');
    if (cached != null) {
      return TranslationResult(
        cached['text'],
        cached['lang'] ?? '',
        engine: cached['engine'] ?? '',
      );
    }
    TranslationResult result;
    try {
      final (out, lang) = await google.translate(
        text,
        target: target.code,
        source: source.code,
        onProgress: onProgress,
        onText: onText,
        cancelled: cancelled,
      );
      result = TranslationResult(
        out,
        source != Language.auto
            ? source.name
            : (lang == null ? '' : languageName(lang)),
        engine: 'google',
      );
    } on GoogleCancelled {
      throw const TranslationCancelled();
    } on GoogleTranslateException catch (e) {
      Get.log('Google Translate failed, falling back to AI: $e');
      if (allowAi != null && !await allowAi()) {
        throw TranslationUnavailable(
          'Google Translate is not available right now (${e.message}). '
          'Check your internet connection and tap Retry.',
        );
      }
      if (cancelled?.call() ?? false) throw const TranslationCancelled();
      onText?.call('');
      result = await _translateWithAi(
        text,
        target,
        source: source,
        onProgress: onProgress,
        onText: onText,
        cancelled: cancelled,
      );
    }
    await _s.writeJson(_s.aiCache, 'tr_$key', {
      'text': result.text,
      'lang': result.detectedLanguage,
      'engine': result.engine,
    });
    return result;
  }

  /// English name of an app/Google language code ("fr" -> "French").
  static String languageName(String code) {
    final c = GoogleTranslator.appCode(code);
    return Language.all
            .firstWhereOrNull((l) => l.code.toLowerCase() == c.toLowerCase())
            ?.name ??
        Language.all
            .firstWhereOrNull(
              (l) => l.code.split('-').first == c.split('-').first,
            )
            ?.name ??
        c.toUpperCase();
  }

  /// The AI translator (the only engine before v1.0.13; now the fallback).
  Future<TranslationResult> _translateWithAi(
    String text,
    Language target, {
    Language source = Language.auto,
    void Function(int, int)? onProgress,
    void Function(String)? onText,
    bool Function()? cancelled,
  }) async {
    final parts = TextChunker.splitText(text, size: 2500, overlap: 0);
    final done = StringBuffer();
    var detected = source == Language.auto ? '' : source.name;
    for (var i = 0; i < parts.length; i++) {
      final detect = detected.isEmpty;
      if (i > 0) done.write('\n\n');
      final prefix = done.toString();
      final part = StringBuffer();
      // The detected language arrives as a first "Language: …" line.
      var header = detect;
      await for (final piece in _ai.stream(
        system: _system,
        maxOutputTokens: 3000,
        contents: [
          AiTurn(
            'user',
            'Source language: ${detect ? 'detect automatically' : detected}\n'
                'Target language: ${target.name}\n'
                '${detect ? 'Start your reply with one line "Language: <English name of the source language>", then the translation on the next line. ' : ''}'
                'Reply with the translation only.\n\n'
                'TEXT:\n${parts[i]}',
          ),
        ],
      )) {
        // Leaving the loop cancels the subscription and closes the request.
        if (cancelled?.call() ?? false) throw const TranslationCancelled();
        part.write(piece);
        var body = part.toString();
        if (header) {
          final nl = body.indexOf('\n');
          if (nl < 0) continue; // header line not complete yet
          final m = _languageLine.firstMatch(body.substring(0, nl));
          if (m != null) {
            detected = m.group(1)!;
            body = body.substring(nl + 1).trimLeft();
            part
              ..clear()
              ..write(body);
          }
          header = false;
        }
        onText?.call('$prefix$body');
      }
      if (header) {
        // Very short answers can end before a newline arrives.
        final m = _languageLine.firstMatch(part.toString());
        if (m != null) {
          detected = m.group(1)!;
          part.clear();
        }
      }
      done.write(part.toString().trim());
      onText?.call(done.toString());
      onProgress?.call(i + 1, parts.length);
    }
    return TranslationResult(done.toString(), detected, engine: 'ai');
  }
}
