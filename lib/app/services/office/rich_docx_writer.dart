import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../convert/rich/rich_model.dart';
import 'word_heading_styles.dart';

/// Writes an [RDoc] as a real Word document: Heading 1-6 styles for
/// headings (so Word's navigation pane and table of contents see them),
/// runs with fonts, sizes, bold / italic / underline / strikethrough,
/// colours, highlight, super/subscript and links; paragraph alignment,
/// indents, spacing, shading and borders; real Word bullet and numbered
/// lists; tables with column widths, borders, fills and merged cells;
/// pictures; page size, margins and a page-number footer. Pure Dart.
class RichDocxWriter {
  RichDocxWriter._();

  static String _esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static final _rtl = RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

  static String _hex(int c) =>
      c.toRadixString(16).padLeft(6, '0').toUpperCase();
  static int _tw(double pt) => (pt * 20).round();

  static Uint8List build(RDoc doc) => _Writer(doc).build();

  static const _highlights = {
    'yellow': 0xFFFF00,
    'green': 0x00FF00,
    'cyan': 0x00FFFF,
    'magenta': 0xFF00FF,
    'lightGray': 0xC0C0C0,
  };

  static String? highlightName(int c) {
    for (final e in _highlights.entries) {
      if (e.value == c) return e.key;
    }
    return null;
  }
}

class _Writer {
  _Writer(this.doc);
  final RDoc doc;
  final _media = <String, Uint8List>{};
  final _links = <String, String>{}; // url -> rId
  final _nums = <String>[]; // num definitions (bullet or decimal)
  var _relId = 10;
  var _img = 0;
  String? _listKind; // current list (for numbering restarts)
  int _listNum = 0;

  String _rel() => 'rId${_relId++}';

  /// v1.0.17: the heading paragraph being written (its runs say every
  /// property, so the heading style never changes their look), and the
  /// looks and spacing of the document's headings by level, from which
  /// the Heading styles are made.
  int _inHeading = 0;
  final _headRuns = <int, List<((String?, double, bool, bool, int?), int)>>{};
  final _headParas = <int, List<RPara>>{};
  final _fonts = <String>{};

  Uint8List build() {
    final body = StringBuffer();
    for (var si = 0; si < doc.sections.length; si++) {
      final s = doc.sections[si];
      for (final b in s.blocks) {
        body.write(_block(b));
      }
      final sect = _sectPr(s);
      if (si < doc.sections.length - 1) {
        body.write('<w:p><w:pPr>$sect</w:pPr></w:p>');
      } else {
        body.write(sect);
      }
    }
    if (doc.sections.isEmpty) body.write(_sectPr(const RSection()));
    final rels = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>'
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>'
      '<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>',
    );
    _media.forEach((name, _) {
      rels.write(
        '<Relationship Id="${_mediaIds[name]}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/$name"/>',
      );
    });
    _links.forEach((url, id) {
      rels.write(
        '<Relationship Id="$id" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="${RichDocxWriter._esc(url)}" TargetMode="External"/>',
      );
    });
    rels.write(WordHeadingStyles.fontTableRel);
    rels.write('</Relationships>');
    const ns =
        'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"';
    final files = <String, List<int>>{
      '[Content_Types].xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="png" ContentType="image/png"/>'
        '<Default Extension="jpeg" ContentType="image/jpeg"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
        '<Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>'
        '${WordHeadingStyles.fontTableType}'
        '<Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>'
        '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
        '</Types>',
      ),
      '_rels/.rels': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
        '</Relationships>',
      ),
      'docProps/core.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>${RichDocxWriter._esc(doc.title)}</dc:title>'
        '<dc:creator>DocuAI</dc:creator></cp:coreProperties>',
      ),
      'word/document.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document $ns><w:body>$body</w:body></w:document>',
      ),
      'word/_rels/document.xml.rels': utf8.encode(rels.toString()),
      'word/styles.xml': utf8.encode(_styles()),
      'word/fontTable.xml': utf8.encode(WordHeadingStyles.fontTable(_fonts)),
      'word/numbering.xml': utf8.encode(_numbering()),
      'word/settings.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:defaultTabStop w:val="720"/></w:settings>',
      ),
      'word/footer1.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:rPr><w:color w:val="808080"/><w:sz w:val="18"/></w:rPr>'
        '<w:fldChar w:fldCharType="begin"/></w:r><w:r><w:rPr><w:color w:val="808080"/><w:sz w:val="18"/></w:rPr><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r>'
        '<w:r><w:rPr><w:color w:val="808080"/><w:sz w:val="18"/></w:rPr><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:rPr><w:color w:val="808080"/><w:sz w:val="18"/></w:rPr><w:t>1</w:t></w:r>'
        '<w:r><w:rPr><w:color w:val="808080"/><w:sz w:val="18"/></w:rPr><w:fldChar w:fldCharType="end"/></w:r></w:p></w:ftr>',
      ),
    };
    _media.forEach((name, bytes) => files['word/media/$name'] = bytes);
    final arc = Archive();
    files.forEach(
      (name, data) => arc.addFile(ArchiveFile(name, data.length, data)),
    );
    return Uint8List.fromList(ZipEncoder().encode(arc));
  }

  final _mediaIds = <String, String>{};

  String _sectPr(RSection s) {
    final w = RichDocxWriter._tw(s.pageWidth),
        h = RichDocxWriter._tw(s.pageHeight);
    return '<w:sectPr><w:footerReference w:type="default" r:id="rId3"/>'
        '<w:pgSz w:w="$w" w:h="$h"${w > h ? ' w:orient="landscape"' : ''}/>'
        '<w:pgMar w:top="${RichDocxWriter._tw(s.marginTop)}" w:right="${RichDocxWriter._tw(s.marginRight)}" '
        'w:bottom="${RichDocxWriter._tw(s.marginBottom)}" w:left="${RichDocxWriter._tw(s.marginLeft)}" '
        'w:header="${RichDocxWriter._tw(s.headerDistance)}" w:footer="${RichDocxWriter._tw(s.footerDistance)}" w:gutter="0"/>'
        '</w:sectPr>';
  }

  String _block(RBlock b) {
    switch (b) {
      case RPageBreak br:
        _listKind = null;
        return '<w:p><w:r><w:br w:type="${br.column ? 'column' : 'page'}"/></w:r></w:p>';
      case RPara p:
        return _para(p);
      case RTable t:
        _listKind = null;
        return _table(t);
    }
  }

  String _border(String side, RBorder? b) {
    if (b == null) return '';
    if (b.width <= 0) return '<w:$side w:val="nil"/>';
    final style = switch (b.style) {
      'double' => 'double',
      'dashed' => 'dashed',
      'dotted' => 'dotted',
      _ => 'single',
    };
    return '<w:$side w:val="$style" w:sz="${(b.width * 8).round().clamp(2, 96)}" w:space="${b.space.round()}" w:color="${RichDocxWriter._hex(b.color)}"/>';
  }

  String _para(RPara p) {
    // Children in the schema's order (Word refuses others).
    final head = StringBuffer();
    if (p.heading > 0 && p.heading <= 6)
      head.write('<w:pStyle w:val="Heading${p.heading}"/>');
    if (p.keepNext) head.write('<w:keepNext/>');
    if (p.pageBreakBefore) head.write('<w:pageBreakBefore/>');
    // Lists: real Word numbering (a new list restarts at its start).
    if (p.label != null && p.label!.trim().isNotEmpty) {
      final numbered = RegExp(r'^\d+[.)]$').hasMatch(p.label!.trim());
      final kind = numbered ? 'decimal' : 'bullet';
      if (_listKind != kind) {
        _listKind = kind;
        _nums.add(kind);
        _listNum = _nums.length;
      }
      final level = ((p.indentLeft - 22) / 18).round().clamp(0, 8);
      head.write(
        '<w:numPr><w:ilvl w:val="$level"/><w:numId w:val="$_listNum"/></w:numPr>',
      );
    } else if (p.heading > 0 || p.runs.isNotEmpty) {
      _listKind = null;
    }
    if (!p.borders.isEmpty) {
      head.write(
        '<w:pBdr>${_border('top', p.borders.top)}${_border('left', p.borders.left)}'
        '${_border('bottom', p.borders.bottom)}${_border('right', p.borders.right)}</w:pBdr>',
      );
    }
    if (p.shading != null) {
      head.write(
        '<w:shd w:val="clear" w:color="auto" w:fill="${RichDocxWriter._hex(p.shading!)}"/>',
      );
    }
    if (p.tabs.isNotEmpty) {
      head.write('<w:tabs>');
      for (final t in p.tabs) {
        head.write(
          '<w:tab w:val="${t.align}" w:pos="${RichDocxWriter._tw(t.pos)}"'
          '${t.leader != 'none' ? ' w:leader="${t.leader}"' : ''}/>',
        );
      }
      head.write('</w:tabs>');
    }
    final rtl = p.rtl || RichDocxWriter._rtl.hasMatch(p.text);
    if (rtl) head.write('<w:bidi/>');
    final line = switch (p.lineRule) {
      'exact' => ' w:line="${RichDocxWriter._tw(p.line)}" w:lineRule="exact"',
      'atLeast' =>
        ' w:line="${RichDocxWriter._tw(p.line)}" w:lineRule="atLeast"',
      _ => ' w:line="${(p.line * 240).round()}" w:lineRule="auto"',
    };
    head.write(
      '<w:spacing w:before="${RichDocxWriter._tw(p.spaceBefore)}" w:after="${RichDocxWriter._tw(p.spaceAfter)}"$line/>',
    );
    if (p.label == null &&
        (p.indentLeft != 0 || p.indentRight != 0 || p.firstLine != 0)) {
      head.write(
        '<w:ind w:left="${RichDocxWriter._tw(p.indentLeft)}" w:right="${RichDocxWriter._tw(p.indentRight)}"'
        '${p.firstLine < 0 ? ' w:hanging="${RichDocxWriter._tw(-p.firstLine)}"' : ' w:firstLine="${RichDocxWriter._tw(p.firstLine)}"'}/>',
      );
    }
    final jc = switch (p.align) {
      'center' => 'center',
      'right' => rtl ? 'left' : 'right',
      'both' => 'both',
      _ => rtl ? 'right' : null,
    };
    if (jc != null) head.write('<w:jc w:val="$jc"/>');
    final runs = StringBuffer();
    final level = p.heading > 0 && p.heading <= 6 ? p.heading : 0;
    if (level > 0) {
      (_headParas[level] ??= []).add(p);
      final looks = _headRuns[level] ??= [];
      for (final r in p.runs) {
        final t = r.text.trim();
        if (r.image != null || r.field != null || t.isEmpty || r.style.hidden)
          continue;
        final s = r.style;
        looks.add((
          (s.font ?? p.markStyle.font, s.size, s.bold, s.italic, s.color),
          t.length,
        ));
      }
    }
    _inHeading = level;
    for (final r in p.runs) {
      runs.write(_run(r));
    }
    _inHeading = 0;
    return '<w:p><w:pPr>$head<w:rPr>${_rPr(p.markStyle, p.heading > 0)}</w:rPr></w:pPr>$runs</w:p>';
  }

  String _rPr(RStyle s, bool heading, {bool explicit = false}) {
    final b = StringBuffer();
    if (s.font != null && !heading) {
      _fonts.add(s.font!);
      final f = RichDocxWriter._esc(s.font!);
      b.write(
        '<w:rFonts w:ascii="$f" w:hAnsi="$f" w:cs="$f" w:eastAsia="$f"/>',
      );
    }
    if (s.bold) {
      b.write('<w:b/><w:bCs/>');
    } else if (explicit) {
      b.write('<w:b w:val="0"/><w:bCs w:val="0"/>');
    }
    if (s.italic) {
      b.write('<w:i/><w:iCs/>');
    } else if (explicit) {
      b.write('<w:i w:val="0"/><w:iCs w:val="0"/>');
    }
    if (s.caps) b.write('<w:caps/>');
    if (s.smallCaps) b.write('<w:smallCaps/>');
    if (s.strike) b.write('<w:strike/>');
    if (s.hidden) b.write('<w:vanish/>');
    if (s.color != null) {
      b.write('<w:color w:val="${RichDocxWriter._hex(s.color!)}"/>');
    } else if (explicit) {
      b.write('<w:color w:val="auto"/>');
    }
    if (s.spacing != 0)
      b.write('<w:spacing w:val="${RichDocxWriter._tw(s.spacing)}"/>');
    if (!heading) {
      final hs = (s.size * 2).round();
      b.write('<w:sz w:val="$hs"/><w:szCs w:val="$hs"/>');
    }
    final hlName =
        s.highlight == null ? null : RichDocxWriter.highlightName(s.highlight!);
    if (hlName != null) b.write('<w:highlight w:val="$hlName"/>');
    if (s.doubleUnderline) {
      b.write('<w:u w:val="double"/>');
    } else if (s.underline) {
      b.write('<w:u w:val="single"/>');
    }
    if (s.highlight != null && hlName == null) {
      b.write(
        '<w:shd w:val="clear" w:color="auto" w:fill="${RichDocxWriter._hex(s.highlight!)}"/>',
      );
    }
    if (s.vertAlign != 0) {
      b.write(
        '<w:vertAlign w:val="${s.vertAlign > 0 ? 'superscript' : 'subscript'}"/>',
      );
    }
    return b.toString();
  }

  String _run(RRun r) {
    final pr =
        '<w:rPr>${_rPr(r.style, false, explicit: _inHeading > 0)}</w:rPr>';
    String body;
    if (r.image != null) {
      body = '<w:r>$pr${_drawing(r.image!)}</w:r>';
    } else if (r.field != null) {
      final instr = r.field == RField.page ? 'PAGE' : 'NUMPAGES';
      body =
          '<w:r>$pr<w:fldChar w:fldCharType="begin"/></w:r><w:r>$pr<w:instrText xml:space="preserve"> $instr </w:instrText></w:r>'
          '<w:r>$pr<w:fldChar w:fldCharType="separate"/></w:r><w:r>$pr<w:t>1</w:t></w:r><w:r>$pr<w:fldChar w:fldCharType="end"/></w:r>';
    } else {
      final b = StringBuffer('<w:r>$pr');
      final lines = r.text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (i > 0) b.write('<w:br/>');
        final parts = lines[i].split('\t');
        for (var j = 0; j < parts.length; j++) {
          if (j > 0) b.write('<w:tab/>');
          if (parts[j].isNotEmpty)
            b.write(
              '<w:t xml:space="preserve">${RichDocxWriter._esc(parts[j])}</w:t>',
            );
        }
      }
      b.write('</w:r>');
      body = b.toString();
    }
    final link = r.style.link;
    if (link != null &&
        (link.startsWith('http') || link.startsWith('mailto:'))) {
      final id = _links.putIfAbsent(link, _rel);
      return '<w:hyperlink r:id="$id">$body</w:hyperlink>';
    }
    return body;
  }

  String _drawing(RImage im) {
    final b = im.bytes;
    final png = b.length > 4 && b[0] == 0x89;
    final jpg = b.length > 3 && b[0] == 0xFF && b[1] == 0xD8;
    if (!png && !jpg) return '';
    _img++;
    final name = 'image$_img.${png ? 'png' : 'jpeg'}';
    _media[name] = b;
    final id = _rel();
    _mediaIds[name] = id;
    final cx = (im.width * 12700).round(), cy = (im.height * 12700).round();
    return '<w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$cx" cy="$cy"/>'
        '<wp:docPr id="$_img" name="Picture $_img" descr="${RichDocxWriter._esc(im.alt)}"/>'
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic><pic:nvPicPr><pic:cNvPr id="$_img" name="$name"/><pic:cNvPicPr/></pic:nvPicPr>'
        '<pic:blipFill><a:blip r:embed="$id"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
        '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
        '</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>';
  }

  String _table(RTable t) {
    final cols = t.rows.fold<int>(
      0,
      (m, r) =>
          r.cells.fold<int>(0, (a, c) => a + c.span) > m
              ? r.cells.fold<int>(0, (a, c) => a + c.span)
              : m,
    );
    var grid = t.grid.where((g) => g > 0).toList();
    if (grid.length != cols) {
      final total = t.width ?? 450.0;
      grid = List.filled(cols, total / (cols == 0 ? 1 : cols));
    }
    final b = StringBuffer(
      '<w:tbl><w:tblPr><w:tblW w:w="${t.widthPct != null ? (t.widthPct! * 5000).round() : 0}" w:type="${t.widthPct != null ? 'pct' : 'auto'}"/>',
    );
    if (t.align != 'left') b.write('<w:jc w:val="${t.align}"/>');
    if (!t.borders.isEmpty) {
      b.write(
        '<w:tblBorders>${_border('top', t.borders.top)}${_border('left', t.borders.left)}${_border('bottom', t.borders.bottom)}'
        '${_border('right', t.borders.right)}${_border('insideH', t.borders.insideH)}${_border('insideV', t.borders.insideV)}</w:tblBorders>',
      );
    }
    b.write('<w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>');
    for (final g in grid) {
      b.write('<w:gridCol w:w="${RichDocxWriter._tw(g)}"/>');
    }
    b.write('</w:tblGrid>');
    for (final r in t.rows) {
      b.write(
        '<w:tr><w:trPr>${r.header ? '<w:tblHeader/>' : ''}${r.height > 0 ? '<w:trHeight w:val="${RichDocxWriter._tw(r.height)}"/>' : ''}</w:trPr>',
      );
      var col = 0;
      for (final c in r.cells) {
        var w = 0.0;
        for (var k = col; k < col + c.span && k < grid.length; k++) {
          w += grid[k];
        }
        col += c.span;
        b.write(
          '<w:tc><w:tcPr><w:tcW w:w="${RichDocxWriter._tw(w)}" w:type="dxa"/>',
        );
        if (c.span > 1) b.write('<w:gridSpan w:val="${c.span}"/>');
        if (c.vMerge != null)
          b.write(
            '<w:vMerge${c.vMerge == 'restart' ? ' w:val="restart"' : ''}/>',
          );
        if (!c.borders.isEmpty) {
          b.write(
            '<w:tcBorders>${_border('top', c.borders.top)}${_border('left', c.borders.left)}'
            '${_border('bottom', c.borders.bottom)}${_border('right', c.borders.right)}</w:tcBorders>',
          );
        }
        if (c.fill != null)
          b.write(
            '<w:shd w:val="clear" w:color="auto" w:fill="${RichDocxWriter._hex(c.fill!)}"/>',
          );
        if (c.vAlign != 'top') b.write('<w:vAlign w:val="${c.vAlign}"/>');
        b.write('</w:tcPr>');
        final saved = _listKind;
        if (c.blocks.isEmpty) {
          b.write('<w:p/>');
        } else {
          for (final x in c.blocks) {
            b.write(_block(x));
          }
          if (c.blocks.last is RTable) b.write('<w:p/>');
        }
        _listKind = saved;
        b.write('</w:tc>');
      }
      b.write('</w:tr>');
    }
    b.write('</w:tbl>');
    return b.toString();
  }

  String _styles() {
    String heading(
      int n,
      double size, {
      bool italic = false,
      int color = 0x1F3864,
      String font = 'Calibri Light',
    }) =>
        '<w:style w:type="paragraph" w:styleId="Heading$n"><w:name w:val="heading $n"/><w:basedOn w:val="Normal"/>'
        '<w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:keepNext/><w:keepLines/>'
        '<w:spacing w:before="${n <= 2 ? 240 : 160}" w:after="80"/><w:outlineLvl w:val="${n - 1}"/></w:pPr>'
        '<w:rPr><w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/>${n >= 3 ? '<w:b/>' : ''}${italic ? '<w:i/>' : ''}'
        '<w:color w:val="${RichDocxWriter._hex(color)}"/><w:sz w:val="${(size * 2).round()}"/><w:szCs w:val="${(size * 2).round()}"/></w:rPr></w:style>';
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri" w:eastAsia="Calibri"/>'
        '<w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US"/></w:rPr></w:rPrDefault>'
        '<w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>'
        '${_own(1) ?? heading(1, 20, color: 0x1F3864)}${_own(2) ?? heading(2, 16, color: 0x2F5496)}${_own(3) ?? heading(3, 13.5, font: 'Calibri')}'
        '${_own(4) ?? heading(4, 12, italic: true, color: 0x000000, font: 'Calibri')}${_own(5) ?? heading(5, 11, color: 0x000000, font: 'Calibri')}'
        '${_own(6) ?? heading(6, 10.5, italic: true, color: 0x000000, font: 'Calibri')}'
        '<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/>'
        '<w:pPr><w:ind w:left="720"/><w:contextualSpacing/></w:pPr></w:style>'
        '<w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr></w:style>'
        '<w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/>'
        '<w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/>'
        '<w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>'
        '</w:styles>';
  }

  /// Heading [level] shaped like the document's own headings of that level
  /// (v1.0.17), or null when it has none.
  String? _own(int level) {
    final look =
        WordHeadingStyles.dominant<(String?, double, bool, bool, int?)>(
          _headRuns[level] ?? const [],
        );
    final paras = _headParas[level] ?? const <RPara>[];
    if (look == null || paras.isEmpty) return null;
    final exact = [
      for (final p in paras)
        if (p.lineRule == 'exact' && p.line > 0) p.line,
    ];
    final auto = [
      for (final p in paras)
        if (p.lineRule == 'auto' && p.line > 0) p.line,
    ];
    return WordHeadingStyles.style(
      level,
      HeadingLook(
        font: look.$1,
        size: look.$2,
        bold: look.$3,
        italic: look.$4,
        color: look.$5,
        before: WordHeadingStyles.median([
          for (final p in paras) p.spaceBefore,
        ]),
        after: WordHeadingStyles.median([for (final p in paras) p.spaceAfter]),
        lineExact:
            exact.length * 2 > paras.length
                ? WordHeadingStyles.median(exact)
                : 0,
        lineAuto:
            auto.length * 2 > paras.length ? WordHeadingStyles.median(auto) : 0,
      ),
    );
  }

  String _numbering() {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">',
    );
    const bullets = ['•', '◦', '▪'];
    for (final kind in ['bullet', 'decimal']) {
      final id = kind == 'bullet' ? 0 : 1;
      b.write(
        '<w:abstractNum w:abstractNumId="$id"><w:multiLevelType w:val="hybridMultilevel"/>',
      );
      for (var l = 0; l < 9; l++) {
        final text = kind == 'bullet' ? bullets[l % 3] : '%${l + 1}.';
        final fmt =
            kind == 'bullet'
                ? 'bullet'
                : (l % 3 == 0
                    ? 'decimal'
                    : (l % 3 == 1 ? 'lowerLetter' : 'lowerRoman'));
        b.write(
          '<w:lvl w:ilvl="$l"><w:start w:val="1"/><w:numFmt w:val="$fmt"/><w:lvlText w:val="$text"/>'
          '<w:lvlJc w:val="left"/><w:pPr><w:ind w:left="${720 + l * 360}" w:hanging="360"/></w:pPr></w:lvl>',
        );
      }
      b.write('</w:abstractNum>');
    }
    for (var i = 0; i < _nums.length; i++) {
      final abs = _nums[i] == 'bullet' ? 0 : 1;
      b.write(
        '<w:num w:numId="${i + 1}"><w:abstractNumId w:val="$abs"/>'
        '<w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>',
      );
    }
    b.write('</w:numbering>');
    return b.toString();
  }
}
