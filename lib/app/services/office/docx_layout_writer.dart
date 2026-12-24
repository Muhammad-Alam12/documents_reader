import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'word_heading_styles.dart';

/// A run of text with its look. [text] '\n' is a line break, '\t' a tab.
class LRun {
  final String text;
  final String font;

  /// Points.
  final double size;
  final bool bold;
  final bool italic;

  /// 0xRRGGBB, or null for automatic (black).
  final int? color;

  /// Hidden text (Word "Hidden" formatting): kept for search/copy without
  /// changing how the page looks.
  final bool hidden;
  final bool underline, strike;

  /// 0xRRGGBB behind the text (a highlighter mark), or null.
  final int? highlight;

  const LRun(
    this.text, {
    this.font = 'Calibri',
    this.size = 11,
    this.bold = false,
    this.italic = false,
    this.color,
    this.hidden = false,
    this.underline = false,
    this.strike = false,
    this.highlight,
  });

  bool sameLook(LRun o) =>
      font == o.font &&
      size == o.size &&
      bold == o.bold &&
      italic == o.italic &&
      color == o.color &&
      underline == o.underline &&
      strike == o.strike &&
      highlight == o.highlight;

  LRun withText(String t) => LRun(
    t,
    font: font,
    size: size,
    bold: bold,
    italic: italic,
    color: color,
    hidden: hidden,
    underline: underline,
    strike: strike,
    highlight: highlight,
  );

  static const lineBreak = LRun('\n');
}

sealed class LBlock {
  const LBlock();
}

/// A paragraph placed like the original: all distances in points.
class LPara extends LBlock {
  final List<LRun> runs;

  /// left, center, right, both (justified).
  final String align;
  final double indentLeft;
  final double indentRight;

  /// Positive: first-line indent; negative: hanging indent.
  final double firstLine;
  final double spaceBefore;

  /// Exact line pitch in points (0 = Word's automatic spacing).
  final double line;

  /// Custom left tab stops, in points from the left margin.
  final List<double> tabs;
  final bool rtl;

  /// Heading level (1-6) by font size, 0 for body text: the paragraph gets
  /// Word's Heading style (navigation pane, table of contents) while its
  /// runs keep their own look.
  final int heading;

  /// 'bullet' or 'decimal' for list items (a real Word list), with the
  /// first number of the list and the item's level.
  final String? listKind;
  final int listStart;
  final int listLevel;

  /// This item starts a new list (numbering restarts).
  final bool listRestart;

  const LPara(
    this.runs, {
    this.align = 'left',
    this.indentLeft = 0,
    this.indentRight = 0,
    this.firstLine = 0,
    this.spaceBefore = 0,
    this.line = 0,
    this.tabs = const [],
    this.rtl = false,
    this.heading = 0,
    this.listKind,
    this.listStart = 1,
    this.listLevel = 0,
    this.listRestart = false,
  });
}

/// A real Word table: [rows] -> cells -> runs, fixed column widths (pt).
class LTable extends LBlock {
  final List<double> colWidths;
  final List<List<List<LRun>>> rows;
  final double spaceBefore;
  final double indentLeft;
  final bool borders;

  /// Row heights in points (minimum), one per row; may be empty.
  final List<double> rowHeights;

  const LTable(
    this.colWidths,
    this.rows, {
    this.spaceBefore = 0,
    this.indentLeft = 0,
    this.borders = true,
    this.rowHeights = const [],
  });
}

/// A picture at an absolute position on its page (points from the page's
/// top-left corner).
/// Side-by-side text columns on part of a page (v1.0.20), written as a
/// continuous Word section with [widths].length columns, so two-column PDF
/// pages stay two columns in Word. [gaps] are the spaces between columns.
class LColumns extends LBlock {
  final List<List<LBlock>> cols;
  final List<double> widths;
  final List<double> gaps;
  const LColumns(this.cols, this.widths, this.gaps);
}

class LImage {
  final Uint8List bytes;

  /// 'png' or 'jpeg'.
  final String ext;
  final double x, y, width, height;

  /// Behind the text (full-page images in "Keep exact look").
  final bool behind;
  final String alt;

  const LImage(
    this.bytes, {
    required this.ext,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.behind = false,
    this.alt = '',
  });
}

/// One page of the original: its own Word section with the same page size
/// and margins, so every PDF page starts a new Word page.
class LPage {
  final double width, height;
  final double marginLeft, marginTop, marginRight, marginBottom;
  final List<LBlock> blocks;
  final List<LImage> images;

  /// Text kept hidden on the page (exact-look pages: the page's words, so
  /// they can still be searched and copied).
  final String hiddenText;

  /// True when the page was placed as a picture ("Keep exact look").
  final bool exact;

  /// Every block, with the blocks inside columns in column order.
  Iterable<LBlock> get flatBlocks sync* {
    for (final b in blocks) {
      if (b is LColumns) {
        for (final c in b.cols) {
          yield* c;
        }
      } else {
        yield b;
      }
    }
  }

  const LPage({
    required this.width,
    required this.height,
    this.marginLeft = 72,
    this.marginTop = 72,
    this.marginRight = 72,
    this.marginBottom = 72,
    this.blocks = const [],
    this.images = const [],
    this.hiddenText = '',
    this.exact = false,
  });
}

/// Writes a .docx that follows the original pages: one section per page
/// (page size, orientation, margins), paragraphs with fonts, sizes, bold,
/// italic, colours, alignment, indents and spacing, real tables, and
/// pictures anchored at their positions. Pure Dart.
class DocxLayoutWriter {
  DocxLayoutWriter._();

  static int tw(double pt) => (pt * 20).round();
  static int emu(double pt) => (pt * 12700).round();

  static String esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static final _rtl = RegExp(
    r'[\u0590-\u05FF\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]',
  );

  static String _hex(int c) =>
      (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  /// [explicit]: also say "not bold", "not italic" and "automatic colour"
  /// (heading runs, so the heading style never changes their look).
  static String _rPr(LRun r, {bool explicit = false}) {
    final b = StringBuffer('<w:rPr>');
    final f = esc(r.font);
    b.write('<w:rFonts w:ascii="$f" w:hAnsi="$f" w:cs="$f" w:eastAsia="$f"/>');
    if (r.bold) {
      b.write('<w:b/><w:bCs/>');
    } else if (explicit) {
      b.write('<w:b w:val="0"/><w:bCs w:val="0"/>');
    }
    if (r.italic) {
      b.write('<w:i/><w:iCs/>');
    } else if (explicit) {
      b.write('<w:i w:val="0"/><w:iCs w:val="0"/>');
    }
    if (r.strike) b.write('<w:strike/>');
    if (r.hidden) b.write('<w:vanish/>');
    if (r.color != null) {
      b.write('<w:color w:val="${_hex(r.color!)}"/>');
    } else if (explicit) {
      b.write('<w:color w:val="auto"/>');
    }
    final hp = (r.size * 2).round().clamp(2, 3276);
    b.write('<w:sz w:val="$hp"/><w:szCs w:val="$hp"/>');
    final hl = r.highlight == null ? null : _highlightName(r.highlight!);
    if (hl != null) b.write('<w:highlight w:val="$hl"/>');
    if (r.underline) b.write('<w:u w:val="single"/>');
    if (r.highlight != null && hl == null) {
      b.write(
        '<w:shd w:val="clear" w:color="auto" w:fill="${_hex(r.highlight!)}"/>',
      );
    }
    if (_rtl.hasMatch(r.text)) b.write('<w:rtl/>');
    b.write('</w:rPr>');
    return b.toString();
  }

  /// Word's highlighter colours, when the mark is close to one.
  static String? _highlightName(int c) {
    const named = {
      'yellow': 0xFFFF00,
      'green': 0x00FF00,
      'cyan': 0x00FFFF,
      'magenta': 0xFF00FF,
      'lightGray': 0xC0C0C0,
      'red': 0xFF0000,
      'blue': 0x0000FF,
    };
    for (final e in named.entries) {
      final v = e.value;
      final d =
          (((c >> 16) & 0xFF) - ((v >> 16) & 0xFF)).abs() +
          (((c >> 8) & 0xFF) - ((v >> 8) & 0xFF)).abs() +
          ((c & 0xFF) - (v & 0xFF)).abs();
      if (d < 60) return e.key;
    }
    return null;
  }

  static String run(LRun r, {bool explicit = false}) {
    final b = StringBuffer('<w:r>${_rPr(r, explicit: explicit)}');
    final lines = r.text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) b.write('<w:br/>');
      final parts = lines[i].split('\t');
      for (var j = 0; j < parts.length; j++) {
        if (j > 0) b.write('<w:tab/>');
        if (parts[j].isNotEmpty) {
          b.write('<w:t xml:space="preserve">${esc(parts[j])}</w:t>');
        }
      }
    }
    b.write('</w:r>');
    return b.toString();
  }

  static String _pPr(LPara p, {String extra = '', int numId = 0, int? level}) {
    final b = StringBuffer('<w:pPr>');
    final h = level ?? p.heading;
    if (h > 0) {
      b.write('<w:pStyle w:val="Heading${h.clamp(1, 6)}"/><w:keepNext/>');
    }
    b.write('<w:widowControl w:val="0"/>');
    if (p.listKind != null && numId > 0) {
      b.write(
        '<w:numPr><w:ilvl w:val="${p.listLevel.clamp(0, 8)}"/><w:numId w:val="$numId"/></w:numPr>',
      );
    }
    if (p.tabs.isNotEmpty) {
      b.write('<w:tabs>');
      for (final t in p.tabs) {
        b.write('<w:tab w:val="left" w:pos="${tw(t)}"/>');
      }
      b.write('</w:tabs>');
    }
    if (p.rtl) b.write('<w:bidi/>');
    b.write(
      '<w:spacing w:before="${tw(p.spaceBefore.clamp(0, 1584))}" w:after="0"'
      '${p.line > 0 ? ' w:line="${tw(p.line)}" w:lineRule="exact"' : ''}/>',
    );
    final first =
        p.firstLine >= 0
            ? 'w:firstLine="${tw(p.firstLine)}"'
            : 'w:hanging="${tw(-p.firstLine)}"';
    b.write(
      '<w:ind w:left="${tw(p.indentLeft)}" w:right="${tw(p.indentRight)}" $first/>',
    );
    if (p.align != 'left') b.write('<w:jc w:val="${p.align}"/>');
    b.write(extra);
    b.write('</w:pPr>');
    return b.toString();
  }

  /// [level] overrides the paragraph's heading level (the document-wide
  /// level [headingLevels] gives it).
  static String para(
    LPara p, {
    String anchors = '',
    int numId = 0,
    int? level,
  }) {
    final h = level ?? p.heading;
    final b = StringBuffer(
      '<w:p>${_pPr(p, numId: numId, level: level)}$anchors',
    );
    for (final r in p.runs) {
      b.write(run(r, explicit: h > 0));
    }
    b.write('</w:p>');
    return b.toString();
  }

  static String _spacer(double pt) =>
      '<w:p><w:pPr><w:widowControl w:val="0"/><w:spacing w:before="0" w:after="0" '
      'w:line="${tw(pt.clamp(1, 1584))}" w:lineRule="exact"/></w:pPr>'
      '<w:r><w:rPr><w:sz w:val="2"/></w:rPr></w:r></w:p>';

  static String table(LTable t) {
    final cols = t.colWidths.length;
    if (cols == 0 || t.rows.isEmpty) return '';
    final b = StringBuffer();
    if (t.spaceBefore > 1) b.write(_spacer(t.spaceBefore));
    final total = t.colWidths.fold<double>(0, (a, w) => a + w);
    final border =
        t.borders
            ? 'w:val="single" w:sz="4" w:space="0" w:color="808080"'
            : 'w:val="nil"';
    b.write(
      '<w:tbl><w:tblPr><w:tblW w:w="${tw(total)}" w:type="dxa"/>'
      '<w:tblInd w:w="${tw(t.indentLeft)}" w:type="dxa"/>'
      '<w:tblBorders><w:top $border/><w:left $border/><w:bottom $border/>'
      '<w:right $border/><w:insideH $border/><w:insideV $border/></w:tblBorders>'
      '<w:tblLayout w:type="fixed"/>'
      '<w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="40" w:type="dxa"/>'
      '<w:bottom w:w="0" w:type="dxa"/><w:right w:w="40" w:type="dxa"/></w:tblCellMar>'
      '<w:tblLook w:val="0000"/></w:tblPr><w:tblGrid>',
    );
    for (final w in t.colWidths) {
      b.write('<w:gridCol w:w="${tw(w)}"/>');
    }
    b.write('</w:tblGrid>');
    for (var r = 0; r < t.rows.length; r++) {
      b.write('<w:tr>');
      if (r < t.rowHeights.length && t.rowHeights[r] > 0) {
        b.write(
          '<w:trPr><w:cantSplit/><w:trHeight w:val="${tw(t.rowHeights[r])}" w:hRule="atLeast"/></w:trPr>',
        );
      }
      for (var c = 0; c < cols; c++) {
        final runs = c < t.rows[r].length ? t.rows[r][c] : const <LRun>[];
        b.write(
          '<w:tc><w:tcPr><w:tcW w:w="${tw(t.colWidths[c])}" w:type="dxa"/></w:tcPr>'
          '<w:p><w:pPr><w:spacing w:before="0" w:after="0"/></w:pPr>',
        );
        for (final x in runs) {
          b.write(run(x));
        }
        b.write('</w:p></w:tc>');
      }
      b.write('</w:tr>');
    }
    b.write('</w:tbl>');
    return b.toString();
  }

  static String _sectPr(
    LPage p, {
    required bool last,
    String? type,
    LColumns? cols,
  }) {
    final w = tw(p.width), h = tw(p.height);
    final orient = p.width > p.height ? ' w:orient="landscape"' : '';
    int m(double v) => tw(v.clamp(0, 1584).toDouble());
    final t = type ?? (last ? null : 'nextPage');
    final colXml =
        cols == null
            ? ''
            : '<w:cols w:num="${cols.widths.length}" w:equalWidth="0">'
                '${[for (var i = 0; i < cols.widths.length; i++) '<w:col w:w="${tw(cols.widths[i])}"${i < cols.gaps.length ? ' w:space="${tw(cols.gaps[i])}"' : ''}/>'].join()}'
                '</w:cols>';
    return '<w:sectPr>${t == null ? '' : '<w:type w:val="$t"/>'}'
        '<w:pgSz w:w="$w" w:h="$h"$orient/>'
        '<w:pgMar w:top="${m(p.marginTop)}" w:right="${m(p.marginRight)}" '
        'w:bottom="${m(p.marginBottom)}" w:left="${m(p.marginLeft)}" '
        'w:header="0" w:footer="0" w:gutter="0"/>$colXml</w:sectPr>';
  }

  /// A 1pt paragraph holding [inner] (a section end, a column break).
  static String _tiny(String pPrExtra, [String runs = '']) =>
      '<w:p><w:pPr><w:widowControl w:val="0"/><w:spacing w:before="0" '
      'w:after="0" w:line="20" w:lineRule="exact"/>$pPrExtra</w:pPr>$runs'
      '<w:r><w:rPr><w:sz w:val="2"/></w:rPr></w:r></w:p>';

  static const _nsA = 'http://schemas.openxmlformats.org/drawingml/2006/main';
  static const _nsPic =
      'http://schemas.openxmlformats.org/drawingml/2006/picture';

  static String _anchor(LImage im, int id, String rel) {
    final cx = emu(im.width), cy = emu(im.height);
    return '<w:r><w:drawing><wp:anchor distT="0" distB="0" distL="0" distR="0" '
        'simplePos="0" relativeHeight="${im.behind ? 1 : 251658240 + id}" '
        'behindDoc="${im.behind ? 1 : 0}" locked="0" layoutInCell="1" allowOverlap="1">'
        '<wp:simplePos x="0" y="0"/>'
        '<wp:positionH relativeFrom="page"><wp:posOffset>${emu(im.x)}</wp:posOffset></wp:positionH>'
        '<wp:positionV relativeFrom="page"><wp:posOffset>${emu(im.y)}</wp:posOffset></wp:positionV>'
        '<wp:extent cx="$cx" cy="$cy"/><wp:effectExtent l="0" t="0" r="0" b="0"/>'
        '<wp:wrapNone/><wp:docPr id="$id" name="Picture $id" descr="${esc(im.alt)}"/>'
        '<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="$_nsA" noChangeAspect="1"/></wp:cNvGraphicFramePr>'
        '<a:graphic xmlns:a="$_nsA"><a:graphicData uri="$_nsPic">'
        '<pic:pic xmlns:pic="$_nsPic"><pic:nvPicPr><pic:cNvPr id="$id" name="image$id.${im.ext}"/>'
        '<pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="$rel"/>'
        '<a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr>'
        '<a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
        '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
        '</a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>';
  }

  static Uint8List build(List<LPage> pages, {String title = ''}) {
    final body = StringBuffer();
    final media = <String, Uint8List>{};
    final rels = StringBuffer(
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>'
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>',
    );
    var imgId = 0;
    // Lists: one Word list (num) per run of items; numbers restart there.
    final nums = <(String, int)>[];
    var curNum = 0;
    String? curKind;
    int numFor(LPara p) {
      if (p.listKind == null) {
        curKind = null;
        return 0;
      }
      if (p.listRestart || p.listKind != curKind || curNum == 0) {
        nums.add((p.listKind!, p.listStart));
        curNum = nums.length;
        curKind = p.listKind;
      }
      return curNum;
    }

    if (pages.isEmpty) {
      pages = const [LPage(width: 595, height: 842)];
    }
    // v1.0.17: headings get document-wide levels (Heading 1-3 by size,
    // largest first) and heading styles that look like the PDF's headings.
    final levels = headingLevels(pages);
    final fonts = <String>{};
    for (final p in pages) {
      for (final bl in p.flatBlocks) {
        if (bl is LPara) {
          for (final r in bl.runs) {
            fonts.add(r.font);
          }
        } else if (bl is LTable) {
          for (final row in bl.rows) {
            for (final c in row) {
              for (final r in c) {
                fonts.add(r.font);
              }
            }
          }
        }
      }
    }
    for (var pi = 0; pi < pages.length; pi++) {
      final p = pages[pi];
      final last = pi == pages.length - 1;
      final anchors = StringBuffer();
      for (final im in p.images) {
        imgId++;
        final name = 'image$imgId.${im.ext == 'jpeg' ? 'jpeg' : 'png'}';
        media['word/media/$name'] = im.bytes;
        final rel = 'rIdImg$imgId';
        rels.write(
          '<Relationship Id="$rel" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/$name"/>',
        );
        anchors.write(_anchor(im, imgId, rel));
      }
      if (p.hiddenText.isNotEmpty) {
        anchors.write(run(LRun(p.hiddenText, hidden: true, size: 10)));
      }
      var anchored = anchors.isEmpty;
      var sections = 0; // sections already ended on this page
      void writeBlock(LBlock bl) {
        switch (bl) {
          case LPara para:
            body.write(
              DocxLayoutWriter.para(
                para,
                anchors: anchored ? '' : anchors.toString(),
                numId: numFor(para),
                level: levels[para],
              ),
            );
            anchored = true;
          case LTable t:
            if (!anchored) {
              body.write(_spacerWith(anchors.toString()));
              anchored = true;
            }
            body.write(table(t));
          case LColumns c:
            // End the one-column part above (it starts a new page when it
            // is the page's first section), then the columns, then end
            // the column section so the rest of the page is one column.
            body.write(
              _tiny(
                _sectPr(
                  p,
                  last: false,
                  type: sections == 0 ? 'nextPage' : 'continuous',
                ),
                anchored ? '' : anchors.toString(),
              ),
            );
            anchored = true;
            sections++;
            for (var ci = 0; ci < c.cols.length; ci++) {
              if (ci > 0) {
                body.write(_tiny('', '<w:r><w:br w:type="column"/></w:r>'));
              }
              for (final b in c.cols[ci]) {
                writeBlock(b);
              }
            }
            body.write(
              _tiny(_sectPr(p, last: false, type: 'continuous', cols: c)),
            );
            sections++;
        }
      }

      for (final bl in p.blocks) {
        writeBlock(bl);
      }
      // The paragraph that ends the section (and holds the pictures when
      // the page has no paragraph of its own): 1pt high, so it never pushes
      // the page over.
      final endType = sections > 0 ? 'continuous' : null;
      final pPr =
          '<w:pPr><w:widowControl w:val="0"/><w:spacing w:before="0" w:after="0" '
          'w:line="20" w:lineRule="exact"/>'
          '${last ? '' : _sectPr(p, last: false, type: endType ?? 'nextPage')}</w:pPr>';
      body.write(
        '<w:p>$pPr${anchored ? '' : anchors.toString()}'
        '<w:r><w:rPr><w:sz w:val="2"/></w:rPr></w:r></w:p>',
      );
      if (last) body.write(_sectPr(p, last: true, type: endType));
    }

    final types = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/>'
      '<Default Extension="jpeg" ContentType="image/jpeg"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>'
      '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
      '${WordHeadingStyles.fontTableType}'
      '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
      '</Types>',
    );
    final files = <String, List<int>>{
      '[Content_Types].xml': utf8.encode(types.toString()),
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
        'xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:title>${esc(title)}</dc:title><dc:creator>DocuAI</dc:creator>'
        '</cp:coreProperties>',
      ),
      'word/_rels/document.xml.rels': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '$rels${WordHeadingStyles.fontTableRel}</Relationships>',
      ),
      'word/styles.xml': utf8.encode(stylesFor(pages, levels)),
      'word/fontTable.xml': utf8.encode(WordHeadingStyles.fontTable(fonts)),
      'word/numbering.xml': utf8.encode(_numbering(nums)),
      'word/settings.xml': utf8.encode(_settings),
      'word/document.xml': utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
        'xmlns:a="$_nsA" xmlns:pic="$_nsPic">'
        '<w:body>$body</w:body></w:document>',
      ),
      ...media,
    };
    final arc = Archive();
    files.forEach((name, data) {
      arc.addFile(ArchiveFile(name, data.length, data));
    });
    return Uint8List.fromList(ZipEncoder().encode(arc));
  }

  /// The run that gives a paragraph its look: the one with the most text.
  static LRun? mainRun(List<LRun> runs) {
    LRun? best;
    var n = 0;
    for (final r in runs) {
      if (r.hidden) continue;
      final len = r.text.replaceAll(RegExp(r'\s'), '').length;
      if (len > n) {
        best = r;
        n = len;
      }
    }
    return best;
  }

  /// Heading levels for the whole document (v1.0.17): the distinct sizes of
  /// the headings told by size, largest first, become Heading 1, 2 and 3
  /// (smaller ones stay Heading 3); bold headings at body size come one
  /// level below the smallest sized heading (at most Heading 3). Sizes
  /// within 0.75pt of each other are one level.
  static Map<LPara, int> headingLevels(List<LPage> pages) {
    final out = Map<LPara, int>.identity();
    final heads = <LPara>[
      for (final p in pages)
        for (final b in p.flatBlocks)
          if (b is LPara && b.heading > 0) b,
    ];
    if (heads.isEmpty) return out;
    double sizeOf(LPara p) => ((mainRun(p.runs)?.size ?? 11) * 2).round() / 2;
    final sizes =
        {
            for (final p in heads)
              if (p.heading <= 3) sizeOf(p),
          }.toList()
          ..sort((a, b) => b.compareTo(a));
    final levelOf = <double, int>{};
    double? top;
    var cluster = -1;
    for (final s in sizes) {
      if (top == null || top - s > 0.75) {
        top = s;
        cluster++;
      }
      levelOf[s] = cluster;
    }
    final clusters = cluster + 1;
    for (final p in heads) {
      final l = p.heading <= 3 ? (levelOf[sizeOf(p)] ?? 0) + 1 : clusters + 1;
      out[p] = l.clamp(1, 3);
    }
    return out;
  }

  /// styles.xml with Heading 1-3 shaped like the document's own headings
  /// (font, size, bold, italic, colour, spacing, line pitch).
  static String stylesFor(List<LPage> pages, Map<LPara, int> levels) {
    var out = _styles;
    for (var level = 1; level <= 3; level++) {
      final paras = [
        for (final e in levels.entries)
          if (e.value == level) e.key,
      ];
      if (paras.isEmpty) continue;
      final look = WordHeadingStyles.dominant([
        for (final p in paras)
          for (final r in p.runs)
            if (!r.hidden && r.text.trim().isNotEmpty)
              (
                (r.font, r.size, r.bold, r.italic, r.color),
                r.text.trim().length,
              ),
      ]);
      if (look == null) continue;
      final style = WordHeadingStyles.style(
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
          lineExact: WordHeadingStyles.median([
            for (final p in paras)
              if (p.line > 0) p.line,
          ]),
        ),
      );
      out = out.replaceFirst(
        RegExp(
          '<w:style w:type="paragraph" w:styleId="Heading$level">.*?</w:style>',
        ),
        style,
      );
    }
    return out;
  }

  static String _spacerWith(String anchors) =>
      '<w:p><w:pPr><w:widowControl w:val="0"/><w:spacing w:before="0" w:after="0" '
      'w:line="20" w:lineRule="exact"/></w:pPr>$anchors'
      '<w:r><w:rPr><w:sz w:val="2"/></w:rPr></w:r></w:p>';

  static String _numbering(List<(String, int)> nums) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">',
    );
    const bullets = ['•', '◦', '▪'];
    for (final kind in ['bullet', 'decimal']) {
      b.write(
        '<w:abstractNum w:abstractNumId="${kind == 'bullet' ? 0 : 1}"><w:multiLevelType w:val="hybridMultilevel"/>',
      );
      for (var l = 0; l < 9; l++) {
        b.write(
          '<w:lvl w:ilvl="$l"><w:start w:val="1"/>'
          '<w:numFmt w:val="${kind == 'bullet' ? 'bullet' : 'decimal'}"/>'
          '<w:lvlText w:val="${kind == 'bullet' ? bullets[l % 3] : '%${l + 1}.'}"/>'
          '<w:lvlJc w:val="left"/><w:pPr><w:ind w:left="${360 + l * 360}" w:hanging="360"/></w:pPr></w:lvl>',
        );
      }
      b.write('</w:abstractNum>');
    }
    for (var i = 0; i < nums.length; i++) {
      final (kind, start) = nums[i];
      b.write(
        '<w:num w:numId="${i + 1}"><w:abstractNumId w:val="${kind == 'bullet' ? 0 : 1}"/>'
        '<w:lvlOverride w:ilvl="0"><w:startOverride w:val="$start"/></w:lvlOverride></w:num>',
      );
    }
    b.write('</w:numbering>');
    return b.toString();
  }

  static const _settings =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:defaultTabStop w:val="720"/><w:compat>'
      '<w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/>'
      '</w:compat></w:settings>';

  static const _styles =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Arial"/>'
      '<w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
      // Heading styles carry the outline level; Heading 1-3 are replaced by
      // the document's own heading look in stylesFor (v1.0.17), and the
      // runs also keep the PDF's own fonts, sizes and colours directly.
      '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="0"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="1"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="2"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading4"><w:name w:val="heading 4"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="3"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading5"><w:name w:val="heading 5"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="4"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading6"><w:name w:val="heading 6"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="5"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/></w:style>'
      '<w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/>'
      '<w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/>'
      '<w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/>'
      '</w:tblCellMar></w:tblPr></w:style>'
      '</w:styles>';
}
