import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:get/get.dart';
import 'package:xml/xml.dart';

import '../data/models/document_model.dart';
import '../data/models/document_text.dart';
import 'ocr_service.dart';
import 'office/ppt_reader.dart';
import 'office/pptx_reader.dart';
import 'office/sheet_model.dart';
import 'office/slide_model.dart';
import 'office/spreadsheet_reader.dart';
import 'office/office_zip.dart';
import 'office/doc_reader.dart';
import 'office/format_sniffer.dart';
import 'office/text_decode.dart';
import 'pdf_reader_service.dart';
import 'storage_service.dart';

class UnsupportedFormatException implements Exception {
  final String message;
  UnsupportedFormatException(this.message);
  @override
  String toString() => message;
}

/// Turns any supported file into plain text (per page/section), with a disk cache.
/// Legacy binary .doc, .xls and .ppt are read by the readers in
/// services/office/.
class DocumentParserService extends GetxService {
  final _s = Get.find<StorageService>();
  final _pdf = Get.find<PdfReaderService>();
  final _ocr = Get.find<OcrService>();

  /// Formats with no text reader (none since v1.0.11: legacy .doc is read
  /// by DocReader).
  static const unsupportedText = <String>{};

  /// Formats shown as a real spreadsheet grid.
  static const gridExt = {'xlsx', 'xls', 'csv'};

  /// Formats shown as slides.
  static const slideExt = {'pptx', 'ppt'};

  /// Spreadsheet for the grid viewer (parsed off the UI thread).
  Future<Workbook> workbook(DocumentModel d) async {
    final path = d.path, ext = d.ext;
    return Isolate.run(
      () => SpreadsheetReader.read(File(path).readAsBytesSync(), ext),
    );
  }

  /// Presentation for the slide viewer (parsed off the UI thread).
  Future<SlideDeck> deck(DocumentModel d) async {
    final path = d.path, ext = d.ext;
    return Isolate.run(() {
      final bytes = File(path).readAsBytesSync();
      if (bytes.isEmpty) throw const FormatException('This file is empty');
      // By content: a .pptx saved as ".ppt" (or the other way round) opens.
      if (FormatSniffer.isZip(bytes)) return PptxReader.read(bytes);
      if (FormatSniffer.isCfb(bytes)) return PptReader.read(bytes);
      throw FormatException(
        'This file is not a PowerPoint presentation (.${ext.toLowerCase()})',
      );
    });
  }

  bool canExtract(DocumentModel d) =>
      !unsupportedText.contains(d.ext) && d.kind != DocKind.other;

  Future<DocumentText?> cached(DocumentModel d) async {
    final j = await _s.readJson(_s.textCache, d.id);
    return j == null ? null : DocumentText.fromJson(j);
  }

  Future<void> cache(DocumentModel d, DocumentText t) =>
      _s.writeJson(_s.textCache, d.id, t.toJson());

  /// Returns text. For PDFs without a text layer returns an empty DocumentText
  /// (caller can then offer OCR). Images are OCR'd on device.
  Future<DocumentText> extract(DocumentModel d, {String? password}) async {
    final c = await cached(d);
    if (c != null && !c.isEmpty) return c;
    if (unsupportedText.contains(d.ext)) {
      throw UnsupportedFormatException(
        'Legacy .${d.ext} files can\'t be read on device. Open it in another app, or save it as .${d.ext}x.',
      );
    }
    final path = d.path;
    final DocumentText t = switch (d.kind) {
      DocKind.pdf => DocumentText(
        await _pdf.extractPages(path, password: password),
      ),
      DocKind.image => DocumentText([
        await _ocr.recognizeFile(path),
      ], fromOcr: true),
      _ => DocumentText(await Isolate.run(() => _parseSync(path, d.ext))),
    };
    if (!t.isEmpty) await cache(d, t);
    return t;
  }

  /// Runs OCR over a scanned PDF and caches the result.
  Future<DocumentText> ocrPdf(
    DocumentModel d,
    int pageCount, {
    void Function(int, int)? onProgress,
  }) async {
    final pages = await _ocr.recognizePdf(
      d.path,
      pageCount,
      onProgress: onProgress,
    );
    final t = DocumentText(pages, fromOcr: true);
    await cache(d, t);
    return t;
  }

  // ------------------------------------------------------------ pure parsers
  /// Text sections of a non-PDF, non-image file (what [extract] runs in a
  /// background isolate); public for tests.
  static List<String> parseFile(String path, String ext) =>
      _parseSync(path, ext);

  static List<String> _parseSync(String path, String ext) {
    final bytes = File(path).readAsBytesSync();
    ext = ext.toLowerCase();
    // Office containers are read by what they are, not what they are
    // called: a .docx named ".doc", an .xlsx named ".xls", and so on.
    if (FormatSniffer.isZip(bytes) || FormatSniffer.isCfb(bytes)) {
      final real = FormatSniffer.detect(bytes, hint: ext);
      if (real != null && real != ext) {
        ext = real;
      }
    }
    switch (ext) {
      case 'txt':
      case 'md':
      case 'json':
      case 'xml':
        // UTF-16 (Windows Notepad "Unicode") and ANSI files decoded too.
        return _rebalance([TextDecode.decode(bytes)]);
      case 'csv':
        final src = TextDecode.decode(bytes).replaceAll('\r\n', '\n');
        try {
          final rows = Csv().decode(src);
          return _rebalance([rows.map((r) => r.join('\t')).join('\n')]);
        } catch (_) {
          return _rebalance([src]); // malformed CSV: its text as is
        }
      case 'rtf':
        return _rebalance([TextDecode.rtfToText(latin1.decode(bytes))]);
      case 'html':
      case 'htm':
        return _rebalance([TextDecode.htmlToText(TextDecode.decode(bytes))]);
      case 'docx':
        return _docx(bytes);
      case 'doc':
        try {
          return _rebalance(DocReader.read(bytes));
        } on FormatException catch (e) {
          throw UnsupportedFormatException(
            '${e.message}. Open it in another app to see it.',
          );
        }
      case 'pptx':
        return _pptx(bytes);
      case 'xlsx':
        try {
          return SpreadsheetReader.read(bytes, 'xlsx').toSections();
        } catch (_) {
          return _xlsx(bytes);
        }
      case 'xls':
        return SpreadsheetReader.read(bytes, 'xls').toSections();
      case 'ppt':
        return PptReader.read(bytes).toSections();
      case 'odt':
      case 'ods':
      case 'odp':
        return _odf(bytes, ext);
      case 'epub':
        return _epub(bytes);
    }
    throw UnsupportedFormatException(
      '.$ext is not supported for text extraction.',
    );
  }

  static List<String> _docx(List<int> bytes) {
    final arc = OfficeArchive.decode(bytes);
    final f = arc.findFile('word/document.xml');
    if (f == null) return [''];
    final xml = XmlDocument.parse(
      utf8.decode(f.content as List<int>, allowMalformed: true),
    );
    final sections = <String>[];
    var buf = StringBuffer();
    // By local name: some writers use a prefix other than "w:". Paragraphs
    // nested in text boxes are read on their own, not twice.
    final paras = xml.descendants.whereType<XmlElement>().where(
      (e) =>
          e.localName == 'p' &&
          !e.ancestors.whereType<XmlElement>().any((a) => a.localName == 'p'),
    );
    for (final para in paras) {
      final line = StringBuffer();
      for (final n in para.descendants.whereType<XmlElement>()) {
        switch (n.localName) {
          case 't':
            if (n.parentElement?.localName == 'r') line.write(n.innerText);
          case 'tab':
            if (n.parentElement?.localName == 'r') line.write('\t');
          case 'br':
          case 'cr':
            if (n.getAttribute('type', namespaceUri: '*') == 'page' ||
                n.getAttribute('w:type') == 'page') {
              buf.writeln(line);
              line.clear();
              sections.add(buf.toString().trim());
              buf = StringBuffer();
            } else {
              line.write('\n');
            }
        }
      }
      buf.writeln(line);
    }
    sections.add(buf.toString().trim());
    return _rebalance(sections.where((s) => s.isNotEmpty).toList());
  }

  static List<String> _pptx(List<int> bytes) {
    final arc = OfficeArchive.decode(bytes);
    final slides =
        arc.files
            .where(
              (f) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(f.name),
            )
            .toList()
          ..sort((a, b) => _num(a.name).compareTo(_num(b.name)));
    return slides.map((s) {
      final xml = XmlDocument.parse(utf8.decode(s.content as List<int>));
      return xml
          .findAllElements('a:p')
          .map((p) => p.findAllElements('a:t').map((t) => t.innerText).join())
          .where((l) => l.trim().isNotEmpty)
          .join('\n');
    }).toList();
  }

  /// Minimal XLSX reader: shared strings + inline values, one section per sheet.
  static List<String> _xlsx(List<int> bytes) {
    final arc = OfficeArchive.decode(bytes);
    String read(String n) => utf8.decode(arc.findFile(n)!.content as List<int>);
    final shared = <String>[];
    if (arc.findFile('xl/sharedStrings.xml') != null) {
      for (final si in XmlDocument.parse(
        read('xl/sharedStrings.xml'),
      ).findAllElements('si')) {
        shared.add(si.findAllElements('t').map((t) => t.innerText).join());
      }
    }
    // sheet names in workbook order
    final names = <String>[];
    if (arc.findFile('xl/workbook.xml') != null) {
      names.addAll(
        XmlDocument.parse(
          read('xl/workbook.xml'),
        ).findAllElements('sheet').map((e) => e.getAttribute('name') ?? ''),
      );
    }
    final sheets =
        arc.files
            .where(
              (f) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(f.name),
            )
            .toList()
          ..sort((a, b) => _num(a.name).compareTo(_num(b.name)));
    final out = <String>[];
    for (var i = 0; i < sheets.length; i++) {
      final xml = XmlDocument.parse(
        utf8.decode(sheets[i].content as List<int>),
      );
      final rows = <String>[];
      for (final row in xml.findAllElements('row')) {
        final cells =
            row
                .findElements('c')
                .map((c) {
                  final t = c.getAttribute('t');
                  final v = c.getElement('v')?.innerText ?? '';
                  if (t == 's') {
                    return shared.elementAtOrNull(int.tryParse(v) ?? -1) ?? '';
                  }
                  if (t == 'inlineStr') {
                    return c
                        .findAllElements('t')
                        .map((e) => e.innerText)
                        .join();
                  }
                  return v;
                })
                .join('\t')
                .trimRight();
        if (cells.isNotEmpty) rows.add(cells);
      }
      final name = i < names.length ? names[i] : 'Sheet ${i + 1}';
      out.add('Sheet: $name\n${rows.join('\n')}');
    }
    return out.isEmpty ? [''] : out;
  }

  static List<String> _odf(List<int> bytes, String ext) {
    final arc = OfficeArchive.decode(bytes);
    final f = arc.findFile('content.xml');
    if (f == null) return [''];
    final xml = XmlDocument.parse(utf8.decode(f.content as List<int>));
    if (ext == 'odp') {
      return xml
          .findAllElements('draw:page')
          .map(
            (pg) =>
                pg.findAllElements('text:p').map((t) => t.innerText).join('\n'),
          )
          .toList();
    }
    if (ext == 'ods') {
      return xml.findAllElements('table:table').map((t) {
        final rows = t
            .findAllElements('table:table-row')
            .map(
              (r) =>
                  r
                      .findAllElements('table:table-cell')
                      .map((c) => c.innerText)
                      .join('\t')
                      .trimRight(),
            )
            .where((l) => l.isNotEmpty);
        return 'Sheet: ${t.getAttribute('table:name') ?? ''}\n${rows.join('\n')}';
      }).toList();
    }
    final text = xml
        .findAllElements('office:text')
        .expand((b) => b.childElements)
        .map((e) => e.innerText)
        .where((l) => l.trim().isNotEmpty)
        .join('\n\n');
    return _rebalance([text]);
  }

  static List<String> _epub(List<int> bytes) {
    final arc = OfficeArchive.decode(bytes);
    List<String> order = [];
    try {
      final container = XmlDocument.parse(
        utf8.decode(
          arc.findFile('META-INF/container.xml')!.content as List<int>,
        ),
      );
      final opfPath =
          container
              .findAllElements('rootfile')
              .first
              .getAttribute('full-path')!;
      final base =
          opfPath.contains('/')
              ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
              : '';
      final opf = XmlDocument.parse(
        utf8.decode(arc.findFile(opfPath)!.content as List<int>),
      );
      final manifest = {
        for (final i in opf.findAllElements('item'))
          i.getAttribute('id'): i.getAttribute('href'),
      };
      order =
          opf
              .findAllElements('itemref')
              .map((r) => manifest[r.getAttribute('idref')])
              .whereType<String>()
              .map((h) => Uri.decodeFull('$base$h'))
              .toList();
    } catch (_) {
      order =
          arc.files
              .where((f) => f.name.endsWith('html'))
              .map((f) => f.name)
              .toList()
            ..sort();
    }
    return order
        .map((n) => arc.findFile(n))
        .whereType<ArchiveFile>()
        .map(
          (f) =>
              TextDecode.htmlToText(TextDecode.decode(f.content as List<int>)),
        )
        .where((t) => t.trim().isNotEmpty)
        .toList();
  }

  /// Splits very long single sections into ~3k-char "pages" so citations stay useful.
  static List<String> _rebalance(List<String> sections) {
    final out = <String>[];
    for (final s in sections) {
      if (s.length <= 4000) {
        out.add(s);
        continue;
      }
      final paras = s.split('\n');
      var buf = StringBuffer();
      for (final p in paras) {
        if (buf.length + p.length > 3000 && buf.isNotEmpty) {
          out.add(buf.toString().trim());
          buf = StringBuffer();
        }
        buf.writeln(p);
      }
      if (buf.isNotEmpty) out.add(buf.toString().trim());
    }
    return out.isEmpty ? [''] : out;
  }

  static int _num(String s) =>
      int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(s)?.group(1) ?? '') ?? 0;
}
