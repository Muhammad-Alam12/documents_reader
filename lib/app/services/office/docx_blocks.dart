import 'dart:convert';

import 'package:xml/xml.dart';

import 'docx_writer.dart';
import 'office_zip.dart';

/// Reads a .docx body as blocks (paragraphs with heading level / bold,
/// tables, page breaks) for conversions that keep a little structure,
/// such as Word -> PDF. Pictures, fonts and colours are not kept.
class DocxBlocks {
  DocxBlocks._();

  static List<DocBlock> read(List<int> bytes) {
    final arc = OfficeArchive.decode(bytes);
    final f = arc.findFile('word/document.xml');
    if (f == null) throw const FormatException('This is not a Word document');
    final doc = XmlDocument.parse(
      utf8.decode(f.content as List<int>, allowMalformed: true),
    );
    final body = doc.findAllElements('body', namespaceUri: '*').firstOrNull;
    if (body == null) return const [];
    final out = <DocBlock>[];
    for (final e in body.childElements) {
      switch (e.localName) {
        case 'p':
          _para(e, out);
        case 'tbl':
          final rows = <List<String>>[];
          for (final tr in e.childElements.where((x) => x.localName == 'tr')) {
            rows.add([
              for (final tc in tr.childElements.where(
                (x) => x.localName == 'tc',
              ))
                tc.childElements
                    .where((x) => x.localName == 'p')
                    .map(_text)
                    .join('\n')
                    .trim(),
            ]);
          }
          if (rows.isNotEmpty) out.add(DocTable(rows, header: false));
        case 'sdt':
          // Content controls (tables of contents, cover pages).
          final content =
              e.childElements
                  .where((x) => x.localName == 'sdtContent')
                  .firstOrNull;
          for (final p in content?.childElements ?? const <XmlElement>[]) {
            if (p.localName == 'p') _para(p, out);
          }
      }
    }
    return out;
  }

  static void _para(XmlElement p, List<DocBlock> out) {
    var pageBreakBefore = false;
    var pageBreakAfter = false;
    for (final br in p.descendants.whereType<XmlElement>()) {
      if (br.localName == 'br' && _attr(br, 'type') == 'page') {
        if (_text(p).trim().isEmpty) {
          pageBreakBefore = true;
        } else {
          pageBreakAfter = true;
        }
      }
      if (br.localName == 'pageBreakBefore') pageBreakBefore = true;
    }
    if (pageBreakBefore && out.isNotEmpty && out.last is! DocPageBreak) {
      out.add(const DocPageBreak());
    }
    final text = _text(p);
    if (text.trim().isNotEmpty) {
      final style =
          p.descendants
              .whereType<XmlElement>()
              .where((e) => e.localName == 'pStyle')
              .map((e) => _attr(e, 'val') ?? '')
              .firstOrNull ??
          '';
      final s = style.toLowerCase().replaceAll(' ', '');
      final heading =
          s == 'title'
              ? 1
              : s.startsWith('heading')
              ? (int.tryParse(s.substring(7)) ?? 2).clamp(1, 3)
              : s == 'subtitle'
              ? 2
              : 0;
      final runs =
          p.childElements.where((e) => e.localName == 'r').where((r) {
            return r.childElements.any(
              (t) => t.localName == 't' && t.innerText.trim().isNotEmpty,
            );
          }).toList();
      final bold =
          runs.isNotEmpty &&
          runs.every(
            (r) => r.descendants.whereType<XmlElement>().any(
              (e) =>
                  e.localName == 'b' &&
                  _attr(e, 'val') != '0' &&
                  _attr(e, 'val') != 'false',
            ),
          );
      final numbered = p.descendants.whereType<XmlElement>().any(
        (e) => e.localName == 'numPr',
      );
      out.add(
        DocPara(numbered ? '•  $text' : text, heading: heading, bold: bold),
      );
    }
    if (pageBreakAfter) out.add(const DocPageBreak());
  }

  static String? _attr(XmlElement e, String local) =>
      e.attributes.where((a) => a.localName == local).firstOrNull?.value;

  static String _text(XmlElement p) {
    final b = StringBuffer();
    for (final n in p.descendants.whereType<XmlElement>()) {
      switch (n.localName) {
        case 't':
          b.write(n.innerText);
        case 'tab':
          if (n.parentElement?.localName == 'r') b.write('\t');
        case 'br':
          if (_attr(n, 'type') != 'page') b.write('\n');
        case 'cr':
          b.write('\n');
      }
    }
    return b.toString();
  }
}
