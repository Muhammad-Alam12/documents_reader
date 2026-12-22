import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:get/get.dart';

import '../data/models/document_model.dart';
import 'file_manager_service.dart';
import 'pdf_tools_service.dart';
import 'ads_service.dart';
import '../core/config/ads_config.dart';

enum ExportFormat { txt, pdf, docx }

/// Saves text results (OCR, translation, summary) as new documents in the library.
class ExportService extends GetxService {
  final _files = Get.find<FileManagerService>();
  final _tools = Get.find<PdfToolsService>();

  Future<DocumentModel> exportText(
    String text,
    String baseName,
    ExportFormat f, {
    String? title,
  }) async {
    final name = '${_safe(baseName)}.${f.name}';
    final Uint8List bytes = switch (f) {
      ExportFormat.txt => Uint8List.fromList(utf8.encode(text)),
      ExportFormat.pdf => await _pdf(text, title),
      ExportFormat.docx => _docx(text, title: title),
    };
    final doc = await _files.addBytes(bytes, name);
    AdsService.maybe?.interstitialAfter(AdPlacement.interstitialExport);
    return doc;
  }

  static final _arabic = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]',
  );
  static final _hebrew = RegExp(r'[\u0590-\u05FF]');
  static final _devanagari = RegExp(r'[\u0900-\u097F]');

  /// Picks a bundled Noto font that covers the text's script.
  Future<Uint8List> _pdf(String text, String? title) async {
    final sample =
        '${title ?? ''} ${text.length > 4000 ? text.substring(0, 4000) : text}';
    final rtl = _arabic.hasMatch(sample) || _hebrew.hasMatch(sample);
    final font =
        _arabic.hasMatch(sample)
            ? 'assets/fonts/NotoNaskhArabic-Regular.ttf'
            : _devanagari.hasMatch(sample)
            ? 'assets/fonts/NotoSansDevanagari-Regular.ttf'
            : 'assets/fonts/NotoSans-Regular.ttf';
    Uint8List? bytes;
    try {
      bytes = (await rootBundle.load(font)).buffer.asUint8List();
    } on FlutterError catch (e) {
      // Missing asset: fall back to the PDF's built-in Latin font.
      debugPrint('Export font $font unavailable: $e');
    }
    return _tools.textToPdf(text, title: title, fontBytes: bytes, rtl: rtl);
  }

  /// The bundled Noto font that covers [sample]'s script (Latin, Arabic /
  /// Urdu, Devanagari), for generated PDFs; null when it can't be loaded.
  Future<Uint8List?> fontFor(String sample) async {
    if (sample.length > 4000) sample = sample.substring(0, 4000);
    final font =
        _arabic.hasMatch(sample)
            ? 'assets/fonts/NotoNaskhArabic-Regular.ttf'
            : _devanagari.hasMatch(sample)
            ? 'assets/fonts/NotoSansDevanagari-Regular.ttf'
            : 'assets/fonts/NotoSans-Regular.ttf';
    try {
      return (await rootBundle.load(font)).buffer.asUint8List();
    } on FlutterError catch (e) {
      debugPrint('Font $font unavailable: $e');
      return null;
    }
  }

  String _safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

  /// Minimal valid .docx (Office Open XML) written from scratch.
  Uint8List _docx(String text, {String? title}) {
    String esc(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s);
    final paras = StringBuffer();
    if (title != null) {
      paras.write(
        '<w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr><w:r><w:rPr><w:b/><w:sz w:val="32"/></w:rPr>'
        '<w:t xml:space="preserve">${esc(title)}</w:t></w:r></w:p>',
      );
    }
    for (final line in text.split('\n')) {
      paras.write(
        '<w:p><w:r><w:t xml:space="preserve">${esc(line)}</w:t></w:r></w:p>',
      );
    }
    final files = {
      '[Content_Types].xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
      '_rels/.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
      'word/document.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
          '<w:body>$paras<w:sectPr/></w:body></w:document>',
    };
    final arc = Archive();
    files.forEach((name, content) {
      final data = utf8.encode(content);
      arc.addFile(ArchiveFile(name, data.length, data));
    });
    return Uint8List.fromList(ZipEncoder().encode(arc));
  }
}
