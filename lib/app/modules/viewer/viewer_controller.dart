import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/ui_helpers.dart';
import '../../data/models/doc_note.dart';
import '../../data/models/document_model.dart';
import '../../data/models/document_text.dart';
import '../../data/repositories/document_repository.dart';
import '../../data/repositories/notes_repository.dart';
import '../../core/utils/doc_opener.dart';
import '../../services/ads_service.dart';
import '../../core/config/ads_config.dart';
import '../../services/document_parser_service.dart';
import '../../services/office/sheet_model.dart';
import '../../services/office/slide_model.dart';
import '../../services/file_manager_service.dart';
import '../../services/export_service.dart';
import '../../services/converter_service.dart';
import '../../services/pdf_tools_service.dart';

/// Viewer for every non-PDF format. Images are shown natively; spreadsheets
/// (XLSX/XLS/CSV) as a real grid and presentations (PPTX/PPT) as slides,
/// each with a switch to plain text; Word, text, HTML and EPUB files as
/// extracted, selectable text ("Open in app" gives the original rendering).
class ViewerController extends GetxController {
  final repo = Get.find<DocumentRepository>();
  final _parser = Get.find<DocumentParserService>();
  final _files = Get.find<FileManagerService>();
  final _tools = Get.find<PdfToolsService>();

  late DocumentModel doc;
  final loading = true.obs;
  final error = RxnString();
  final text = Rxn<DocumentText>();
  final query = ''.obs;
  final fontSize = 15.0.obs;

  /// Grid / slides for spreadsheets and presentations.
  final workbook = Rxn<Workbook>();
  final deck = Rxn<SlideDeck>();

  /// Word files laid out as real pages (fonts, tables, pictures), shown
  /// with the PDF viewer; null until ready or when layout fails (v1.0.20).
  final pages = Rxn<Uint8List>();
  final pagesLoading = false.obs;

  /// True while showing the grid or slides (false = text).
  final visual = true.obs;

  bool get isImage => doc.kind == DocKind.image;
  bool get canExtract => _parser.canExtract(doc);
  bool get isGrid => DocumentParserService.gridExt.contains(doc.ext);
  bool get isSlides => DocumentParserService.slideExt.contains(doc.ext);
  bool get isWord => ConverterService.wordExt.contains(doc.ext.toLowerCase());
  bool get hasVisual =>
      workbook.value != null || deck.value != null || pages.value != null;
  bool get showingVisual => visual.value && hasVisual;

  /// The user's notes on this document (v1.0.15), kept in the app's notes
  /// file so they survive restarts.
  final NotesRepository? _notesRepo =
      Get.isRegistered<NotesRepository>() ? Get.find<NotesRepository>() : null;
  final notes = <DocNote>[].obs;
  Worker? _notesWorker;
  bool get notesAvailable => _notesRepo != null;

  @override
  void onInit() {
    doc = repo.byId((Get.arguments as Map)['id'])!;
    super.onInit();
    final nr = _notesRepo;
    if (nr != null) {
      _reloadNotes();
      _notesWorker = ever(nr.revision, (_) => _reloadNotes());
      nr.attach(doc, isLive: (id) => repo.byId(id) != null);
    }
    if (isGrid || isSlides) {
      loadVisual();
    } else if (!isImage) {
      load();
      if (isWord) loadPages();
    }
    if (isImage) loading.value = false;
  }

  @override
  void onClose() {
    _notesWorker?.dispose();
    super.onClose();
  }

  void _reloadNotes() {
    if (isClosed) return;
    try {
      notes.assignAll(_notesRepo?.forDoc(doc.id) ?? const []);
    } catch (e) {
      debugPrint('Notes reload failed: $e');
    }
  }

  Future<void> addNote() async {
    final t = await Ui.prompt('Add note', hint: 'Your note', ok: 'Add note');
    if (t == null || t.trim().isEmpty || _notesRepo == null) return;
    try {
      await _notesRepo.add(doc, t);
      _reloadNotes();
      Ui.toast('Note saved', success: true);
    } catch (e) {
      Ui.toast("Couldn't save the note: $e", error: true);
    }
  }

  Future<void> editNote(DocNote n, String text) async {
    try {
      await _notesRepo?.edit(n.id, text);
      _reloadNotes();
      Ui.toast('Note updated', success: true);
    } catch (e) {
      Ui.toast("Couldn't save the note: $e", error: true);
    }
  }

  Future<void> deleteNote(DocNote n) async {
    try {
      await _notesRepo?.remove(n.id);
      _reloadNotes();
      Ui.toast('Note deleted');
    } catch (e) {
      Ui.toast("Couldn't delete the note: $e", error: true);
    }
  }

  void zoomText(double delta) =>
      fontSize.value = (fontSize.value + delta).clamp(11.0, 28.0);

  bool _converting = false;

  /// Reads the grid or slides; their text feeds search and the AI actions.
  /// A file the visual reader can't handle falls back to the text view.
  Future<void> loadVisual() async {
    loading.value = true;
    error.value = null;
    try {
      if (isGrid) {
        final wb = await _parser.workbook(doc);
        workbook.value = wb;
        text.value = DocumentText(wb.toSections());
      } else {
        final d = await _parser.deck(doc);
        deck.value = d;
        text.value = DocumentText(d.toSections());
      }
      doc.pageCount = text.value!.pages.length;
      if (!text.value!.isEmpty) await _parser.cache(doc, text.value!);
      loading.value = false;
    } catch (e) {
      if (doc.ext == 'ppt' || doc.ext == 'xls') {
        error.value =
            'This older .${doc.ext} file couldn\'t be read here'
            '${e is FormatException ? ' (${e.message})' : ''}. '
            'Open it with another app to see it.';
        loading.value = false;
      } else {
        await load(); // the text reader is more forgiving
      }
    }
  }

  void toggleVisual() => visual.toggle();

  /// Lays the Word file out as pages (cached per file and size).
  Future<void> loadPages() async {
    if (pagesLoading.value) return;
    pagesLoading.value = true;
    try {
      final f = File(doc.path);
      final stat = await f.stat();
      final dir = await getTemporaryDirectory();
      final cache = File(
        '${dir.path}/docuai_pages_${doc.id}_${stat.size}_'
        '${stat.modified.millisecondsSinceEpoch}.pdf',
      );
      Uint8List bytes;
      if (await cache.exists()) {
        bytes = await cache.readAsBytes();
      } else {
        bytes = await Get.find<ConverterService>().wordToPdfBytes(doc);
        await cache.writeAsBytes(bytes, flush: true);
      }
      if (!isClosed) pages.value = bytes;
    } catch (e) {
      debugPrint('Word page view unavailable: $e');
    } finally {
      if (!isClosed) pagesLoading.value = false;
    }
  }

  Future<void> load() async {
    loading.value = true;
    error.value = null;
    try {
      text.value = await _parser.extract(doc);
      doc.pageCount = text.value!.pages.length;
    } on UnsupportedFormatException catch (e) {
      error.value = e.message;
    } catch (e) {
      error.value = 'Could not read this file: $e';
    } finally {
      loading.value = false;
    }
  }

  Future<void> ocrImage() async {
    final t = await AdsService.to.maybeShowInterstitial(
      AdPlacement.interstitialOcr,
      then:
          () => Ui.busy(
            () => _parser.extract(doc),
            label: 'Reading text on device…',
          ),
    );
    if (t == null) return; // error already shown
    if (t.isEmpty) {
      Ui.toast('No text found in this image', error: true);
      return;
    }
    text.value = t;
  }

  Future<void> openExternal() async {
    if (!await AdsService.external(() => _files.openExternal(doc.path))) {
      Ui.toast('No app found to open .${doc.ext} files', error: true);
    }
  }

  /// Converts to a NEW PDF; the original stays as is.
  Future<void> convertToPdf() async {
    if (_converting) return;
    _converting = true;
    try {
      final base = doc.name.replaceAll(RegExp(r'\.[^.]+$'), '');
      final created = await AdsService.to.maybeShowInterstitial(
        AdPlacement.interstitialExport,
        then:
            () => Ui.busy(() async {
              final Uint8List bytes;
              if (isImage) {
                bytes = await _tools.imagesToPdf([
                  await File(doc.path).readAsBytes(),
                ]);
              } else {
                final t = text.value ?? await _parser.extract(doc);
                if (t.isEmpty) {
                  throw UnsupportedFormatException(
                    'There is no text to convert.',
                  );
                }
                return Get.find<ExportService>().exportText(
                  t.pages.join('\n\n'),
                  base,
                  ExportFormat.pdf,
                  title: base,
                );
              }
              return _files.addBytes(bytes, '$base.pdf');
            }, label: 'Converting to PDF…'),
      );
      if (created != null) {
        Ui.toast('Saved $base.pdf');
        DocOpener.open(created);
      }
    } catch (e) {
      Ui.toast('Conversion failed: $e', error: true);
    } finally {
      _converting = false;
    }
  }
}
