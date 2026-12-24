import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// One slide for [PptxWriter]: a picture that fills the slide (PNG or JPEG
/// bytes) and optional speaker notes text kept as the slide's title (hidden
/// behind the picture, so the slide stays searchable).
class PptxImageSlide {
  final Uint8List image;
  final String ext; // 'png' or 'jpeg'
  final String altText;
  const PptxImageSlide(this.image, {this.ext = 'png', this.altText = ''});
}

/// A run of text in an editable slide text box.
class PptxRun {
  final String text;
  final String font;
  final double size; // points
  final bool bold, italic, underline, strike;
  final int? color; // 0xRRGGBB
  final int? highlight;
  const PptxRun(
    this.text, {
    this.font = 'Calibri',
    this.size = 18,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color,
    this.highlight,
  });
}

/// An editable text box at a position (points), one paragraph per line so
/// the lines break where they did in the source.
class PptxText {
  final double x, y, w, h;
  final List<List<PptxRun>> lines;

  /// 'l', 'ctr', 'r'.
  final String align;

  /// Exact line pitch in points (0 = PowerPoint's own).
  final double lineSpacing;
  const PptxText(
    this.x,
    this.y,
    this.w,
    this.h,
    this.lines, {
    this.align = 'l',
    this.lineSpacing = 0,
  });
}

class PptxPicture {
  final Uint8List bytes;
  final String ext; // 'png' or 'jpeg'
  final double x, y, w, h;
  final String alt;
  const PptxPicture(
    this.bytes,
    this.x,
    this.y,
    this.w,
    this.h, {
    this.ext = 'png',
    this.alt = '',
  });
}

/// A slide made of pictures (the first may fill the slide as its
/// background) and editable text boxes, on a background colour.
class PptxSlide {
  final int? background;
  final List<PptxPicture> pictures;
  final List<PptxText> texts;
  const PptxSlide({
    this.background,
    this.pictures = const [],
    this.texts = const [],
  });
}

/// Writes a minimal, valid PowerPoint (.pptx) package in pure Dart where
/// each slide is one full-bleed picture: presentation, one slide master,
/// one blank layout, a theme and the slides. Opens in PowerPoint, Google
/// Slides, Keynote, LibreOffice and DocuAI's own slide viewer.
class PptxWriter {
  PptxWriter._();

  static const _emuPerPt = 12700;

  static String _esc(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  /// [widthPt] x [heightPt] is the slide size in points (e.g. a PDF page
  /// size); PowerPoint allows 1-56 inches per side.
  static Uint8List build(
    List<PptxImageSlide> slides, {
    double widthPt = 720,
    double heightPt = 405,
  }) => buildSlides(
    [
      for (final s in slides)
        PptxSlide(
          pictures: [
            PptxPicture(
              s.image,
              0,
              0,
              widthPt,
              heightPt,
              ext: s.ext,
              alt: s.altText,
            ),
          ],
        ),
    ],
    widthPt: widthPt,
    heightPt: heightPt,
  );

  static String _hex(int c) =>
      (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  /// Slides with pictures and editable text boxes ([widthPt] x [heightPt]
  /// is the slide size; positions are in the same points).
  static Uint8List buildSlides(
    List<PptxSlide> slides, {
    double widthPt = 720,
    double heightPt = 405,
  }) {
    if (slides.isEmpty) {
      throw ArgumentError('A presentation needs at least one slide');
    }
    final srcW = widthPt;
    // Scale into PowerPoint's allowed range, keeping the aspect ratio.
    var w = widthPt, h = heightPt;
    const minPt = 72.0, maxPt = 4032.0;
    final big = w > h ? w : h;
    if (big > maxPt) {
      w = w * maxPt / big;
      h = h * maxPt / big;
    }
    final small = w < h ? w : h;
    if (small < minPt) {
      w = w * minPt / small;
      h = h * minPt / small;
    }
    final cx = (w * _emuPerPt).round(), cy = (h * _emuPerPt).round();
    final k = w / srcW; // positions scale with the slide
    int e(double pt) => (pt * k * _emuPerPt).round();
    final n = slides.length;
    final files = <String, List<int>>{};
    void text(String name, String s) => files[name] = utf8.encode(s);

    final ct = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/>'
      '<Default Extension="jpeg" ContentType="image/jpeg"/>'
      '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
      '<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>'
      '<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>'
      '<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>'
      '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
      '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>',
    );
    for (var i = 1; i <= n; i++) {
      ct.write(
        '<Override PartName="/ppt/slides/slide$i.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>',
      );
    }
    ct.write('</Types>');
    text('[Content_Types].xml', ct.toString());

    text(
      '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
          '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
          '</Relationships>',
    );
    text(
      'docProps/core.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:creator>DocuAI</dc:creator></cp:coreProperties>',
    );
    text(
      'docProps/app.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">'
          '<Application>DocuAI</Application><Slides>$n</Slides></Properties>',
    );

    // Presentation.
    final pres = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
      'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" saveSubsetFonts="1">'
      '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst>',
    );
    for (var i = 1; i <= n; i++) {
      pres.write('<p:sldId id="${255 + i}" r:id="rId${i + 2}"/>');
    }
    pres.write(
      '</p:sldIdLst><p:sldSz cx="$cx" cy="$cy"/><p:notesSz cx="6858000" cy="9144000"/>'
      '<p:defaultTextStyle/></p:presentation>',
    );
    text('ppt/presentation.xml', pres.toString());

    final presRels = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>',
    );
    for (var i = 1; i <= n; i++) {
      presRels.write(
        '<Relationship Id="rId${i + 2}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide$i.xml"/>',
      );
    }
    presRels.write('</Relationships>');
    text('ppt/_rels/presentation.xml.rels', presRels.toString());

    // Master, layout, theme.
    const spTree =
        '<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
        '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr></p:spTree>';
    const ns =
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';
    text(
      'ppt/slideMasters/slideMaster1.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<p:sldMaster $ns><p:cSld>$_whiteBg$spTree</p:cSld>'
          '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" '
          'accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
          '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>'
          '<p:txStyles>${_txStyle('titleStyle')}${_txStyle('bodyStyle')}${_txStyle('otherStyle')}</p:txStyles></p:sldMaster>',
    );
    text(
      'ppt/slideMasters/_rels/slideMaster1.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>'
          '</Relationships>',
    );
    text(
      'ppt/slideLayouts/slideLayout1.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<p:sldLayout $ns type="blank" preserve="1"><p:cSld name="Blank">$_whiteBg$spTree</p:cSld>'
          '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>',
    );
    text(
      'ppt/slideLayouts/_rels/slideLayout1.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>'
          '</Relationships>',
    );
    text('ppt/theme/theme1.xml', _theme);

    // Slides.
    var media = 0;
    for (var i = 1; i <= n; i++) {
      final s = slides[i - 1];
      final shapes = StringBuffer();
      final rels = StringBuffer(
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>',
      );
      var id = 2;
      for (final pic in s.pictures) {
        media++;
        final ext = pic.ext == 'jpg' ? 'jpeg' : pic.ext;
        files['ppt/media/image$media.$ext'] = pic.bytes;
        final rid = 'rId${id + 10}';
        rels.write(
          '<Relationship Id="$rid" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image$media.$ext"/>',
        );
        shapes.write(
          '<p:pic><p:nvPicPr><p:cNvPr id="$id" name="Picture $id" descr="${_esc(pic.alt)}"/>'
          '<p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>'
          '<p:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>'
          '<p:spPr><a:xfrm><a:off x="${e(pic.x)}" y="${e(pic.y)}"/><a:ext cx="${e(pic.w)}" cy="${e(pic.h)}"/></a:xfrm>'
          '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>',
        );
        id++;
      }
      for (final t in s.texts) {
        final paras = StringBuffer();
        for (final line in t.lines) {
          paras.write(
            '<a:p><a:pPr algn="${t.align}">'
            '${t.lineSpacing > 0 ? '<a:lnSpc><a:spcPts val="${(t.lineSpacing * k * 100).round()}"/></a:lnSpc>' : ''}'
            '<a:spcBef><a:spcPts val="0"/></a:spcBef><a:spcAft><a:spcPts val="0"/></a:spcAft><a:buNone/></a:pPr>',
          );
          for (final r in line) {
            final f = _esc(r.font);
            paras.write(
              '<a:r><a:rPr lang="en-US" sz="${(r.size * k * 100).round().clamp(100, 400000)}"'
              '${r.bold ? ' b="1"' : ''}${r.italic ? ' i="1"' : ''}${r.underline ? ' u="sng"' : ''}'
              '${r.strike ? ' strike="sngStrike"' : ''} dirty="0">'
              '${r.color != null ? '<a:solidFill><a:srgbClr val="${_hex(r.color!)}"/></a:solidFill>' : '<a:solidFill><a:srgbClr val="000000"/></a:solidFill>'}'
              '${r.highlight != null ? '<a:highlight><a:srgbClr val="${_hex(r.highlight!)}"/></a:highlight>' : ''}'
              '<a:latin typeface="$f"/><a:cs typeface="$f"/></a:rPr><a:t>${_esc(r.text)}</a:t></a:r>',
            );
          }
          paras.write('</a:p>');
        }
        shapes.write(
          '<p:sp><p:nvSpPr><p:cNvPr id="$id" name="Text $id"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>'
          '<p:spPr><a:xfrm><a:off x="${e(t.x)}" y="${e(t.y)}"/><a:ext cx="${e(t.w)}" cy="${e(t.h)}"/></a:xfrm>'
          '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>'
          '<p:txBody><a:bodyPr wrap="none" lIns="0" tIns="0" rIns="0" bIns="0" anchor="t"><a:noAutofit/></a:bodyPr>'
          '<a:lstStyle/>$paras</p:txBody></p:sp>',
        );
        id++;
      }
      // v1.0.16: every slide states its background (white unless the page
      // had its own colour), so no viewer falls back to a dark default.
      final bg =
          s.background == null
              ? _whiteBg
              : '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="${_hex(s.background!)}"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>';
      text(
        'ppt/slides/slide$i.xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<p:sld $ns><p:cSld>$bg<p:spTree>'
            '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
            '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>'
            '$shapes</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>',
      );
      text(
        'ppt/slides/_rels/slide$i.xml.rels',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '$rels</Relationships>',
      );
    }

    final arc = Archive();
    files.forEach((name, data) {
      arc.addFile(ArchiveFile(name, data.length, data));
    });
    return Uint8List.fromList(ZipEncoder().encode(arc));
  }

  /// A master text style whose default text is dark (tx1 = black).
  static String _txStyle(String tag) =>
      '<p:$tag><a:lvl1pPr><a:defRPr><a:solidFill><a:schemeClr val="tx1"/></a:solidFill></a:defRPr></a:lvl1pPr></p:$tag>';

  static const _whiteBg =
      '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>';

  static const _theme =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office Theme">'
      '<a:themeElements><a:clrScheme name="Office">'
      '<a:dk1><a:srgbClr val="000000"/></a:dk1>'
      '<a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>'
      '<a:dk2><a:srgbClr val="44546A"/></a:dk2><a:lt2><a:srgbClr val="E7E6E6"/></a:lt2>'
      '<a:accent1><a:srgbClr val="4472C4"/></a:accent1><a:accent2><a:srgbClr val="ED7D31"/></a:accent2>'
      '<a:accent3><a:srgbClr val="A5A5A5"/></a:accent3><a:accent4><a:srgbClr val="FFC000"/></a:accent4>'
      '<a:accent5><a:srgbClr val="5B9BD5"/></a:accent5><a:accent6><a:srgbClr val="70AD47"/></a:accent6>'
      '<a:hlink><a:srgbClr val="0563C1"/></a:hlink><a:folHlink><a:srgbClr val="954F72"/></a:folHlink>'
      '</a:clrScheme><a:fontScheme name="Office">'
      '<a:majorFont><a:latin typeface="Calibri Light"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>'
      '<a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont>'
      '</a:fontScheme><a:fmtScheme name="Office">'
      '<a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill>'
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>'
      '<a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>'
      '<a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>'
      '<a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>'
      '<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle>'
      '<a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>'
      '<a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill>'
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>'
      '</a:fmtScheme></a:themeElements></a:theme>';
}
