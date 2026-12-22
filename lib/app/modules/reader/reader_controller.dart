import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

import '../../core/utils/ui_helpers.dart';
import '../../data/models/doc_note.dart';
import '../../data/models/document_model.dart';
import '../../data/repositories/document_repository.dart';
import '../../data/repositories/notes_repository.dart';
import '../../routes/app_routes.dart';
import '../../services/ai_consent_service.dart';
import '../../services/document_parser_service.dart';
import '../../services/file_manager_service.dart';
import '../../services/doc_ai_service.dart';
import '../../services/ocr_service.dart';
import '../../services/pdf_reader_service.dart';
import '../../services/pdf_tools_service.dart';

enum ReadingTheme { light, sepia, night }

class ReaderController extends GetxController {
  final _repo = Get.find<DocumentRepository>();
  final _files = Get.find<FileManagerService>();
  final _pdf = Get.find<PdfReaderService>();
  final _tools = Get.find<PdfToolsService>();
  final _parser = Get.find<DocumentParserService>();
  final _ai = Get.find<DocAiService>();
  final _consent = Get.find<AiConsentService>();
  final NotesRepository? _notesRepo =
      Get.isRegistered<NotesRepository>() ? Get.find<NotesRepository>() : null;

  /// The user's notes on this document (app notes file; v1.0.15). Shown in
  /// the reader at once and reloaded whenever the document is opened.
  final notes = <DocNote>[].obs;
  Worker? _notesWorker;

  GlobalKey<SfPdfViewerState> viewerKey = GlobalKey<SfPdfViewerState>();
  int _keyVersion = 0;

  /// A fresh key forces the viewer to reload the file (after password entry
  /// or an in-place edit such as a signature).
  GlobalKey<SfPdfViewerState> keyFor(int version) {
    if (version != _keyVersion) {
      _keyVersion = version;
      viewerKey = GlobalKey<SfPdfViewerState>();
    }
    return viewerKey;
  }

  final pdf = PdfViewerController();
  final undo = UndoHistoryController();
  late DocumentModel doc;

  final loaded = false.obs;
  final loadError = RxnString();
  final password = RxnString();
  final page = 1.obs;
  final pageCount = 0.obs;
  final continuous = true.obs;
  final horizontal = false.obs;
  final theme = ReadingTheme.light.obs;
  final chrome = true.obs; // toolbars visible
  final searching = false.obs;
  final selectedText = ''.obs;
  final annotationMode = PdfAnnotationMode.none.obs;
  final dirty = false.obs;
  final viewerVersion = 0.obs; // bump to reload file after in-place edits

  /// How the PDF is loaded. 0: from the file (normal). 1: from memory
  /// ([memoryBytes]; also used after repairing a damaged compressed PDF).
  /// 2: simple view, pages rendered as pictures by the platform's PDF
  /// renderer, for files Syncfusion can't open at all.
  final loadStage = 0.obs;
  Uint8List? memoryBytes;
  final rasterPages = <Uint8List>[].obs;
  final rasterDone = false.obs;
  bool get rasterMode => loadStage.value == 2;
  PdfTextSearchResult searchResult = PdfTextSearchResult();
  final searchInfo = ''.obs;

  @override
  void onInit() {
    final args = Get.arguments as Map;
    doc = _repo.byId(args['id'])!;
    page.value = (args['page'] as int?) ?? doc.lastPage;
    super.onInit();
    _initNotes();
  }

  void _initNotes() {
    final repo = _notesRepo;
    if (repo == null) return;
    _reloadNotes();
    _notesWorker = ever(repo.revision, (_) => _reloadNotes());
    // Re-link notes saved under an older id of this file (index rebuilt,
    // re-imported copy) and refresh its fingerprint.
    repo.attach(doc, isLive: (id) => _repo.byId(id) != null);
  }

  void _reloadNotes() {
    if (isClosed) return;
    try {
      notes.assignAll(_notesRepo?.forDoc(doc.id) ?? const []);
    } catch (e) {
      debugPrint('Notes reload failed: $e');
    }
  }

  List<DocNote> notesOn(int p) => notes.where((n) => n.page == p).toList();

  @override
  void onClose() {
    _notesWorker?.dispose();
    searchResult.removeListener(_onSearch);
    pdf.dispose();
    undo.dispose();
    super.onClose();
  }

  // ---------------------------------------------------------------- loading
  void onLoaded(PdfDocumentLoadedDetails d) {
    pageCount.value = d.document.pages.count;
    loaded.value = true;
    loadError.value = null;
    if (doc.pageCount != pageCount.value) {
      doc.pageCount = pageCount.value;
      _repo.update(doc);
    }
    if (page.value > 1 && page.value <= pageCount.value) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => pdf.jumpToPage(page.value),
      );
    }
  }

  Future<void> onLoadFailed(PdfDocumentLoadFailedDetails d) async {
    final isPwd =
        d.error.toLowerCase().contains('password') ||
        d.description.toLowerCase().contains('password');
    if (isPwd) {
      final pw = await Ui.prompt(
        password.value == null
            ? 'Password protected'
            : 'Wrong password, try again',
        hint: 'Enter PDF password',
        obscure: true,
        ok: 'Open PDF',
      );
      if (pw == null || pw.isEmpty) {
        Ui.back();
        return;
      }
      password.value = pw;
      viewerVersion.value++;
      return;
    }
    await _fallback(
      d.description.isNotEmpty
          ? d.description
          : 'This PDF could not be opened.',
    );
  }

  /// Next way to show a PDF the viewer refused: from memory, then a
  /// repaired copy (compressed PDFs with a broken cross-reference), then
  /// pages as pictures. The error is shown only when all of them fail.
  Future<void> _fallback(String reason) async {
    debugPrint('PDF load failed (stage ${loadStage.value}): $reason');
    try {
      if (loadStage.value == 0) {
        final bytes = await File(doc.path).readAsBytes();
        final (ok, fixed, pwd) = await _pdf.diagnose(bytes);
        if (pwd) {
          loadError.value = reason;
          return;
        }
        if (ok || fixed != null) {
          if (fixed != null) {
            // Keep the repaired copy (an incremental update; this is the
            // app's own copy, the user's original file is untouched) so
            // text, AI and tools work on it too.
            await File(doc.path).writeAsBytes(fixed, flush: true);
            await _files.refreshStat(doc);
            await _pdf.clearThumbs(doc.id);
          }
          memoryBytes = fixed ?? bytes;
          loadStage.value = 1;
          viewerVersion.value++;
          return;
        }
      }
      if (loadStage.value < 2) {
        await _startRaster();
        return;
      }
    } catch (e) {
      debugPrint('PDF fallback failed: $e');
    }
    loadError.value = reason;
  }

  Future<void> _startRaster() async {
    loadStage.value = 2;
    rasterPages.clear();
    rasterDone.value = false;
    try {
      final bytes = memoryBytes ?? await File(doc.path).readAsBytes();
      await for (final png in _pdf.rasterPng(bytes, dpi: 110)) {
        if (isClosed) return;
        rasterPages.add(png);
        pageCount.value = rasterPages.length;
      }
    } catch (e) {
      debugPrint('Raster fallback: $e');
    } finally {
      rasterDone.value = true;
    }
    if (rasterPages.isEmpty && !isClosed) {
      loadError.value =
          'This PDF could not be opened. It may be damaged or use features '
          'this device can\'t display. Try opening it in another app.';
    }
  }

  Future<void> openExternal() async {
    if (!await _files.openExternal(doc.path)) {
      Ui.toast('No app found to open PDF files', error: true);
    }
  }

  void onPageChanged(PdfPageChangedDetails d) {
    page.value = d.newPageNumber;
    doc.lastPage = d.newPageNumber;
    _repo.update(doc);
  }

  // ------------------------------------------------------------ navigation
  Future<void> goToPage() async {
    if (!loaded.value) return;
    final v = await Ui.prompt(
      'Page number',
      hint: '1 – ${pageCount.value}',
      ok: 'Go to page',
      keyboard: TextInputType.number,
      validate: (v) {
        final n = int.tryParse(v);
        return n == null || n < 1 || n > pageCount.value
            ? 'Enter a page from 1 to ${pageCount.value}'
            : null;
      },
    );
    final n = int.tryParse(v ?? '');
    if (n != null && n >= 1 && n <= pageCount.value) pdf.jumpToPage(n);
  }

  /// The PDF outline, parsed once per open document (off the UI thread).
  /// The app shows it in its own themed sheet instead of Syncfusion's
  /// built-in bookmark panel, which sat inside the night-mode colour filter
  /// and stayed open underneath other sheets.
  Future<List<OutlineEntry>>? _outline;
  Future<List<OutlineEntry>> outline() =>
      _outline ??= _pdf.outline(doc.path, password: password.value).catchError((
        Object e,
      ) {
        _outline = null; // let the next open retry
        throw e;
      });

  void jumpTo(int p) {
    if (p >= 1 && p <= pageCount.value) pdf.jumpToPage(p);
  }

  void zoomIn() => pdf.zoomLevel = (pdf.zoomLevel + 0.25).clamp(1.0, 5.0);
  void zoomOut() => pdf.zoomLevel = (pdf.zoomLevel - 0.25).clamp(1.0, 5.0);
  void toggleChrome() => chrome.toggle();

  bool get isBookmarked => doc.bookmarks.contains(page.value);
  final bookmarksVersion = 0.obs;
  Future<void> removeBookmark(int p) async {
    doc.bookmarks.remove(p);
    bookmarksVersion.value++;
    await _repo.update(doc);
  }

  Future<void> toggleBookmark() async {
    if (!loaded.value) return;
    isBookmarked
        ? doc.bookmarks.remove(page.value)
        : (doc.bookmarks..add(page.value)).sort();
    bookmarksVersion.value++;
    await _repo.update(doc);
    Ui.toast(
      isBookmarked ? 'Page ${page.value} bookmarked' : 'Bookmark removed',
    );
  }

  // ---------------------------------------------------------------- search
  void startSearch() {
    searching.value = true;
  }

  void search(String q) {
    searchResult.removeListener(_onSearch);
    searchResult.clear();
    if (q.trim().isEmpty) {
      searchInfo.value = '';
      return;
    }
    searchResult = pdf.searchText(q.trim());
    searchResult.addListener(_onSearch);
  }

  void _onSearch() {
    if (searchResult.hasResult) {
      searchInfo.value =
          '${searchResult.currentInstanceIndex}/${searchResult.totalInstanceCount}';
    } else if (searchResult.isSearchCompleted) {
      searchInfo.value = 'No results';
    }
  }

  void nextHit() => searchResult.nextInstance();
  void prevHit() => searchResult.previousInstance();

  /// Back button: close search first, then ask about unsaved annotations.
  Future<void> handleBack() async {
    if (searching.value) {
      endSearch();
      return;
    }
    if (await confirmLeave()) Ui.back();
  }

  void endSearch() {
    searchResult.removeListener(_onSearch);
    searchResult.clear();
    searchInfo.value = '';
    searching.value = false;
  }

  // ----------------------------------------------------- selection & notes
  void onSelection(PdfTextSelectionChangedDetails d) {
    final v = d.selectedText ?? '';
    if (v == selectedText.value) return;
    // The viewer also reports an empty selection while it is being
    // disposed (e.g. when the reader switches to a repaired copy); the
    // widget tree is locked then, so update after the frame.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!isClosed) selectedText.value = v;
      });
      return;
    }
    selectedText.value = v;
  }

  void copySelection() {
    Clipboard.setData(ClipboardData(text: selectedText.value));
    pdf.clearSelection();
    Ui.toast('Copied');
  }

  void markSelection(String type) {
    final lines = viewerKey.currentState?.getSelectedTextLines() ?? [];
    if (lines.isEmpty) return;
    final Annotation a = switch (type) {
      'underline' => UnderlineAnnotation(textBoundsCollection: lines),
      'strike' => StrikethroughAnnotation(textBoundsCollection: lines),
      'squiggly' => SquigglyAnnotation(textBoundsCollection: lines),
      _ => HighlightAnnotation(textBoundsCollection: lines),
    };
    pdf.addAnnotation(a);
    pdf.clearSelection();
    dirty.value = true;
  }

  void setAnnotationMode(PdfAnnotationMode m) {
    annotationMode.value =
        annotationMode.value == m ? PdfAnnotationMode.none : m;
    pdf.annotationMode = annotationMode.value;
  }

  Future<void> addNote() async {
    if (!loaded.value && !rasterMode) return;
    final target = page.value;
    final t = await Ui.prompt(
      'Add note to page $target',
      hint: 'Your note',
      ok: 'Add note',
    );
    if (t == null || t.trim().isEmpty) return;
    // 1. The app's own notes file: durable, shown as soon as it is written,
    //    reloaded on the next open even if writing the PDF below fails.
    //    Runs alongside the PDF save below, so that save (and its "Note
    //    saved") comes exactly as fast as before.
    final stored = _storeNote(t, target);
    if (rasterMode || !loaded.value) {
      await stored
          ? Ui.toast('Note saved', success: true)
          : Ui.toast("Couldn't save the note.", error: true);
      return;
    }
    // 2. As before: a sticky note inside the PDF (so it travels with the
    //    file when shared), written right away.
    try {
      pdf.addAnnotation(
        StickyNoteAnnotation(
          pageNumber: target,
          text: t,
          position: const Offset(40, 40),
          icon: PdfStickyNoteIcon.comment,
        ),
      );
    } catch (e) {
      debugPrint('Sticky note not added to the viewer: $e');
      await stored
          ? Ui.toast('Note saved', success: true)
          : Ui.toast("Couldn't add the note.", error: true);
      return;
    }
    dirty.value = true;
    // A note is a deliberate edit: write it into the file right away so it
    // is not lost if the reader is closed without tapping Save.
    // Saved quietly (no blocking dialog), so nothing that opens meanwhile,
    // such as the AI consent dialog, can be closed by the save finishing.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _saveQuietly(keptInApp: stored);
  }

  /// Writes a new note to the app's notes file and shows it. True when stored.
  Future<bool> _storeNote(String text, int page) async {
    final repo = _notesRepo;
    if (repo == null) return false;
    try {
      await repo.add(doc, text, page: page);
      _reloadNotes();
      return true;
    } catch (e) {
      debugPrint('Note not stored in the notes file: $e');
      return false;
    }
  }

  /// Changes the text of a note (app notes file, and the matching sticky
  /// note in the PDF when there is one).
  Future<void> editNote(DocNote n, String text) async {
    if (text.trim().isEmpty) return;
    final old = n.text;
    try {
      await _notesRepo?.edit(n.id, text);
      _reloadNotes();
    } catch (e) {
      Ui.toast("Couldn't save the note: $e", error: true);
      return;
    }
    final a = _stickyFor(n.page, old);
    if (a != null) {
      try {
        a.text = text.trim();
        dirty.value = true;
        await _saveQuietly(toast: false);
      } catch (e) {
        debugPrint('Sticky note not edited: $e');
      }
    }
    Ui.toast('Note updated', success: true);
  }

  Future<void> deleteNote(DocNote n) async {
    try {
      await _notesRepo?.remove(n.id);
      _reloadNotes();
    } catch (e) {
      Ui.toast("Couldn't delete the note: $e", error: true);
      return;
    }
    final a = _stickyFor(n.page, n.text);
    if (a != null) {
      try {
        pdf.removeAnnotation(a);
        dirty.value = true;
        await _saveQuietly(toast: false);
      } catch (e) {
        debugPrint('Sticky note not removed: $e');
      }
    }
    Ui.toast('Note deleted');
  }

  StickyNoteAnnotation? _stickyFor(int? p, String text) {
    if (p == null || !loaded.value || rasterMode) return null;
    try {
      return pdf
          .getAnnotations()
          .whereType<StickyNoteAnnotation>()
          .where((a) => a.pageNumber == p && a.text.trim() == text.trim())
          .firstOrNull;
    } catch (_) {
      return null;
    }
  }

  /// The viewer's saved bytes, checked: an empty or non-PDF result (viewer
  /// not ready) must never overwrite the user's file.
  Future<List<int>> _savedBytes() async {
    final bytes = await pdf.saveDocument();
    if (!PdfReaderService.looksLikePdf(bytes)) {
      throw StateError('The viewer returned no document to save');
    }
    return bytes;
  }

  /// [keptInApp]: the note is already in the app's notes file, so a failed
  /// PDF write is not an error (the note is kept either way).
  Future<void> _saveQuietly({
    bool toast = true,
    Future<bool>? keptInApp,
  }) async {
    try {
      final bytes = await _savedBytes();
      await File(doc.path).writeAsBytes(bytes, flush: true);
      await _files.refreshStat(doc);
      await _pdf.clearThumbs(doc.id);
      dirty.value = false;
      unawaited(_notesRepo?.attach(doc));
      if (toast) Ui.toast('Note saved', success: true);
    } catch (e) {
      // Keep the Save button so the user can retry by hand.
      debugPrint('Note auto-save failed: $e');
      final inApp = keptInApp != null && await keptInApp;
      final hardError = toast && !inApp;
      Ui.toast(
        hardError
            ? "Couldn't save the note yet. Tap Save to retry."
            : 'Note kept in DocuAI. Tap Save to also write it into the PDF.',
        error: hardError,
      );
    }
  }

  void onAnnotationChanged() => dirty.value = true;

  /// Writes annotations into the library copy (your original file elsewhere is untouched).
  /// Returns true when the file was written (only then is "saved" shown).
  Future<bool> saveAnnotations() async {
    final ok = await Ui.busy(() async {
      final bytes = await _savedBytes();
      await File(doc.path).writeAsBytes(bytes, flush: true);
      await _files.refreshStat(doc);
      await _pdf.clearThumbs(doc.id);
      return true;
    }, label: 'Saving…');
    if (ok != true) return false;
    dirty.value = false;
    unawaited(_notesRepo?.attach(doc));
    Ui.toast('Annotations saved', success: true);
    return true;
  }

  Future<void> stampSignature(Uint8List png) async {
    if (!loaded.value) return;
    if (dirty.value && !await saveAnnotations()) return;
    final target = page.value;
    final ok = await Ui.busy(() async {
      final out = await _tools.stampImage(doc.path, png, target);
      await File(doc.path).writeAsBytes(out, flush: true);
      await _files.refreshStat(doc);
      await _pdf.clearThumbs(doc.id);
      return true;
    }, label: 'Adding signature…');
    if (ok != true) return;
    loaded.value = false;
    viewerVersion.value++;
    Ui.toast('Signature added to page $target (bottom-right).', success: true);
  }

  // ------------------------------------------------------------------- AI
  Future<void> translateSelection() async {
    final t = selectedText.value;
    pdf.clearSelection();
    Get.toNamed(Routes.translate, arguments: {'text': t, 'title': doc.name});
  }

  void askAiSelection() {
    final t = selectedText.value;
    pdf.clearSelection();
    Get.toNamed(Routes.chat, arguments: {'id': doc.id, 'focus': t});
  }

  /// Takes the current selection and asks for consent. Returns the text to
  /// send, or null when there is nothing to do.
  Future<String?> takeSelectionForAi() async {
    final t = selectedText.value;
    if (t.trim().isEmpty || !await _consent.ensure()) return null;
    pdf.clearSelection();
    return t;
  }

  Future<String> explain(String text, {String task = 'explain'}) =>
      _ai.explain(text, task: task);

  void summarizePages(int from, int to) => Get.toNamed(
    Routes.summary,
    arguments: {'id': doc.id, 'from': from, 'to': to},
  );

  Future<void> translatePage() async {
    if (!loaded.value) return;
    final text = await _pageText(page.value);
    if (text == null) return;
    Get.toNamed(
      Routes.translate,
      arguments: {'text': text, 'title': '${doc.name} · page ${page.value}'},
    );
  }

  Future<String?> _pageText(int p) async {
    try {
      final t = await Ui.busy(
        () => _parser.extract(doc, password: password.value),
        label: 'Reading page…',
      );
      if (t == null) return null; // error already shown
      final text = t.pages.elementAtOrNull(p - 1) ?? '';
      if (text.trim().isEmpty) {
        Ui.toast(
          'No selectable text on this page. Run OCR first (⋯ → Extract text).',
          error: true,
        );
        return null;
      }
      return text;
    } catch (e) {
      Ui.toast('$e', error: true);
      return null;
    }
  }

  /// Text extraction; scanned PDFs go through OCR.
  bool _extracting = false;
  Future<void> extractText() async {
    if (_extracting || !loaded.value) return;
    _extracting = true;
    final progress = '0/${pageCount.value}'.obs;
    try {
      var t = await Ui.busy(
        () => _parser.extract(doc, password: password.value),
        label: 'Extracting text…',
      );
      if (t == null) return; // error already shown
      if (t.isEmpty) {
        if (password.value != null) {
          Ui.toast(
            'OCR of password-protected PDFs is not supported. Remove the password first.',
            error: true,
          );
          return;
        }
        final ocr = Get.find<OcrService>();
        if (!await ocr.ready()) return;
        t = await Ui.withProgress(
          'Scanned PDF: ${ocr.usesAi ? 'reading text with AI' : 'running OCR on device'}…',
          (report) => _parser.ocrPdf(
            doc,
            pageCount.value,
            onProgress: (a, b) {
              progress.value = '$a/$b';
              report(a, b, 'Scanned PDF: page $a of $b…');
            },
          ),
        );
      }
      Get.toNamed(
        Routes.textResult,
        arguments: {
          'title': doc.name.replaceAll(
            RegExp(r'\.pdf$', caseSensitive: false),
            '',
          ),
          'text': t.full,
          'source': t.fromOcr ? 'OCR' : 'PDF text',
        },
      );
    } catch (e) {
      Ui.toast('Could not extract text: $e', error: true);
    } finally {
      _extracting = false;
    }
  }

  // --------------------------------------------------------------- output
  Future<void> share() async {
    if (dirty.value &&
        await Ui.confirm(
          'Unsaved annotations',
          'Your highlights and notes are not in the file yet. Save them '
              'so they are included when you share.',
          ok: 'Save and share',
        )) {
      await saveAnnotations();
    }
    try {
      await _files.share([doc]);
    } catch (e) {
      Ui.toast('Could not share: $e', error: true);
    }
  }

  Future<void> printDoc() async {
    try {
      await _pdf.printPdf(doc.path, doc.name);
    } catch (e) {
      Ui.toast('Printing is not available: $e', error: true);
    }
  }

  Future<void> exportPageImage() async {
    if (!loaded.value) return;
    try {
      final bytes = await File(doc.path).readAsBytes();
      final png = await Ui.busy(
        () => _pdf.rasterPng(bytes, pages: [page.value - 1], dpi: 200).first,
        label: 'Rendering page…',
      );
      if (png == null) return;
      final base = doc.name.replaceAll(
        RegExp(r'\.pdf$', caseSensitive: false),
        '',
      );
      await _files.addBytes(png, '$base - page ${page.value}.png');
      Ui.toast('Page saved as image in Documents', success: true);
    } catch (e) {
      Ui.toast('Export failed: $e', error: true);
    }
  }

  Future<bool> confirmLeave() async {
    if (!dirty.value) return true;
    final save = await Get.dialog<bool>(
      AlertDialog(
        title: const Text('Save annotations?'),
        content: const Text(
          'You have highlights or notes that are not saved. If you discard '
          'them, they are lost.',
        ),
        actions: [
          TextButton(
            onPressed: () => Ui.back(false),
            child: const Text('Discard changes'),
          ),
          FilledButton(
            onPressed: () => Ui.back(true),
            child: const Text('Save annotations'),
          ),
        ],
      ),
    );
    if (save == null) return false;
    if (save) return saveAnnotations();
    return true;
  }
}
