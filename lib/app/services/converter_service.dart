import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import '../core/constants/app_constants.dart';
import 'office/sheet_model.dart';
import 'office/slide_model.dart';
import '../data/models/document_model.dart';
import 'convert/convert_core.dart';
import 'convert/image_pdf.dart';
import 'convert/pdf_layout.dart';
import 'convert/pdf_to_pptx.dart';
import 'convert/pdf_to_xlsx.dart';
import 'convert/layout_model.dart';
import 'convert/ocr_words.dart';
import 'convert/rich/doc_fonts.dart';
import 'convert/rich/markup_rich.dart';
import 'convert/rich/rich_model.dart';
import 'convert/rich/rich_pdf.dart';
import 'convert/rich/sheet_pdf.dart';
import 'convert/rich/slide_pdf.dart';
import 'document_parser_service.dart';
import 'export_service.dart';
import 'file_manager_service.dart';
import 'office/docx_blocks.dart';
import 'office/docx_rich_reader.dart';
import 'office/docx_layout_writer.dart';
import 'office/docx_writer.dart';
import 'office/format_sniffer.dart';
import 'office/odf_present.dart';
import 'office/odt_rtf_rich.dart';
import 'office/pptx_reader.dart';
import 'office/ppt_reader.dart';
import 'office/pptx_writer.dart';
import 'office/rich_docx_writer.dart';
import 'office/spreadsheet_reader.dart';
import 'office/styled_sheet.dart';
import 'office/text_decode.dart';
import 'pdf_reader_service.dart';
import 'pdf_tools_service.dart';

/// A conversion target.
enum ConvTarget {
  pdf('PDF', 'pdf'),
  docx('Word', 'docx'),
  xlsx('Excel', 'xlsx'),
  pptx('PowerPoint', 'pptx'),
  images('Images (PNG)', 'png'),
  txt('Text', 'txt'),
  csv('CSV', 'csv');

  const ConvTarget(this.label, this.ext);
  final String label;
  final String ext;
}

/// Result of a conversion: the new library documents (several for PDF ->
/// images) and a note on what the conversion could not keep.
class ConvResult {
  final List<DocumentModel> docs;
  final String? note;
  const ConvResult(this.docs, {this.note});
}

/// Converts files between formats. Every conversion writes NEW documents
/// into the library (Documents / Home); originals are never modified.
/// Heavy work runs in background isolates.
class ConverterService extends GetxService {
  FileManagerService get _files => Get.find<FileManagerService>();
  PdfReaderService get _pdf => Get.find<PdfReaderService>();
  PdfToolsService get _tools => Get.find<PdfToolsService>();
  DocumentParserService get _parser => Get.find<DocumentParserService>();
  ExportService get _export => Get.find<ExportService>();

  static const wordExt = {'docx', 'doc', 'odt', 'rtf'};
  static const sheetExt = {'xlsx', 'xls', 'csv'};
  static const slideExt = {'pptx', 'ppt'};
  static const textExt = {'txt', 'md'};

  /// Formats each source can become.
  static List<ConvTarget> targetsFor(String ext) {
    final e = ext.toLowerCase();
    if (e == 'pdf') {
      return const [
        ConvTarget.docx,
        ConvTarget.xlsx,
        ConvTarget.pptx,
        ConvTarget.images,
        ConvTarget.txt,
      ];
    }
    if (e == 'docx') return const [ConvTarget.pdf, ConvTarget.txt];
    // v1.0.15: OpenDocument / RTF / legacy .doc can also become .docx.
    if (wordExt.contains(e)) {
      return const [ConvTarget.pdf, ConvTarget.docx, ConvTarget.txt];
    }
    if (e == 'csv') return const [ConvTarget.xlsx, ConvTarget.pdf];
    if (sheetExt.contains(e)) return const [ConvTarget.pdf, ConvTarget.csv];
    if (slideExt.contains(e)) return const [ConvTarget.pdf];
    if (AppConstants.imageExt.contains(e)) return const [ConvTarget.pdf];
    if (textExt.contains(e)) return const [ConvTarget.pdf, ConvTarget.docx];
    // v1.0.15: web pages, e-books, JSON and XML can also become .docx.
    if (const {'html', 'htm', 'epub', 'json', 'xml'}.contains(e)) {
      return const [ConvTarget.pdf, ConvTarget.docx, ConvTarget.txt];
    }
    if (const {'odp', 'ods'}.contains(e)) {
      return const [ConvTarget.pdf, ConvTarget.txt];
    }
    return const [];
  }

  static bool canConvert(DocumentModel d) => targetsFor(d.ext).isNotEmpty;

  /// What a conversion keeps and leaves out, said up front.
  static String? limitsOf(String ext, ConvTarget t) {
    final e = ext.toLowerCase();
    if (e == 'pdf' && t == ConvTarget.docx) {
      return 'Keeps page size, fonts, sizes, colours, underline, highlight, '
          'headings, lists, positions, tables and pictures as closely as Word '
          'allows. Scanned or complex pages are placed as pictures. Choose '
          '"Keep exact look" for an identical copy.';
    }
    if (e == 'pdf' && t == ConvTarget.xlsx) {
      return 'Keeps the table layout: columns, merged headings, numbers, '
          'money and percentages, fonts, bold, text colours, cell shading, '
          'table borders, column widths and pictures. Charts and drawings '
          'are placed as pictures.';
    }
    if (t == ConvTarget.docx && e != 'pdf') {
      return switch (e) {
        'doc' =>
          'Older .doc files: the text is kept, but not its formatting '
              'or pictures.',
        'odt' || 'rtf' =>
          'Keeps fonts, sizes, bold, italic, underline, '
              'colours, alignment, lists, tables and pictures.',
        'html' || 'htm' || 'epub' =>
          'Keeps headings, bold / italic, links, '
              'lists, quotes, tables, colours and pictures.',
        _ => null,
      };
    }
    if (e == 'ods' && t == ConvTarget.pdf) {
      return 'Keeps the cells, merged cells, column widths, row heights and '
          'bold text as tables.';
    }
    if (e == 'odp' && t == ConvTarget.pdf) {
      return 'Keeps slide size, backgrounds, text boxes with their fonts, '
          'sizes and colours, shapes, pictures and tables.';
    }
    if (e == 'pdf' && t == ConvTarget.pptx) {
      return 'Each page becomes a slide of the same shape. Pick how: the page '
          'picture with editable text on top, editable only, or picture only.';
    }
    if (wordExt.contains(e) && t == ConvTarget.pdf) {
      return switch (e) {
        'docx' =>
          'Keeps fonts, headings, colours, tables, pictures, lists, '
              'page setup, headers and footers. Charts and SmartArt show as '
              'placeholders; fonts not in the app use a close match.',
        'doc' =>
          'Older .doc files: the text is kept, but not its formatting '
              'or pictures. Save it as .docx in Word for a full copy.',
        _ =>
          'Keeps fonts, sizes, bold, italic, underline, colours, '
              'alignment, lists, tables and pictures; fonts not in the app use '
              'a close match.',
      };
    }
    if (slideExt.contains(e) && t == ConvTarget.pdf) {
      return e == 'ppt'
          ? 'Older .ppt files: slide text and pictures only.'
          : 'Keeps slide size, theme, shapes, pictures, fonts, colours, '
              'bullets and tables. Charts, SmartArt and effects are not drawn.';
    }
    if (sheetExt.contains(e) && t == ConvTarget.pdf) {
      return e == 'xlsx'
          ? 'Keeps fonts, colours, fills, borders, merged cells, column '
              'widths, number formats, pictures and page setup. Charts show '
              'as placeholders; formulas show their last saved value.'
          : 'Keeps the cells, merged cells, widths and bold text as tables.';
    }
    return null;
  }

  DocFontKit? _kit;

  /// The conversion fonts, loaded once.
  Future<DocFontKit> _fontKit() async =>
      _kit ??= await DocFontKit.loadWith((a) async {
        try {
          return (await rootBundle.load(a)).buffer.asUint8List();
        } catch (_) {
          return null;
        }
      });

  String _base(DocumentModel d) => p.basenameWithoutExtension(d.name);

  Future<PdfFonts> _fontsFor(String sample) async =>
      PdfFonts(await _export.fontFor(sample));

  /// A Word-family file (.docx/.doc/.odt/.rtf) laid out as PDF pages with
  /// its fonts, headings, tables and pictures, without saving anything.
  /// Used by Word -> PDF and by the viewer's page view (v1.0.20).
  Future<Uint8List> wordToPdfBytes(DocumentModel src) async {
    final from = src.ext.toLowerCase();
    final path = src.path;
    final base = src.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    final bytes = await File(path).readAsBytes();
    final kit = await _fontKit();
    RDoc? doc;
    try {
      doc = await runInBackground(_readWordRich, (bytes, from, base));
    } catch (e) {
      Get.log('Word -> PDF: formatted read failed, text only: $e');
    }
    if (doc == null) {
      final t = await _parser.extract(src);
      doc = MarkupRich.plain(
        t.pages.join('\n\n'),
        title: base,
        style: const RStyle(font: 'Times New Roman', size: 12),
      );
    }
    if (doc.plainText.trim().isEmpty &&
        !doc.allBlocks.any(
          (b) =>
              b is RTable || (b is RPara && b.runs.any((r) => r.image != null)),
        )) {
      _requireText('');
    }
    try {
      final out = await runInBackground(_richToPdf, (doc, kit));
      return out;
    } catch (e) {
      Get.log('Word -> PDF layout failed, simple layout: $e');
      final List<DocBlock> blocks =
          FormatSniffer.isZip(bytes) && from == 'docx'
              ? await runInBackground(DocxBlocks.read, bytes)
              : ConvertCore.textToBlocks(doc.plainText);
      final sample = blocks
          .map((b) => b is DocPara ? b.text : '')
          .take(80)
          .join(' ');
      final fonts = await _fontsFor(sample);
      final out = await runInBackground(_blocksToPdf, (blocks, fonts, base));
      return out;
    }
  }

  Future<DocumentModel> _save(Uint8List bytes, String name) =>
      _files.addBytes(bytes, name);

  /// Runs one conversion. [onProgress] gets a short status line.
  ///
  /// [onFraction] gets 0..1 while the total is known (pages rendered,
  /// pages laid out). [pdfWordMode] picks how PDF -> Word places pages.
  Future<ConvResult> convert(
    DocumentModel src,
    ConvTarget to, {
    void Function(String)? onProgress,
    void Function(double?)? onFraction,
    PdfWordMode pdfWordMode = PdfWordMode.layout,
    PdfSlideMode pdfSlideMode = PdfSlideMode.layered,
  }) async {
    final from = src.ext.toLowerCase();
    if (!targetsFor(from).contains(to)) {
      throw UnsupportedError('.$from can\'t be converted to ${to.label}');
    }
    final path = src.path;
    final base = _base(src);
    final note = limitsOf(from, to);
    onProgress?.call('Converting ${src.name}…');

    // ---------------------------------------------------------------- PDF
    if (from == 'pdf') {
      final bytes = await File(path).readAsBytes();
      switch (to) {
        case ConvTarget.docx:
          return _pdfToWord(
            bytes,
            base,
            mode: pdfWordMode,
            onProgress: onProgress,
            onFraction: onFraction,
          );
        case ConvTarget.xlsx:
          onProgress?.call('Reading the tables…');
          Uint8List out;
          try {
            final pages = await runInBackground(PdfLayout.extract, bytes);
            if (pages.every((p) => !p.hasText)) _requireText('');
            out =
                await _pdfToStyledXlsx(bytes, pages, onProgress, onFraction) ??
                await runInBackground(PdfToXlsx.build, pages);
          } on FormatException {
            rethrow;
          } catch (e) {
            Get.log('PDF -> Excel layout failed, plain rows: $e');
            final rows = await runInBackground(ConvertCore.pdfRows, bytes);
            if (rows.every((p) => p.isEmpty)) _requireText('');
            out = await runInBackground(ConvertCore.pdfRowsToXlsx, rows);
          }
          return ConvResult([await _save(out, '$base.xlsx')], note: note);
        case ConvTarget.txt:
          final pages = await runInBackground(ConvertCore.pdfText, bytes);
          _requireText(pages.join());
          final out = Uint8List.fromList(utf8.encode(pages.join('\n\n')));
          return ConvResult([await _save(out, '$base.txt')]);
        case ConvTarget.images:
          final docs = <DocumentModel>[];
          var i = 0;
          final total = await _pageCount(bytes);
          await for (final png in _pdf.rasterPng(bytes, dpi: 200)) {
            i++;
            onProgress?.call(
              total > 0 ? 'Rendering page $i of $total…' : 'Rendering page $i…',
            );
            if (total > 0) onFraction?.call(i / total);
            docs.add(await _save(png, '$base - page $i.png'));
          }
          if (docs.isEmpty) {
            throw const FormatException('No pages could be rendered');
          }
          return ConvResult(docs);
        case ConvTarget.pptx:
          return _pdfToSlides(
            bytes,
            base,
            mode: pdfSlideMode,
            onProgress: onProgress,
            onFraction: onFraction,
          );
        default:
          break;
      }
    }

    // ---------------------------------------------------------------- Word
    if (wordExt.contains(from) && to == ConvTarget.pdf) {
      onProgress?.call('Laying out the pages…');
      final out = await wordToPdfBytes(src);
      return ConvResult([await _save(out, '$base.pdf')], note: note);
    }

    // ------------------------------------------- Word family -> .docx (v1.0.15)
    if (wordExt.contains(from) && to == ConvTarget.docx) {
      final bytes = await File(path).readAsBytes();
      onProgress?.call('Writing the Word file…');
      try {
        final doc = await runInBackground(_readWordRich, (bytes, from, base));
        if (doc != null) {
          final out = await runInBackground(RichDocxWriter.build, doc);
          return ConvResult([await _save(out, '$base.docx')], note: note);
        }
      } catch (e) {
        Get.log('Word -> Word formatted failed, plain paragraphs: $e');
      }
      final t = await _parser.extract(src);
      final text = t.pages.join('\n\n');
      _requireText(text);
      final out = await runInBackground(_blocksToDocx, (
        ConvertCore.textToBlocks(text),
        base,
      ));
      return ConvResult([await _save(out, '$base.docx')], note: note);
    }

    // ------------------------------------- OpenDocument sheets / slides -> PDF
    // v1.0.15: real tables and slides instead of plain text; any failure
    // falls through to the text layout below (the v1.0.14 behaviour).
    if (from == 'ods' && to == ConvTarget.pdf) {
      try {
        final bytes = await File(path).readAsBytes();
        final wb = await runInBackground(OdsReader.read, bytes);
        final kit = await _fontKit();
        final out = await runInBackground(_sheetsToPdf, (
          bytes,
          from,
          wb,
          kit,
          base,
        ));
        return ConvResult([await _save(out, '$base.pdf')], note: note);
      } catch (e) {
        Get.log('ODS -> PDF tables failed, text layout: $e');
      }
    }
    if (from == 'odp' && to == ConvTarget.pdf) {
      try {
        final bytes = await File(path).readAsBytes();
        final deck = await runInBackground(OdpReader.read, bytes);
        final kit = await _fontKit();
        final out = await runInBackground(_slidesToPdf, (deck, kit, base));
        return ConvResult([await _save(out, '$base.pdf')], note: note);
      } catch (e) {
        Get.log('ODP -> PDF slides failed, text layout: $e');
      }
    }

    // ---------------------------------------------------------------- sheets
    if (sheetExt.contains(from)) {
      final bytes = await File(path).readAsBytes();
      final wb = await runInBackground(_readSheet, (bytes, from));
      switch (to) {
        case ConvTarget.pdf:
          final kit = await _fontKit();
          try {
            final out = await runInBackground(_sheetsToPdf, (
              bytes,
              from,
              wb,
              kit,
              base,
            ));
            return ConvResult([await _save(out, '$base.pdf')], note: note);
          } catch (e) {
            Get.log('Excel -> PDF layout failed, simple tables: $e');
            final sample = wb.sheets.map((s) => s.toText()).join(' ');
            final fonts = await _fontsFor(
              sample.length > 2000 ? sample.substring(0, 2000) : sample,
            );
            final out = await runInBackground(_workbookToPdf, (wb, fonts));
            return ConvResult([await _save(out, '$base.pdf')], note: note);
          }
        case ConvTarget.xlsx:
          final out = await runInBackground(_workbookToXlsx, wb);
          return ConvResult([await _save(out, '$base.xlsx')]);
        case ConvTarget.csv:
          final docs = <DocumentModel>[];
          final nonEmpty = wb.sheets.where((s) => !s.isEmpty).toList();
          for (final s in nonEmpty.isEmpty ? wb.sheets : nonEmpty) {
            final name =
                nonEmpty.length > 1 ? '$base - ${s.name}.csv' : '$base.csv';
            docs.add(
              await _save(
                ConvertCore.csvBytes(ConvertCore.sheetToCsv(s)),
                name,
              ),
            );
          }
          return ConvResult(
            docs,
            note:
                docs.length > 1
                    ? 'CSV holds one sheet per file: ${docs.length} files made.'
                    : null,
          );
        default:
          break;
      }
    }

    // ---------------------------------------------------------------- slides
    if (slideExt.contains(from) && to == ConvTarget.pdf) {
      final bytes = await File(path).readAsBytes();
      final deck = await runInBackground(_readDeck, bytes);
      final kit = await _fontKit();
      try {
        final out = await runInBackground(_slidesToPdf, (deck, kit, base));
        return ConvResult([await _save(out, '$base.pdf')], note: note);
      } catch (e) {
        Get.log('Slides -> PDF layout failed, simple slides: $e');
        final fonts = await _fontsFor(
          deck.slides.map((s) => s.plainText).take(20).join(' '),
        );
        final out = await runInBackground(_deckToPdf, (deck, fonts));
        return ConvResult([await _save(out, '$base.pdf')], note: note);
      }
    }

    // ---------------------------------------------------------------- images
    if (AppConstants.imageExt.contains(from) && to == ConvTarget.pdf) {
      final raw = await File(path).readAsBytes();
      Uint8List out;
      try {
        out = await runInBackground(_imageToPdf, raw);
      } catch (e) {
        Get.log('Image -> PDF (own page size) failed, A4: $e');
        out = await _tools.imagesToPdf([raw]);
      }
      return ConvResult([await _save(out, '$base.pdf')]);
    }

    // ------------------------------------------------- text-like formats
    final t = await _parser.extract(src);
    final text = t.pages.join('\n\n');
    _requireText(text);
    switch (to) {
      case ConvTarget.pdf:
        final kit = await _fontKit();
        try {
          final raw = await File(path).readAsBytes();
          final doc = await runInBackground(_markupRich, (
            raw,
            from,
            text,
            base,
          ));
          final out = await runInBackground(_richToPdf, (doc, kit));
          return ConvResult([await _save(out, '$base.pdf')], note: note);
        } catch (e) {
          Get.log('Text -> PDF layout failed, simple layout: $e');
          final fonts = await _fontsFor(text);
          final blocks = ConvertCore.textToBlocks(text);
          final out = await runInBackground(_blocksToPdf, (
            blocks,
            fonts,
            base,
          ));
          return ConvResult([await _save(out, '$base.pdf')], note: note);
        }
      case ConvTarget.docx:
        try {
          final raw = await File(path).readAsBytes();
          final doc = await runInBackground(_markupRich, (
            raw,
            from,
            text,
            base,
          ));
          final out = await runInBackground(RichDocxWriter.build, doc);
          return ConvResult([await _save(out, '$base.docx')]);
        } catch (e) {
          Get.log('Text -> Word formatted failed, plain paragraphs: $e');
          final blocks = ConvertCore.textToBlocks(text);
          final out = await runInBackground(_blocksToDocx, (blocks, base));
          return ConvResult([await _save(out, '$base.docx')]);
        }
      case ConvTarget.txt:
        final out = Uint8List.fromList(utf8.encode(text));
        return ConvResult([await _save(out, '$base.txt')]);
      default:
        throw UnsupportedError('.$from can\'t be converted to ${to.label}');
    }
  }

  Future<int> _pageCount(Uint8List bytes) async {
    try {
      return (await runInBackground(ConvertCore.pdfPageSizes, bytes)).length;
    } catch (_) {
      return 0;
    }
  }

  /// PDF -> Word that keeps the look: each PDF page becomes a Word section
  /// of the same size; text keeps fonts, sizes, bold/italic, colours,
  /// alignment, indents and spacing; aligned text grids become tables;
  /// pictures are cut from the rendered page and placed where they were.
  /// Scanned or very complex pages (and every page with
  /// [PdfWordMode.exact]) are placed as a full-page picture with the page's
  /// text kept as hidden text.
  Future<ConvResult> _pdfToWord(
    Uint8List bytes,
    String base, {
    required PdfWordMode mode,
    void Function(String)? onProgress,
    void Function(double?)? onFraction,
  }) async {
    onProgress?.call('Reading the PDF layout…');
    onFraction?.call(null);
    final pages = await runInBackground(PdfLayout.extract, bytes);
    if (pages.isEmpty) throw const FormatException('This PDF has no pages');
    final body = bodySizeOf(pages);
    // Rendering gives pictures and text colours (and the exact look);
    // without it (a renderer failure) the text layout is still converted.
    final dpi = mode == PdfWordMode.exact ? 150.0 : 110.0;
    final built = <LPage>[];
    var rendered = 0;
    var ocrPages = 0;
    try {
      await for (final png in _pdf.rasterPng(bytes, dpi: dpi)) {
        if (rendered >= pages.length) break;
        final i = rendered++;
        onProgress?.call('Laying out page ${i + 1} of ${pages.length}…');
        var page = pages[i];
        List<LBox>? layout;
        if (mode == PdfWordMode.layout && !page.turned) {
          // On-device AI: PP-DocLayout-S finds titles, text, tables and
          // pictures; scanned pages are read with ML Kit OCR first.
          layout = await LayoutModel.detect(
            png,
            pageWidth: page.width,
            pageHeight: page.height,
          );
          if (!page.hasText) {
            final w = _pngWidth(png);
            final ocr =
                w == null
                    ? null
                    : await OcrWords.read(png, page, imageWidth: w);
            if (ocr != null) {
              page = ocr;
              ocrPages++;
            }
          }
        }
        built.add(
          await runInBackground(
            PdfLayout.buildPage,
            PageJob(page, png, mode, bodySize: body, layout: layout),
          ),
        );
        onFraction?.call(rendered / pages.length);
      }
    } catch (e) {
      Get.log('PDF -> Word: rendering stopped at page ${rendered + 1}: $e');
    }
    for (var i = built.length; i < pages.length; i++) {
      onProgress?.call('Laying out page ${i + 1} of ${pages.length}…');
      built.add(
        await runInBackground(
          PdfLayout.buildPage,
          PageJob(pages[i], null, PdfWordMode.layout, bodySize: body),
        ),
      );
      onFraction?.call((i + 1) / pages.length);
    }
    final exact = built.where((p) => p.exact).length;
    final empty =
        built
            .where((p) => !p.exact && p.blocks.isEmpty && p.images.isEmpty)
            .length;
    if (exact == 0 && empty == built.length) _requireText('');
    onProgress?.call('Writing the Word file…');
    onFraction?.call(null);
    final out = await runInBackground(_layoutDocx, (built, base));
    final note = pdfWordNote(mode, exact: exact, total: built.length);
    return ConvResult(
      [await _save(out, '$base.docx')],
      note:
          ocrPages == 0
              ? note
              : '${note.isEmpty ? '' : '$note '}$ocrPages scanned page${ocrPages == 1 ? ' was' : 's were'} read with on-device OCR; check names and numbers.',
    );
  }

  /// Width of a PNG from its IHDR header (no decode).
  static int? _pngWidth(Uint8List png) {
    if (png.length < 24 || png[0] != 0x89 || png[1] != 0x50) return null;
    return (png[16] << 24) | (png[17] << 16) | (png[18] << 8) | png[19];
  }

  /// PDF -> Excel with colours, fills, borders and pictures read from the
  /// rendered pages (v1.0.15). Null when rendering or building fails, so
  /// the caller uses the v1.0.14 table-only workbook.
  Future<Uint8List?> _pdfToStyledXlsx(
    Uint8List bytes,
    List<PPage> pages,
    void Function(String)? onProgress,
    void Function(double?)? onFraction,
  ) async {
    if (pages.isEmpty || pages.length > 50) return null;
    try {
      final pngs = <Uint8List?>[];
      await for (final png in _pdf.rasterPng(bytes, dpi: 110)) {
        if (pngs.length >= pages.length) break;
        pngs.add(png);
        onProgress?.call('Reading page ${pngs.length} of ${pages.length}…');
        onFraction?.call(pngs.length / pages.length);
      }
      onFraction?.call(null);
      if (pngs.isEmpty) return null;
      onProgress?.call('Writing the Excel file…');
      return await runInBackground(PdfToXlsx.buildStyled, (pages, pngs));
    } catch (e) {
      Get.log('PDF -> Excel styled build failed, tables only: $e');
      return null;
    }
  }

  /// The size most of the document's text is set in (by characters).
  static double bodySizeOf(List<PPage> pages) {
    final bySize = <double, int>{};
    for (final p in pages) {
      for (final w in p.words) {
        final k = (w.size * 2).round() / 2;
        bySize[k] = (bySize[k] ?? 0) + w.text.length;
      }
    }
    if (bySize.isEmpty) return 0;
    return bySize.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  /// PDF -> PowerPoint: one slide per page at the page's shape.
  Future<ConvResult> _pdfToSlides(
    Uint8List bytes,
    String base, {
    required PdfSlideMode mode,
    void Function(String)? onProgress,
    void Function(double?)? onFraction,
  }) async {
    final sizes = await runInBackground(ConvertCore.pdfPageSizes, bytes);
    if (sizes.isEmpty) throw const FormatException('This PDF has no pages');
    List<PPage> pages = const [];
    if (mode != PdfSlideMode.picture) {
      onProgress?.call('Reading the text…');
      try {
        pages = await runInBackground(PdfLayout.extract, bytes);
      } catch (e) {
        Get.log('PDF -> PowerPoint: no text layout ($e), pictures only');
      }
    }
    final slides = <PptxSlide>[];
    var i = 0;
    await for (final png in _pdf.rasterPng(
      bytes,
      dpi: mode == PdfSlideMode.picture ? 110 : 150,
    )) {
      if (i >= sizes.length) break;
      onProgress?.call('Building slide ${i + 1} of ${sizes.length}…');
      final page =
          i < pages.length
              ? pages[i]
              : PPage(sizes[i].width, sizes[i].height, const []);
      slides.add(
        await runInBackground(
          PdfToPptx.buildSlide,
          SlideJob(page, png, pages.isEmpty ? PdfSlideMode.picture : mode),
        ),
      );
      i++;
      onFraction?.call(i / sizes.length);
    }
    if (slides.isEmpty) {
      throw const FormatException('No pages could be rendered');
    }
    final first = sizes.first;
    final out = await runInBackground(_buildRichPptx, (
      slides,
      first.width,
      first.height,
    ));
    return ConvResult(
      [await _save(out, '$base.pptx')],
      note: switch (mode) {
        PdfSlideMode.picture => 'Each page is a picture slide (not editable).',
        PdfSlideMode.editable =>
          'Text is editable; pictures are cut from the page. '
              'Lines and shading behind the text are not copied.',
        PdfSlideMode.layered =>
          'Each slide shows the page with its text as '
              'editable text boxes on top.',
      },
    );
  }

  /// What the Word file keeps, said after converting.
  static String pdfWordNote(
    PdfWordMode mode, {
    required int exact,
    required int total,
  }) {
    if (mode == PdfWordMode.exact || exact == total) {
      return 'Pages are placed as pictures, so they look exactly like the '
          'PDF. The text is in the file as hidden text: turn on Show '
          'hidden text (¶) in Word to see or copy it.';
    }
    final pics =
        exact > 0
            ? ' $exact scanned or complex page${exact == 1 ? ' was' : 's were'} '
                'kept as a picture.'
            : '';
    return 'Fonts, sizes, colours, positions, tables and pictures are '
        'rebuilt as closely as Word allows; check complex pages.$pics';
  }

  static void _requireText(String text) {
    if (text.trim().isEmpty) {
      throw const FormatException(
        'No text was found in this file. If it is a scan, use Extract text '
        '(OCR) first.',
      );
    }
  }

  /// Several outputs (PDF -> images) as one .zip for "Save to device".
  Future<String> zipOf(List<DocumentModel> docs, String name) async {
    final arc = Archive();
    for (final d in docs) {
      final b = await File(d.path).readAsBytes();
      arc.addFile(ArchiveFile(d.name, b.length, b));
    }
    final path = await _files.exportPath(name);
    await File(path).writeAsBytes(ZipEncoder().encode(arc), flush: true);
    return path;
  }
}

// ------------------------------------------------- background entry points
// Top-level, so a background isolate receives only their arguments (a
// closure inside a method could capture the service and fail to send).

Uint8List _layoutDocx((List<LPage>, String) a) =>
    DocxLayoutWriter.build(a.$1, title: a.$2);

Uint8List _blocksToPdf((List<DocBlock>, PdfFonts, String) a) =>
    ConvertCore.blocksToPdf(a.$1, fonts: a.$2, title: a.$3);

Uint8List _blocksToDocx((List<DocBlock>, String) a) =>
    DocxWriter.build(a.$1, title: a.$2);

Workbook _readSheet((Uint8List, String) a) =>
    SpreadsheetReader.read(a.$1, a.$2);

Uint8List _workbookToPdf((Workbook, PdfFonts) a) =>
    ConvertCore.workbookToPdf(a.$1, fonts: a.$2);

Uint8List _workbookToXlsx(Workbook wb) => ConvertCore.workbookToXlsx(wb);

SlideDeck _readDeck(Uint8List bytes) {
  if (FormatSniffer.isZip(bytes)) return PptxReader.read(bytes);
  if (FormatSniffer.isCfb(bytes)) return PptReader.read(bytes);
  throw const FormatException('This is not a PowerPoint file');
}

Uint8List _deckToPdf((SlideDeck, PdfFonts) a) =>
    ConvertCore.deckToPdf(a.$1, fonts: a.$2);

Uint8List _buildRichPptx((List<PptxSlide>, double, double) a) =>
    PptxWriter.buildSlides(a.$1, widthPt: a.$2, heightPt: a.$3);

Uint8List _richToPdf((RDoc, DocFontKit) a) => RichPdf.build(a.$1, kit: a.$2);

Uint8List _slidesToPdf((SlideDeck, DocFontKit, String) a) =>
    SlidePdf.build(a.$1, kit: a.$2, title: a.$3);

Uint8List _imageToPdf(Uint8List raw) => ImagePdf.build([raw]);

/// Word, OpenDocument or RTF with its formatting; null when the format
/// carries none (legacy .doc), so the caller uses the text.
RDoc? _readWordRich((Uint8List, String, String) a) {
  final (bytes, ext, title) = a;
  if (FormatSniffer.isZip(bytes)) {
    // .docx (also a .doc or .rtf that is really a .docx), or .odt.
    final arc = MarkupRich.archiveOf(bytes);
    if (arc?.findFile('word/document.xml') != null) {
      return DocxRichReader.read(bytes, title: title);
    }
    if (arc?.findFile('content.xml') != null) {
      return OdtRich.read(bytes, title: title);
    }
    return null;
  }
  final head = String.fromCharCodes(bytes.take(8));
  if (head.startsWith('{\\rtf')) {
    return RtfRich.read(latin1.decode(bytes, allowInvalid: true), title: title);
  }
  return null;
}

/// Spreadsheets with their look (XLSX styles; other workbooks with the
/// cells, merges, widths and bold text they carry).
Uint8List _sheetsToPdf((Uint8List, String, Workbook, DocFontKit, String) a) {
  final (bytes, ext, wb, kit, title) = a;
  XWorkbook styled;
  if (FormatSniffer.isZip(bytes)) {
    try {
      styled = StyledSheetReader.readXlsx(bytes);
    } catch (_) {
      styled = _plainSheets(wb, kit, ext);
    }
  } else {
    styled = _plainSheets(wb, kit, ext);
  }
  return SheetPdf.build(styled, kit: kit, title: title, fileName: title);
}

XWorkbook _plainSheets(Workbook wb, DocFontKit kit, String ext) {
  final book = PdfFontBook(kit);
  double measure(String t, bool bold) {
    var w = 0.0;
    for (final (piece, f) in book.split(t, 'Calibri', 11, bold: bold)) {
      w += book.width(piece, f);
    }
    return w;
  }

  return StyledSheetReader.fromWorkbook(
    wb,
    boldFirstRow: ext == 'csv',
    measure: measure,
  );
}

/// Text-like sources with whatever formatting they carry.
RDoc _markupRich((Uint8List, String, String, String) a) {
  final (raw, ext, text, title) = a;
  switch (ext) {
    case 'md':
      return MarkupRich.markdown(TextDecode.decode(raw), title: title);
    case 'html':
    case 'htm':
      return MarkupRich.htmlDoc(TextDecode.decode(raw), title: title);
    case 'epub':
      return MarkupRich.epub(raw, title: title);
    case 'json':
      return MarkupRich.code(text, title: title, json: true);
    case 'xml':
      return MarkupRich.code(text, title: title);
    default:
      return MarkupRich.plain(text, title: title);
  }
}
