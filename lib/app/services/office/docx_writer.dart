import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// One block of a Word document for [DocxWriter].
sealed class DocBlock {
  const DocBlock();
}

/// A paragraph. [heading] 1-3 uses Word's built-in heading sizes; 0 is body
/// text. [lines] are kept as line breaks inside the paragraph.
class DocPara extends DocBlock {
  final String text;
  final int heading;
  final bool bold;
  const DocPara(this.text, {this.heading = 0, this.bold = false});
}

/// A table, row by row. The first row is bold when [header] is true.
class DocTable extends DocBlock {
  final List<List<String>> rows;
  final bool header;
  const DocTable(this.rows, {this.header = true});
}

/// Starts a new page.
class DocPageBreak extends DocBlock {
  const DocPageBreak();
}

/// Writes .docx (Office Open XML) files in pure Dart: paragraphs, headings,
/// bold, line breaks, page breaks and simple tables with borders.
class DocxWriter {
  DocxWriter._();

  static String _esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static final _rtl = RegExp(
    r'[\u0590-\u05FF\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]',
  );

  static String _runs(String text, {bool bold = false, int? size}) {
    final rPr = StringBuffer();
    if (bold) rPr.write('<w:b/>');
    if (size != null) rPr.write('<w:sz w:val="$size"/><w:szCs w:val="$size"/>');
    if (_rtl.hasMatch(text)) rPr.write('<w:rtl/>');
    final pr = rPr.isEmpty ? '' : '<w:rPr>$rPr</w:rPr>';
    final lines = text.split('\n');
    final b = StringBuffer('<w:r>$pr');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) b.write('<w:br/>');
      final parts = lines[i].split('\t');
      for (var j = 0; j < parts.length; j++) {
        if (j > 0) b.write('<w:tab/>');
        if (parts[j].isNotEmpty) {
          b.write('<w:t xml:space="preserve">${_esc(parts[j])}</w:t>');
        }
      }
    }
    b.write('</w:r>');
    return b.toString();
  }

  static String _para(DocPara p) {
    final size = switch (p.heading) {
      1 => 36,
      2 => 30,
      3 => 26,
      _ => null,
    };
    final pPr = StringBuffer();
    if (p.heading > 0) pPr.write('<w:pStyle w:val="Heading${p.heading}"/>');
    if (_rtl.hasMatch(p.text)) pPr.write('<w:bidi/><w:jc w:val="right"/>');
    final pr = pPr.isEmpty ? '' : '<w:pPr>$pPr</w:pPr>';
    return '<w:p>$pr${_runs(p.text, bold: p.bold || p.heading > 0, size: size)}</w:p>';
  }

  static String _table(DocTable t) {
    final cols = t.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    if (cols == 0) return '';
    final b = StringBuffer(
      '<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="5000" w:type="pct"/>'
      '<w:tblBorders>'
      '<w:top w:val="single" w:sz="4" w:space="0" w:color="999999"/>'
      '<w:left w:val="single" w:sz="4" w:space="0" w:color="999999"/>'
      '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="999999"/>'
      '<w:right w:val="single" w:sz="4" w:space="0" w:color="999999"/>'
      '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="999999"/>'
      '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="999999"/>'
      '</w:tblBorders></w:tblPr><w:tblGrid>',
    );
    for (var c = 0; c < cols; c++) {
      b.write('<w:gridCol/>');
    }
    b.write('</w:tblGrid>');
    for (var r = 0; r < t.rows.length; r++) {
      b.write('<w:tr>');
      for (var c = 0; c < cols; c++) {
        final v = c < t.rows[r].length ? t.rows[r][c] : '';
        b.write(
          '<w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/></w:tcPr>'
          '<w:p>${_runs(v, bold: t.header && r == 0)}</w:p></w:tc>',
        );
      }
      b.write('</w:tr>');
    }
    b.write('</w:tbl><w:p/>');
    return b.toString();
  }

  static Uint8List build(List<DocBlock> blocks, {String title = ''}) {
    final body = StringBuffer();
    for (final bl in blocks) {
      body.write(switch (bl) {
        DocPara p => _para(p),
        DocTable t => _table(t),
        DocPageBreak _ => '<w:p><w:r><w:br w:type="page"/></w:r></w:p>',
      });
    }
    final files = <String, String>{
      '[Content_Types].xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
          '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
          '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
          '</Types>',
      '_rels/.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
          '</Relationships>',
      'docProps/core.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>${_esc(title)}</dc:title><dc:creator>DocuAI</dc:creator>'
          '</cp:coreProperties>',
      'word/_rels/document.xml.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
          '</Relationships>',
      'word/styles.xml': _styles,
      'word/document.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
          '<w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="709" w:footer="709" w:gutter="0"/>'
          '</w:sectPr></w:body></w:document>',
    };
    final arc = Archive();
    files.forEach((name, content) {
      final data = utf8.encode(content);
      arc.addFile(ArchiveFile(name, data.length, data));
    });
    return Uint8List.fromList(ZipEncoder().encode(arc));
  }

  static const _styles =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Arial"/>'
      '<w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:keepNext/><w:spacing w:before="240" w:after="120"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="36"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:keepNext/><w:spacing w:before="200" w:after="100"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="30"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:keepNext/><w:outlineLvl w:val="2"/></w:pPr><w:rPr><w:b/><w:sz w:val="26"/></w:rPr></w:style>'
      '<w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/></w:style>'
      '</w:styles>';
}
