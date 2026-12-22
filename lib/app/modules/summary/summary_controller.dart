import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/utils/error_reporter.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../data/models/summary_result.dart';
import '../../data/repositories/document_repository.dart';
import '../../services/ai_consent_service.dart';
import '../../services/document_parser_service.dart';
import '../../services/export_service.dart';
import '../../services/file_manager_service.dart';
import '../../services/doc_ai_service.dart';
import '../../services/ai_service.dart';

class SummaryController extends GetxController {
  final _ai = Get.find<DocAiService>();
  final _parser = Get.find<DocumentParserService>();
  final _consent = Get.find<AiConsentService>();
  final _export = Get.find<ExportService>();
  final _files = Get.find<FileManagerService>();

  DocumentModel? doc;
  String title = 'Summary';
  String scope = 'whole document';
  String cacheId = 'text';
  List<String> pages = [];

  final mode = SummaryMode.quick.obs;
  final result = Rxn<SummaryResult>();
  final loading = false.obs;
  final stage = ''.obs;
  final error = RxnString();
  final started = false.obs;

  @override
  void onInit() {
    super.onInit();
    final a = Get.arguments is Map ? Get.arguments as Map : const {};
    if (a['text'] != null) {
      title = a['title'] ?? 'Selected text';
      scope = 'provided text';
      cacheId = 'text_${title.hashCode}';
      if ('${a['text']}'.trim().isEmpty) {
        error.value = 'There is no text to summarize.';
        return;
      }
      pages = ['${a['text']}'];
      run();
    } else {
      doc = Get.find<DocumentRepository>().byId('${a['id']}');
      if (doc == null) {
        error.value = 'This document is no longer in your library.';
        return;
      }
      title = doc!.name.replaceAll(RegExp(r'\.[^.]+$'), '');
      cacheId = doc!.id;
      _prepare(a['from'] as int?, a['to'] as int?);
    }
  }

  Future<void> _prepare(int? from, int? to) async {
    _from = from;
    _to = to;
    loading.value = true;
    error.value = null;
    stage.value = 'Reading document…';
    try {
      final t = await _parser.extract(doc!);
      if (t.isEmpty) {
        throw 'No text found. If this is a scanned PDF, open it and run “Extract text” (OCR) first.';
      }
      pages = t.pages;
      if (from != null && to != null) {
        // keep page numbers intact for citations by blanking other pages
        pages = [
          for (var i = 0; i < t.pages.length; i++)
            (i + 1 >= from && i + 1 <= to) ? t.pages[i] : '',
        ];
        scope = from == to ? 'page $from' : 'pages $from–$to';
        cacheId = '${doc!.id}_$from-$to';
      }
      loading.value = false;
      await run();
    } catch (e) {
      error.value = ErrorReporter.friendly(e);
      loading.value = false;
    }
  }

  int? _from, _to;

  /// Retry from the step that failed (reading the file or calling the AI).
  Future<void> retry() async {
    if (pages.isEmpty && doc != null) return _prepare(_from, _to);
    return run(force: true);
  }

  Future<void> setMode(SummaryMode m) async {
    mode.value = m;
    await run();
  }

  Future<void> run({bool force = false}) async {
    if (pages.isEmpty || loading.value) return;
    if (!started.value && !await _consent.ensure()) {
      error.value = 'Summary needs your OK to send text to the AI.';
      return;
    }
    started.value = true;
    loading.value = true;
    error.value = null;
    try {
      result.value = await _ai.summarize(
        cacheId,
        pages,
        mode.value,
        label: scope,
        force: force,
        onStage: (s) => stage.value = s,
      );
    } on AiException catch (e) {
      error.value = e.message;
    } catch (e) {
      error.value = 'Summary failed: $e';
    } finally {
      loading.value = false;
      stage.value = '';
    }
  }

  String get plain => result.value?.toPlainText(title) ?? '';

  void copy() {
    Clipboard.setData(ClipboardData(text: plain));
    Ui.toast('Summary copied');
  }

  Future<void> share() async {
    try {
      await _files.shareText(plain, subject: '$title — summary');
    } catch (e) {
      Ui.toast('Could not share: $e', error: true);
    }
  }

  Future<void> export(ExportFormat f) async {
    final d = await Ui.busy(
      () => _export.exportText(
        plain,
        '$title - summary',
        f,
        title: '$title — AI summary',
      ),
      label: 'Exporting…',
    );
    if (d != null) {
      Ui.toast('Saved ${d.name}');
      if (f == ExportFormat.pdf) DocOpener.open(d);
    }
  }
}
