import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../core/utils/error_reporter.dart';
import '../../data/models/document_model.dart';
import '../../data/models/language.dart';
import '../../data/models/translation_record.dart';
import '../../data/repositories/document_repository.dart';
import '../../data/repositories/translation_history_repository.dart';
import '../../services/ai_consent_service.dart';
import '../../services/document_parser_service.dart';
import '../../services/export_service.dart';
import '../../services/file_manager_service.dart';
import '../../services/ai_service.dart';
import '../../services/ocr_service.dart';
import '../../services/pdf_reader_service.dart';
import '../../services/storage_service.dart';
import '../../services/translation_service.dart';

class TranslateController extends GetxController {
  final _tr = Get.find<TranslationService>();
  final _s = Get.find<StorageService>();
  final _consent = Get.find<AiConsentService>();
  final _parser = Get.find<DocumentParserService>();
  final _export = Get.find<ExportService>();
  final _files = Get.find<FileManagerService>();
  final _history = Get.find<TranslationHistoryRepository>();
  List<TranslationRecord> get history => _history.items;

  final input = TextEditingController();
  final source = Language.auto.obs;
  final target = Language.all.first.obs;
  final output = ''.obs;
  final detected = ''.obs;

  /// Which engine made the shown translation: 'google', 'ai' or '' (older
  /// history entries).
  final engine = ''.obs;
  final busy = false.obs;
  final progress = ''.obs;

  /// 0..1 while a long job (reading a document, OCR, translating) can say
  /// how far it is; null for an indeterminate bar.
  final fraction = RxnDouble();

  /// What the progress bar is doing ("Reading document…").
  final stage = ''.obs;

  /// The document could not be read: Retry reads it again.
  final docFailed = false.obs;
  final error = RxnString();
  final quotaError = false.obs;
  final showTranslated = true.obs; // switch view on narrow screens
  final loadingDoc = false.obs;
  String title = 'Translation';
  bool _consented = false;
  DocumentModel? doc;

  @override
  void onInit() {
    target.value = Language.byCode(_s.targetLang);
    final a = Get.arguments as Map?;
    if (a?['text'] != null) input.text = a!['text'];
    if (a?['title'] != null) title = a!['title'];
    if (a?['id'] != null) _loadDoc(a!['id']);
    if (a?['historyId'] case final String id) {
      final r = history.firstWhereOrNull((x) => x.id == id);
      if (r != null) restore(r);
    }
    super.onInit();
  }

  @override
  void onClose() {
    input.dispose();
    super.onClose();
  }

  Future<void> _loadDoc(String id) async {
    doc = Get.find<DocumentRepository>().byId(id);
    if (doc == null) {
      error.value = 'This document is no longer in your library.';
      return;
    }
    title = doc!.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    await _readDoc();
  }

  /// Reads the document's text. A PDF without a text layer (a scan) is
  /// read with OCR automatically; nothing found at all is an error with
  /// Retry, never an empty screen.
  Future<void> _readDoc() async {
    final d = doc;
    if (d == null || loadingDoc.value) return;
    loadingDoc.value = true;
    docFailed.value = false;
    error.value = null;
    quotaError.value = false;
    stage.value = 'Reading ${d.name}…';
    fraction.value = null;
    try {
      var t = await _parser.extract(d);
      if (t.isEmpty && d.kind == DocKind.pdf) {
        final ocr = Get.find<OcrService>();
        if (!await ocr.ready()) {
          throw const _ReadProblem(
            'This PDF is a scan with no text layer. Allow text recognition '
            '(OCR) to translate it, then tap Retry.',
          );
        }
        final info = await Get.find<PdfReaderService>().info(d.path);
        stage.value = 'Scanned PDF: recognising text…';
        fraction.value = 0;
        t = await _parser.ocrPdf(
          d,
          info.pageCount,
          onProgress: (a, b) {
            fraction.value = b == 0 ? null : a / b;
            stage.value = 'Scanned PDF: recognising text, page $a of $b…';
          },
        );
      }
      if (isClosed) return;
      if (t.isEmpty) {
        throw _ReadProblem(
          d.kind == DocKind.image
              ? 'No text was found in this picture. Try a sharper photo, '
                  'or choose "All languages" text recognition in Settings.'
              : d.kind == DocKind.pdf
              ? 'No text was found in ${d.name}, even with text '
                  'recognition. Try a clearer scan.'
              : 'No text was found in ${d.name}. The file may be empty or '
                  'damaged: open it to check, then tap Retry.',
        );
      }
      input.text = t.pages.where((p) => p.trim().isNotEmpty).join('\n\n');
    } catch (e, st) {
      if (isClosed) return;
      docFailed.value = true;
      if (e is _ReadProblem) {
        error.value = e.message;
      } else {
        ErrorReporter.report(e, st, silent: true);
        error.value =
            'Could not read this document: ${ErrorReporter.friendly(e)}';
      }
    } finally {
      if (!isClosed) {
        loadingDoc.value = false;
        stage.value = '';
        fraction.value = null;
      }
    }
  }

  /// The error banner's Retry: reads the document again when that failed,
  /// otherwise repeats the translation.
  Future<void> retry() => docFailed.value ? _readDoc() : translate();

  void swap() {
    if (busy.value) return;
    if (source.value == Language.auto) {
      if (detected.isEmpty) {
        Ui.toast('Pick a source language first (it is set to Auto-detect)');
        return;
      }
      final d = Language.all.firstWhereOrNull(
        (l) => l.name.toLowerCase() == detected.value.toLowerCase(),
      );
      if (d == null) {
        Ui.toast('Pick a source language first');
        return;
      }
      source.value = d;
    }
    final s = source.value;
    source.value = target.value;
    target.value = s;
    if (output.isNotEmpty) {
      input.text = output.value;
      output.value = '';
    }
  }

  void setTarget(Language l) {
    target.value = l;
    _s.targetLang = l.code;
  }

  Future<void> translate() async {
    if (busy.value || loadingDoc.value) return;
    final text = input.text.trim();
    if (text.isEmpty) {
      Ui.toast('Type or paste some text to translate', error: true);
      return;
    }
    if (source.value.code == target.value.code) {
      Ui.toast('Source and target language are the same', error: true);
      return;
    }
    busy.value = true;
    error.value = null;
    quotaError.value = false;
    progress.value = '';
    fraction.value = null;
    stage.value = 'Translating…';
    engine.value = '';
    output.value = '';
    showTranslated.value = true;
    try {
      final r = await _tr.translate(
        text,
        target.value,
        source: source.value,
        onProgress: (a, b) {
          progress.value = b > 1 ? 'Part $a of $b' : '';
          fraction.value = b > 1 ? a / b : null;
        },
        onText: (partial) => output.value = partial,
        cancelled: () => isClosed,
        // Google first; the AI only if Google fails, after consent (asked
        // once per screen, like chat and summary).
        allowAi: () async {
          if (_consented) return true;
          stage.value = 'Google Translate is unavailable, asking to use AI…';
          final ok = await _consent.ensure();
          if (ok) {
            _consented = true;
            stage.value = 'Translating with AI…';
          }
          return ok;
        },
      );
      output.value = r.text;
      detected.value = r.detectedLanguage;
      engine.value = r.engine;
      showTranslated.value = true;
      await _history.add(
        TranslationRecord(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          at: DateTime.now(),
          title: title,
          sourceText: TranslationHistoryRepository.clip(text),
          translatedText: TranslationHistoryRepository.clip(r.text),
          from:
              source.value == Language.auto
                  ? r.detectedLanguage
                  : source.value.name,
          to: target.value.name,
          toCode: target.value.code,
        ),
      );
    } on TranslationCancelled {
      return; // screen closed mid-translation
    } on TranslationUnavailable catch (e) {
      error.value = e.message;
    } on AiException catch (e) {
      error.value = e.message;
      quotaError.value = e.quota;
    } catch (e, st) {
      ErrorReporter.report(e, st, silent: true);
      error.value = 'Translation failed: ${ErrorReporter.friendly(e)}';
    } finally {
      if (!isClosed) {
        busy.value = false;
        fraction.value = null;
        stage.value = '';
      }
    }
  }

  void copy() {
    Clipboard.setData(ClipboardData(text: output.value));
    Ui.toast('Copied');
  }

  Future<void> share() async {
    try {
      await _files.shareText(
        output.value,
        subject: '$title (${target.value.name})',
      );
    } catch (e) {
      Ui.toast('Could not share: $e', error: true);
    }
  }

  /// Shows a past translation again (no new request).
  void restore(TranslationRecord r) {
    if (busy.value) return;
    title = r.title;
    input.text = r.sourceText;
    output.value = r.translatedText;
    detected.value = r.from;
    engine.value = '';
    source.value = Language.auto;
    target.value = Language.byCode(r.toCode);
    error.value = null;
    showTranslated.value = true;
  }

  Future<void> removeFromHistory(TranslationRecord r) => _history.remove(r.id);

  void clearInput() {
    input.clear();
    output.value = '';
    detected.value = '';
    error.value = null;
    docFailed.value = false;
  }

  Future<void> save(ExportFormat f) async {
    final d = await Ui.busy(
      () => _export.exportText(
        output.value,
        '$title - ${target.value.name}',
        f,
        title: '$title (${target.value.name})',
      ),
      label: 'Saving…',
    );
    if (d != null) {
      Ui.toast('Saved ${d.name} — the original is unchanged');
      if (f == ExportFormat.pdf) DocOpener.open(d);
    }
  }
}

class _ReadProblem implements Exception {
  final String message;
  const _ReadProblem(this.message);
}
