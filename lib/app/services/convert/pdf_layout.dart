import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../office/docx_layout_writer.dart';
import '../pdf_reader_service.dart' show openPdfDocument;
import 'layout_model.dart';

/// A word of a PDF page with its box (points, from the page's top-left).
class PWord {
  final String text;
  final Rect r;
  final String font;
  final double size;
  final bool bold;
  final bool italic;
  final bool rotated;
  const PWord(
    this.text,
    this.r, {
    this.font = '',
    this.size = 11,
    this.bold = false,
    this.italic = false,
    this.rotated = false,
  });
}

/// The words of one page and its size.
class PPage {
  final double width, height;
  final List<PWord> words;

  /// The page is turned (90/180/270): positions are not reliable.
  final bool turned;
  const PPage(this.width, this.height, this.words, {this.turned = false});

  bool get hasText => words.any((w) => w.text.trim().isNotEmpty);

  String get plainText {
    final rows = PdfLayout.rows(words);
    return rows.map((r) => r.map((w) => w.text).join(' ')).join('\n');
  }
}

/// How PDF -> Word places each page.
enum PdfWordMode {
  /// Editable layout: fonts, sizes, positions, tables and pictures rebuilt
  /// as Word content; scanned or very complex pages kept as pictures.
  layout,

  /// Every page as a full-page picture (looks identical), with the page's
  /// text kept as hidden text for search and copy.
  exact,
}

/// Input for building one Word page in a background isolate.
class PageJob {
  final PPage page;

  /// The page rendered as PNG (null when rendering is not available).
  final Uint8List? png;
  final PdfWordMode mode;

  /// Body text size of the whole document (points; 0 = this page's), so
  /// headings can be told by size.
  final double bodySize;

  /// Regions the on-device layout model (PP-DocLayout-S) found on the
  /// page, in points; null when the model is not available.
  final List<LBox>? layout;
  const PageJob(
    this.page,
    this.png,
    this.mode, {
    this.bodySize = 0,
    this.layout,
  });
}

/// A region of the rendered page that is a picture, chart or drawing.
/// What the rendered page says about a word's ink.
class Ink {
  final int? color;
  final bool underline, strike;
  final int? highlight;
  const Ink(
    this.color, {
    this.underline = false,
    this.strike = false,
    this.highlight,
  });
}

class Region {
  final Rect r;
  final bool thin;
  const Region(this.r, {this.thin = false});
}

/// PDF -> Word layout analysis, in pure Dart (Syncfusion's text
/// extraction with word boxes and fonts; the rendered page for pictures
/// and text colours).
class PdfLayout {
  PdfLayout._();

  // ---------------------------------------------------------- extraction
  /// Words with boxes and fonts, page by page (run in a background isolate).
  static List<PPage> extract(Uint8List bytes) {
    final doc = openPdfDocument(bytes);
    try {
      final ex = PdfTextExtractor(doc);
      final out = <PPage>[];
      for (var i = 0; i < doc.pages.count; i++) {
        final page = doc.pages[i];
        final size = page.size;
        final turned = page.rotation != PdfPageRotateAngle.rotateAngle0;
        final words = <PWord>[];
        List<TextLine> lines;
        try {
          lines = ex.extractTextLines(startPageIndex: i, endPageIndex: i);
        } catch (_) {
          lines = const [];
        }
        for (final l in lines) {
          final ws = l.wordCollection;
          if (ws.isEmpty) {
            if (l.text.trim().isEmpty) continue;
            words.add(
              _word(
                l.text,
                l.bounds,
                l.fontName,
                l.fontSize,
                l.fontStyle,
                false,
              ),
            );
            continue;
          }
          for (final w in ws) {
            if (w.text.trim().isEmpty) continue;
            final rotated =
                w.glyphs.isNotEmpty &&
                w.glyphs.where((g) => g.isRotated).length * 2 > w.glyphs.length;
            words.add(
              _word(
                w.text,
                w.bounds,
                w.fontName,
                w.fontSize,
                w.fontStyle,
                rotated,
              ),
            );
          }
        }
        out.add(PPage(size.width, size.height, words, turned: turned));
      }
      return out;
    } finally {
      doc.dispose();
    }
  }

  /// Bullet glyphs that come out of a PDF as control or private-use
  /// characters (Symbol / Wingdings bullets, the WinAnsi bullet read as
  /// DEL or as the C1 code 0x95) become "•", so the list is recognised.
  /// A middle dot only counts when it stands alone, since it also occurs
  /// inside words.
  static String bulletGlyphs(String t) {
    if (t.isEmpty) return t;
    const alone = {0x00B7, 0x2219, 0x22C5, 0x25CF, 0x2023, 0x2043};
    if (t.runes.length == 1 && alone.contains(t.runes.first)) return '•';
    return t.replaceAllMapped(_oddBullet, (_) => '•');
  }

  static final _oddBullet = RegExp(
    '[\u007F\u0095\uF0B7\uF06C\uF09F\uF0A1\uF0A7\uF0A8\uF0D8\uF076\uF0FC\uF06E\uF0E0]',
  );

  static PWord _word(
    String text,
    Rect r,
    String font,
    double size,
    List<PdfFontStyle> style,
    bool rotated,
  ) {
    final lower = font.toLowerCase();
    return PWord(
      bulletGlyphs(text.trim()),
      r,
      font: font,
      // A size far below the box (a font set at 1pt and scaled by the text
      // matrix) is read from the box instead (v1.0.17).
      size:
          size > 0 && !(r.height > 4 && size < r.height * 0.3)
              ? size
              : (r.height > 0 ? r.height * 0.8 : 11),
      bold:
          style.contains(PdfFontStyle.bold) ||
          RegExp(r'bold|black|heavy|semibold|demi').hasMatch(lower),
      italic:
          style.contains(PdfFontStyle.italic) ||
          RegExp(r'italic|oblique').hasMatch(lower),
      rotated: rotated,
    );
  }

  // --------------------------------------------------------------- fonts
  static const _known = {
    'helvetica': 'Arial',
    'arial': 'Arial',
    'arialmt': 'Arial',
    'arialnarrow': 'Arial Narrow',
    'arialblack': 'Arial Black',
    'liberationsans': 'Arial',
    'nimbussans': 'Arial',
    'times': 'Times New Roman',
    'timesnewroman': 'Times New Roman',
    'timesroman': 'Times New Roman',
    'liberationserif': 'Times New Roman',
    'nimbusroman': 'Times New Roman',
    'courier': 'Courier New',
    'couriernew': 'Courier New',
    'liberationmono': 'Courier New',
    'calibri': 'Calibri',
    'calibrilight': 'Calibri Light',
    'cambria': 'Cambria',
    'cambriamath': 'Cambria Math',
    'georgia': 'Georgia',
    'verdana': 'Verdana',
    'tahoma': 'Tahoma',
    'trebuchetms': 'Trebuchet MS',
    'trebuchet': 'Trebuchet MS',
    'garamond': 'Garamond',
    'ebgaramond': 'Garamond',
    'bookantiqua': 'Book Antiqua',
    'palatino': 'Palatino Linotype',
    'palatinolinotype': 'Palatino Linotype',
    'centurygothic': 'Century Gothic',
    'century': 'Century',
    'segoeui': 'Segoe UI',
    'consolas': 'Consolas',
    'candara': 'Candara',
    'constantia': 'Constantia',
    'corbel': 'Corbel',
    'franklingothic': 'Franklin Gothic Medium',
    'gillsans': 'Gill Sans MT',
    'lucidasans': 'Lucida Sans',
    'lucidaconsole': 'Lucida Console',
    'roboto': 'Roboto',
    'opensans': 'Open Sans',
    'lato': 'Lato',
    'montserrat': 'Montserrat',
    'sourcesanspro': 'Source Sans Pro',
    'symbol': 'Symbol',
    'zapfdingbats': 'Wingdings',
    'wingdings': 'Wingdings',
    'dejavusans': 'DejaVu Sans',
    'dejavuserif': 'DejaVu Serif',
    'notosans': 'Noto Sans',
    'notoserif': 'Noto Serif',
    'minionpro': 'Minion Pro',
    'myriadpro': 'Myriad Pro',
  };

  /// A Word font for a PDF font name: "ABCDEF+TimesNewRomanPS-BoldMT" ->
  /// "Times New Roman". Unknown families keep their name (spaced out) and
  /// Word substitutes when the font is not installed.
  static String mapFont(String pdfName) {
    var n = pdfName.trim();
    final plus = n.indexOf('+');
    if (plus == 6) n = n.substring(7);
    final parts = n.split(RegExp(r'[-,]'));
    n = parts.first;
    // v1.0.17: weight / width variants that are their own Word family
    // ("Calibri-Light" -> "Calibri Light", "ArialNarrow" -> "Arial Narrow").
    final styleKey = parts
        .skip(1)
        .join()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z]'), '');
    final variant = _variantOf(n, styleKey);
    if (variant != null) return variant;
    n = n.replaceAll(RegExp(r'(PSMT|PS|MT)$'), '');
    n = n.replaceAll(
      RegExp(
        r'(Bold|Italic|Oblique|Regular|Roman|Medium|Light|Semibold|Black|Heavy|Book)+$',
      ),
      '',
    );
    if (n.isEmpty) return 'Calibri';
    final key = n.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    for (final e in _known.entries) {
      if (key == e.key) return e.value;
    }
    for (final e in _known.entries) {
      if (e.key.length >= 5 && key.startsWith(e.key)) return e.value;
    }
    final spaced =
        n
            .replaceAllMapped(
              RegExp(r'([a-z])([A-Z])'),
              (m) => '${m[1]} ${m[2]}',
            )
            .trim();
    return spaced.isEmpty ? 'Calibri' : spaced;
  }

  /// Families Word knows as their own font (a weight or width of another).
  static const _variants = {
    'calibri light': 'Calibri Light',
    'arial narrow': 'Arial Narrow',
    'arial black': 'Arial Black',
    'segoe ui light': 'Segoe UI Light',
    'segoe ui semilight': 'Segoe UI Semilight',
    'segoe ui black': 'Segoe UI Black',
    'roboto light': 'Roboto Light',
    'roboto thin': 'Roboto Thin',
    'roboto medium': 'Roboto Medium',
    'roboto black': 'Roboto Black',
    'roboto condensed': 'Roboto Condensed',
    'lato light': 'Lato Light',
    'lato black': 'Lato Black',
    'open sans light': 'Open Sans Light',
    'source sans pro light': 'Source Sans Pro Light',
    'source sans pro black': 'Source Sans Pro Black',
    'montserrat light': 'Montserrat Light',
    'montserrat medium': 'Montserrat Medium',
    'montserrat thin': 'Montserrat Thin',
    'montserrat black': 'Montserrat Black',
    'myriad pro light': 'Myriad Pro Light',
    'franklin gothic book': 'Franklin Gothic Book',
    'franklin gothic demi': 'Franklin Gothic Demi',
  };

  /// The variant family for a base name and its style part, if Word has
  /// one ("Calibri" + "light" -> "Calibri Light").
  static String? _variantOf(String base, String styleKey) {
    final key = base.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    String? fam;
    for (final e in _known.entries) {
      if (key == e.key) fam = e.value;
    }
    if (fam == null) {
      // Joined names: "CalibriLight", "ArialNarrow-Bold".
      for (final v in _variants.entries) {
        if (key == v.key.replaceAll(' ', '')) return v.value;
      }
      return null;
    }
    if (_variants.containsKey(fam.toLowerCase())) return fam;
    const words = [
      'semilight',
      'light',
      'thin',
      'medium',
      'black',
      'narrow',
      'condensed',
      'book',
      'demi',
    ];
    for (final w in words) {
      if (styleKey.startsWith(w)) {
        if (w == 'demi' && styleKey.startsWith('demibold')) continue;
        return _variants['${fam.toLowerCase()} $w'];
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- rows
  /// Words grouped into visual rows (same baseline band), left to right.
  static List<List<PWord>> rows(List<PWord> words) {
    final sorted = [...words]..sort((a, b) {
      final d = a.r.top.compareTo(b.r.top);
      return d != 0 ? d : a.r.left.compareTo(b.r.left);
    });
    final out = <List<PWord>>[];
    final bands = <(double, double)>[];
    for (final w in sorted) {
      final cy = w.r.center.dy;
      var placed = false;
      // Only the last few rows can overlap a word further down.
      for (var i = out.length - 1; i >= 0 && i >= out.length - 3; i--) {
        final (t, b) = bands[i];
        final h = math.min(b - t, w.r.height);
        final overlap = math.min(b, w.r.bottom) - math.max(t, w.r.top);
        if (cy >= t && cy <= b && overlap >= h * 0.4) {
          out[i].add(w);
          bands[i] = (math.min(t, w.r.top), math.max(b, w.r.bottom));
          placed = true;
          break;
        }
      }
      if (!placed) {
        out.add([w]);
        bands.add((w.r.top, w.r.bottom));
      }
    }
    for (final r in out) {
      r.sort((a, b) => a.r.left.compareTo(b.r.left));
    }
    return out;
  }

  /// Splits a row into cells where the gap between words is wide.
  static List<List<PWord>> cells(List<PWord> row) {
    final out = <List<PWord>>[];
    PWord? prev;
    for (final w in row) {
      final fs = math.max(prev?.size ?? w.size, 6.0);
      if (prev == null || w.r.left - prev.r.right > fs * 1.6) {
        out.add([w]);
      } else {
        out.last.add(w);
      }
      prev = w;
    }
    return out;
  }

  static Rect _bounds(Iterable<PWord> ws) {
    var l = double.infinity, t = double.infinity;
    var r = -double.infinity, b = -double.infinity;
    for (final w in ws) {
      l = math.min(l, w.r.left);
      t = math.min(t, w.r.top);
      r = math.max(r, w.r.right);
      b = math.max(b, w.r.bottom);
    }
    return Rect.fromLTRB(l, t, r, b);
  }

  // ------------------------------------------------------------- raster
  /// Background colour of a rendered page (its most common light colour).
  /// The page's background colour (its most common colour).
  static int backgroundOf(img.Image im) => _background(im);

  static int _background(img.Image im) {
    final counts = <int, int>{};
    final step = math.max(1, (im.width * im.height / 20000).floor());
    var i = 0;
    for (final p in im) {
      if (i++ % step != 0) continue;
      final k =
          ((p.r.toInt() >> 4) << 8) |
          ((p.g.toInt() >> 4) << 4) |
          (p.b.toInt() >> 4);
      counts[k] = (counts[k] ?? 0) + 1;
    }
    var best = 0xFFF, n = -1;
    counts.forEach((k, v) {
      if (v > n) {
        n = v;
        best = k;
      }
    });
    final r = ((best >> 8) & 0xF) * 17,
        g = ((best >> 4) & 0xF) * 17,
        b = (best & 0xF) * 17;
    return (r << 16) | (g << 8) | b;
  }

  static int _dist(num r, num g, num b, int bg) {
    final dr = (r - ((bg >> 16) & 0xFF)).abs();
    final dg = (g - ((bg >> 8) & 0xFF)).abs();
    final db = (b - (bg & 0xFF)).abs();
    return math.max(dr, math.max(dg, db)).toInt();
  }

  /// Pictures, charts and drawings on a rendered page: areas with ink
  /// that are not text. [scale] is pixels per point. Thin areas (rules,
  /// table borders, underlines) come back with `thin: true`.
  static List<Region> regions(
    img.Image im,
    double scale,
    List<PWord> words, {
    double cell = 4,
  }) {
    final bg = _background(im);
    final pageW = im.width / scale, pageH = im.height / scale;
    final cols = (pageW / cell).ceil(), rowsN = (pageH / cell).ceil();
    final masked = List<bool>.filled(cols * rowsN, false);
    for (final w in words) {
      final r = w.r.inflate(1);
      final c0 = (r.left / cell).floor().clamp(0, cols - 1);
      final c1 = (r.right / cell).floor().clamp(0, cols - 1);
      final r0 = (r.top / cell).floor().clamp(0, rowsN - 1);
      final r1 = (r.bottom / cell).floor().clamp(0, rowsN - 1);
      for (var y = r0; y <= r1; y++) {
        for (var x = c0; x <= c1; x++) {
          masked[y * cols + x] = true;
        }
      }
    }
    final ink = List<bool>.filled(cols * rowsN, false);
    final px = (cell * scale).ceil();
    for (var y = 0; y < rowsN; y++) {
      for (var x = 0; x < cols; x++) {
        if (masked[y * cols + x]) continue;
        final x0 = (x * cell * scale).floor(), y0 = (y * cell * scale).floor();
        var hit = 0, total = 0;
        for (var yy = y0; yy < math.min(y0 + px, im.height); yy++) {
          for (var xx = x0; xx < math.min(x0 + px, im.width); xx++) {
            final p = im.getPixel(xx, yy);
            total++;
            if (_dist(p.r, p.g, p.b, bg) > 40) hit++;
          }
        }
        if (total > 0 && hit / total > 0.06) ink[y * cols + x] = true;
      }
    }
    // Connected components (8 neighbours).
    final seen = List<bool>.filled(cols * rowsN, false);
    final out = <Region>[];
    for (var i = 0; i < ink.length; i++) {
      if (!ink[i] || seen[i]) continue;
      var minX = cols, minY = rowsN, maxX = 0, maxY = 0, count = 0;
      final stack = [i];
      seen[i] = true;
      while (stack.isNotEmpty) {
        final k = stack.removeLast();
        final x = k % cols, y = k ~/ cols;
        count++;
        minX = math.min(minX, x);
        maxX = math.max(maxX, x);
        minY = math.min(minY, y);
        maxY = math.max(maxY, y);
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= cols || ny >= rowsN) continue;
            final nk = ny * cols + nx;
            if (ink[nk] && !seen[nk]) {
              seen[nk] = true;
              stack.add(nk);
            }
          }
        }
      }
      final r = Rect.fromLTRB(
        minX * cell,
        minY * cell,
        math.min((maxX + 1) * cell, pageW),
        math.min((maxY + 1) * cell, pageH),
      );
      if (r.width < 9 || r.height < 9) {
        if (count >= 3) out.add(Region(r, thin: true));
        continue;
      }
      if (r.width * r.height < 500 || count < 6) continue; // specks, bullets
      out.add(Region(r));
    }
    return out;
  }

  /// The colour a word is drawn in (null for black / grey text).
  static int? inkColor(
    img.Image im,
    double scale,
    Rect r,
    int pageBg, {
    int? local,
  }) {
    final bg = local ?? pageBg;
    final x0 = (r.left * scale).floor().clamp(0, im.width - 1);
    final x1 = (r.right * scale).ceil().clamp(0, im.width);
    final y0 = (r.top * scale).floor().clamp(0, im.height - 1);
    final y1 = (r.bottom * scale).ceil().clamp(0, im.height);
    final picked = <(int, int, int, int)>[];
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final p = im.getPixel(x, y);
        final d = _dist(p.r, p.g, p.b, bg);
        if (d > 60) picked.add((p.r.toInt(), p.g.toInt(), p.b.toInt(), d));
      }
    }
    if (picked.length < 3) return null;
    picked.sort((a, b) => b.$4.compareTo(a.$4));
    final take = math.max(1, (picked.length * 0.4).ceil());
    var cr = 0, cg = 0, cb = 0;
    for (var i = 0; i < take; i++) {
      cr += picked[i].$1;
      cg += picked[i].$2;
      cb += picked[i].$3;
    }
    cr ~/= take;
    cg ~/= take;
    cb ~/= take;
    final hi = math.max(cr, math.max(cg, cb)),
        lo = math.min(cr, math.min(cg, cb));
    if (hi - lo < 40 && hi < 110) return null; // black / dark grey
    return (cr << 16) | (cg << 8) | cb;
  }

  // -------------------------------------------------------------- pages
  /// Builds one Word page (run in a background isolate).
  static LPage buildPage(PageJob job) {
    final page = job.page;
    img.Image? raster;
    if (job.png != null) {
      try {
        raster = img.decodePng(job.png!);
      } catch (_) {
        raster = null;
      }
    }
    final scale = raster == null ? 0.0 : raster.width / page.width;

    List<Region> regs = const [];
    if (raster != null && page.hasText && !page.turned) {
      try {
        regs = regions(raster, scale, page.words);
      } catch (_) {
        regs = const [];
      }
    }
    final layout = job.layout ?? const <LBox>[];
    if (layout.isNotEmpty) {
      // The model's pictures replace the pixel rules' guesses; the thin
      // rules (table borders, underlines) stay.
      regs = [
        ...regs.where((r) => r.thin),
        for (final b in layout)
          if (b.isFigure) Region(b.r),
      ];
    }
    final figures = regs.where((r) => !r.thin).toList();
    final figureArea = figures.fold<double>(
      0,
      (a, r) => a + r.r.width * r.r.height,
    );
    final rotated = page.words.where((w) => w.rotated).length;
    final complex =
        !page.hasText ||
        page.turned ||
        rotated > page.words.length * 0.3 ||
        figureArea > page.width * page.height * 0.55;
    if (raster != null && (job.mode == PdfWordMode.exact || complex)) {
      return exactPage(page, raster);
    }
    return layoutPage(
      page,
      raster: raster,
      scale: scale,
      regions: regs,
      bodySize: job.bodySize,
      layout: layout,
    );
  }

  /// "Keep exact look": the page as a full-page picture behind hidden text.
  static LPage exactPage(PPage page, img.Image raster) {
    final jpg = Uint8List.fromList(img.encodeJpg(raster, quality: 85));
    return LPage(
      width: page.width,
      height: page.height,
      marginLeft: 0,
      marginTop: 0,
      marginRight: 0,
      marginBottom: 0,
      images: [
        LImage(
          jpg,
          ext: 'jpeg',
          x: 0,
          y: 0,
          width: page.width,
          height: page.height,
          behind: true,
          alt: _clip(page.plainText, 1000),
        ),
      ],
      hiddenText: page.plainText,
      exact: true,
    );
  }

  static String _clip(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';

  /// Editable layout of one page.
  static LPage layoutPage(
    PPage page, {
    img.Image? raster,
    double scale = 0,
    List<Region> regions = const [],
    double bodySize = 0,
    List<LBox> layout = const [],
  }) {
    final bg = raster == null ? 0xFFFFFF : _background(raster);
    // Pictures: crop them from the rendered page; words drawn inside a
    // picture (chart labels) stay in the picture.
    final images = <LImage>[];
    var words = page.words;
    if (raster != null) {
      for (final reg in regions.where((r) => !r.thin)) {
        final inside =
            words.where((w) => reg.r.inflate(2).contains(w.r.center)).toList();
        final textArea = inside.fold<double>(
          0,
          (a, w) => a + w.r.width * w.r.height,
        );
        // Mostly text on a shaded panel: keep the text editable instead.
        if (textArea > reg.r.width * reg.r.height * 0.25) continue;
        final box = reg.r.inflate(1);
        final crop = img.copyCrop(
          raster,
          x: (box.left * scale).floor().clamp(0, raster.width - 1),
          y: (box.top * scale).floor().clamp(0, raster.height - 1),
          width: (box.width * scale).ceil().clamp(1, raster.width),
          height: (box.height * scale).ceil().clamp(1, raster.height),
        );
        final big = crop.width * crop.height > 250000;
        images.add(
          LImage(
            Uint8List.fromList(
              big ? img.encodeJpg(crop, quality: 88) : img.encodePng(crop),
            ),
            ext: big ? 'jpeg' : 'png',
            x: box.left,
            y: box.top,
            width: box.width,
            height: box.height,
            alt: 'Picture',
          ),
        );
        if (inside.isNotEmpty) {
          final drop = inside.toSet();
          words = words.where((w) => !drop.contains(w)).toList();
        }
      }
    }
    final colors = <PWord, Ink>{};
    if (raster != null) {
      final rowOf = <PWord, List<PWord>>{
        for (final row in rows(words))
          for (final w in row) w: row,
      };
      for (final w in words) {
        final d = decorations(raster, scale, w, bg, row: rowOf[w] ?? const []);
        colors[w] = Ink(
          inkColor(raster, scale, w.r, bg, local: d.$3),
          underline: d.$1,
          strike: d.$2,
          highlight: d.$3,
        );
      }
    }
    final body = bodySize > 0 ? bodySize : _median(words.map((w) => w.size));
    if (words.isEmpty) {
      return LPage(
        width: page.width,
        height: page.height,
        marginLeft: 36,
        marginTop: 36,
        marginRight: 36,
        marginBottom: 18,
        images: images,
      );
    }

    final content = _bounds(words);
    final ml = content.left.clamp(0, page.width / 3).toDouble();
    final mr = (page.width - content.right).clamp(0, page.width / 3).toDouble();
    final textLeft = ml, textRight = page.width - mr;
    final textW = math.max(textRight - textLeft, 20.0);

    // With the layout model: rows are read zone by zone in reading order
    // (columns left to right), so two-column pages are not mixed line by
    // line, and each row knows the zone (title, text, table...) it is in.
    final zoneOfRow = <int>[];
    final labelOfRow = <String>[];
    final bandOfRow = <int>[];
    final colOfRow = <int>[];
    final zoned = layout.isNotEmpty;
    final allRows =
        zoned
            ? zonedRows(
              words,
              layout,
              textLeft: textLeft,
              textRight: textRight,
              zoneOfRow: zoneOfRow,
              labelOfRow: labelOfRow,
              bandOfRow: bandOfRow,
              colOfRow: colOfRow,
            )
            : rows(words);
    // v1.0.20: side-by-side column bands become Word columns. A band only
    // counts when every column holds 2+ lines of text and it is not part
    // of a model table; its column x-ranges give the Word column widths.
    final colRange = <int, List<(double, double)>>{};
    if (zoned) {
      final byBand = <int, Map<int, List<int>>>{};
      for (var r = 0; r < allRows.length; r++) {
        if (bandOfRow[r] < 0) continue;
        (byBand[bandOfRow[r]] ??= {}).putIfAbsent(colOfRow[r], () => []).add(r);
      }
      for (final e in byBand.entries) {
        final cols = e.value.keys.toList()..sort();
        final ok =
            cols.length >= 2 &&
            cols.every(
              (c) =>
                  e.value[c]!.length >= 2 &&
                  e.value[c]!.every((r) => labelOfRow[r] != 'table'),
            );
        if (!ok) {
          for (final rs in e.value.values) {
            for (final r in rs) {
              bandOfRow[r] = -1;
            }
          }
          continue;
        }
        colRange[e.key] = [
          for (final c in cols)
            () {
              final b = _bounds([for (final r in e.value[c]!) ...allRows[r]]);
              return (b.left, b.right);
            }(),
        ];
        // Columns are numbered 0..n-1 in left-to-right order.
        for (var i = 0; i < cols.length; i++) {
          for (final r in e.value[cols[i]]!) {
            colOfRow[r] = i;
          }
        }
      }
    }
    int bandAt(int r) => zoned ? bandOfRow[r] : -1;
    // Text left/right for a row: its Word column inside a column band.
    (double, double) xr(int r) {
      final b = bandAt(r);
      if (b < 0) return (textLeft, textRight);
      final rs = colRange[b]!;
      final c = colOfRow[r];
      final left = c == 0 ? textLeft : rs[c].$1;
      final right = c == rs.length - 1 ? textRight : rs[c].$2;
      return (left, right);
    }

    bool inTable(int r) => zoned && labelOfRow[r] == 'table';
    bool sameZone(int a, int b) =>
        !zoned ||
        (zoneOfRow[a] == zoneOfRow[b] &&
            bandOfRow[a] == bandOfRow[b] &&
            colOfRow[a] == colOfRow[b]);
    final rowCells = allRows.map(cells).toList();

    // Tables: runs of 2+ consecutive rows whose cells fall into the same
    // 2+ column bands.
    final tableOf = List<int>.filled(allRows.length, -1);
    final tables = <(int, int, List<(double, double)>)>[];
    var i = 0;
    while (i < allRows.length) {
      if (rowCells[i].length < 2 && !inTable(i)) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < allRows.length &&
          sameZone(i, j) &&
          (rowCells[j].length >= 2 || inTable(j))) {
        final prevB = _bounds(allRows[j - 1]);
        final curB = _bounds(allRows[j]);
        if (!inTable(j) && curB.top - prevB.bottom > prevB.height * 2.5) {
          break;
        }
        j++;
      }
      if (j - i >= 2) {
        // In a model table zone, rows with one cell (a merged header) are
        // placed by position; outside one, the old rule needs 3 columns
        // and 3 rows so two-column text is never turned into a table.
        final multi = [
          for (var k = i; k < j; k++)
            if (rowCells[k].length >= 2) rowCells[k],
        ];
        final bands =
            inTable(i)
                ? (multi.length >= 2
                    ? _columns(multi)
                    : const <(double, double)>[])
                : _columns([for (var k = i; k < j; k++) rowCells[k]]);
        final ok = !zoned || inTable(i) || (bands.length >= 3 && j - i >= 3);
        if (bands.length >= 2 && ok) {
          for (var k = i; k < j; k++) {
            tableOf[k] = tables.length;
          }
          tables.add((i, j, bands));
        }
      }
      i = j;
    }

    final thin = regions.where((r) => r.thin).toList();
    final firstTop = _bounds(allRows.first).top;
    final mt = firstTop.clamp(0, page.height / 2).toDouble();
    var cursor = mt; // y where the next block starts in Word
    // Column bands: blocks of each column, the cursor where the band
    // starts and the lowest point any of its columns reached.
    var curBand = -1, curCol = -1;
    var bandTop = 0.0, bandBottom = 0.0;
    var colBlocks = <List<LBlock>>[];
    final pageBlocks = <LBlock>[];
    void closeBand() {
      if (curBand < 0) return;
      bandBottom = math.max(bandBottom, cursor);
      final rs = colRange[curBand]!;
      final starts = <double>[
        for (var c = 0; c < rs.length; c++) c == 0 ? textLeft : rs[c].$1,
      ];
      final ends = <double>[
        for (var c = 0; c < rs.length; c++)
          c == rs.length - 1 ? textRight : rs[c].$2,
      ];
      final widths = <double>[];
      final gaps = <double>[];
      for (var c = 0; c < rs.length; c++) {
        final end =
            c == rs.length - 1 ? textRight : math.max(ends[c], starts[c] + 36);
        widths.add(math.max(end - starts[c], 36));
        if (c < rs.length - 1) {
          gaps.add(math.max(starts[c + 1] - end, 6));
        }
      }
      // Word's columns fill exactly the text width.
      final total =
          widths.fold<double>(0, (a, b) => a + b) +
          gaps.fold<double>(0, (a, b) => a + b);
      final k = textW / total;
      pageBlocks.add(
        LColumns(
          [for (final c in colBlocks) c],
          [for (final w in widths) w * k],
          [for (final g in gaps) g * k],
        ),
      );
      cursor = bandBottom;
      curBand = -1;
      curCol = -1;
      colBlocks = [];
    }

    var ri = 0;
    while (ri < allRows.length) {
      final band = bandAt(ri);
      if (band != curBand) {
        closeBand();
        if (band >= 0) {
          curBand = band;
          bandTop = cursor;
          bandBottom = cursor;
          colBlocks = [
            for (var c = 0; c < colRange[band]!.length; c++) <LBlock>[],
          ];
        }
      }
      if (band >= 0 && colOfRow[ri] != curCol) {
        bandBottom = math.max(bandBottom, cursor);
        cursor = bandTop;
        curCol = colOfRow[ri];
      }
      final blocks = band >= 0 ? colBlocks[curCol] : pageBlocks;
      final (rowLeft, rowRight) = xr(ri);
      if (tableOf[ri] >= 0) {
        final (a, b, bands) = tables[tableOf[ri]];
        final tb = _bounds([for (var k = a; k < b; k++) ...allRows[k]]);
        final widths = <double>[];
        // Each column starts where its text starts (cell padding 2pt).
        for (var c = 0; c < bands.length; c++) {
          final start = bands[c].$1 - 2;
          final end =
              c == bands.length - 1 ? bands[c].$2 + 4 : bands[c + 1].$1 - 2;
          widths.add(math.max(end - start, 12));
        }
        final tRows = <List<List<LRun>>>[];
        final heights = <double>[];
        for (var k = a; k < b; k++) {
          final row = List<List<LRun>>.generate(bands.length, (_) => []);
          for (final cellWords in rowCells[k]) {
            final cb = _bounds(cellWords);
            var col = 0;
            for (var c = 0; c < bands.length; c++) {
              if (cb.center.dx >= bands[c].$1 - 2) col = c;
            }
            if (row[col].isNotEmpty) row[col].add(const LRun(' '));
            row[col].addAll(_runs(cellWords, colors));
          }
          tRows.add(row);
          final rb = _bounds(allRows[k]);
          final next = k + 1 < b ? _bounds(allRows[k + 1]).top : rb.bottom + 2;
          heights.add(math.max(next - rb.top, rb.height + 2));
        }
        final borders =
            thin.where((t) => t.r.overlaps(tb.inflate(4))).length >= 2;
        blocks.add(
          LTable(
            widths,
            tRows,
            spaceBefore: math.max(0, tb.top - cursor),
            indentLeft: math.max(0, bands.first.$1 - rowLeft - 2),
            borders: borders,
            rowHeights: heights,
          ),
        );
        cursor = tb.top + heights.fold<double>(0, (s, h) => s + h);
        ri = b;
        continue;
      }
      // Paragraph: this row and the following rows that continue it.
      final lines = <List<PWord>>[allRows[ri]];
      var k = ri + 1;
      while (k < allRows.length && tableOf[k] < 0) {
        if (!sameZone(k - 1, k)) break;
        if (!_continues(lines, allRows[k], rowLeft, rowRight)) break;
        lines.add(allRows[k]);
        k++;
      }
      final para = _paragraph(
        lines,
        colors,
        bodySize: body,
        textLeft: rowLeft,
        textRight: rowRight,
        textW: math.max(rowRight - rowLeft, 20.0),
        cursor: cursor,
        pageRightMargin: band >= 0 ? rowLeft : mr,
        headingHint:
            !zoned
                ? 0
                : labelOfRow[ri] == 'doc_title'
                ? 1
                : labelOfRow[ri] == 'paragraph_title'
                ? 4
                : 0,
      );
      blocks.add(para.$1);
      cursor = para.$2;
      ri = k;
    }
    closeBand();

    return LPage(
      width: page.width,
      height: page.height,
      marginLeft: ml,
      marginTop: mt,
      marginRight: mr,
      marginBottom: math.min(18, math.max(0, page.height - content.bottom)),
      blocks: pageBlocks,
      images: images,
    );
  }

  /// Rows of [words] read zone by zone: every word goes to the smallest
  /// model box holding its centre (words outside every box become one zone
  /// per line), and zones are read in order: top to bottom, and side by
  /// side zones column by column, left to right. Fills [zoneOfRow] and
  /// [labelOfRow] with each returned row's zone and its label.
  static List<List<PWord>> zonedRows(
    List<PWord> words,
    List<LBox> layout, {
    required double textLeft,
    required double textRight,
    required List<int> zoneOfRow,
    required List<String> labelOfRow,
    List<int>? bandOfRow,
    List<int>? colOfRow,
  }) {
    var boxes = layout.where((b) => !b.isFigure).toList();
    // A box mostly inside a bigger one (a list item inside its text block,
    // a cell inside its table) is part of it: read with the bigger box so
    // its lines keep their order. Titles stay their own zone.
    double area(Rect r) => math.max(r.width, 0) * math.max(r.height, 0);
    boxes = [
      for (final b in boxes)
        if (b.isTitle ||
            !boxes.any(
              (o) =>
                  !identical(o, b) &&
                  !o.isTitle &&
                  area(o.r) > area(b.r) &&
                  area(o.r.intersect(b.r)) >= area(b.r) * 0.8,
            ))
          b,
    ];
    final zoneWords = List.generate(boxes.length, (_) => <PWord>[]);
    final orphans = <PWord>[];
    for (final w in words) {
      var best = -1;
      var bestArea = double.infinity;
      for (var i = 0; i < boxes.length; i++) {
        final r = boxes[i].r.inflate(2);
        if (!r.contains(w.r.center)) continue;
        final a = r.width * r.height;
        if (a < bestArea) {
          bestArea = a;
          best = i;
        }
      }
      if (best < 0) {
        orphans.add(w);
      } else {
        zoneWords[best].add(w);
      }
    }
    final zones = <(Rect, String, List<PWord>)>[
      for (var i = 0; i < boxes.length; i++)
        if (zoneWords[i].isNotEmpty)
          (_bounds(zoneWords[i]), boxes[i].label, zoneWords[i]),
      for (final row in rows(orphans)) (_bounds(row), 'text', row),
    ];
    final bandOf = List<int>.filled(zones.length, -1);
    final colOf = List<int>.filled(zones.length, -1);
    final order = readingOrder(
      [for (final z in zones) z.$1],
      textLeft: textLeft,
      textRight: textRight,
      bandOf: bandOf,
      colOf: colOf,
    );
    final out = <List<PWord>>[];
    for (final zi in order) {
      for (final row in rows(zones[zi].$3)) {
        out.add(row);
        zoneOfRow.add(zi);
        labelOfRow.add(zones[zi].$2);
        bandOfRow?.add(bandOf[zi]);
        colOfRow?.add(colOf[zi]);
      }
    }
    return out;
  }

  /// Reading order of zone boxes: wide zones (over 55% of the text width)
  /// split the page into bands; inside a band, zones that overlap
  /// horizontally form a column, columns go left to right and each column
  /// top to bottom.
  static List<int> readingOrder(
    List<Rect> zones, {
    required double textLeft,
    required double textRight,
    List<int>? bandOf,
    List<int>? colOf,
  }) {
    var bands = 0;
    final width = math.max(textRight - textLeft, 1.0);
    final byTop = List<int>.generate(zones.length, (i) => i)
      ..sort((a, b) => zones[a].top.compareTo(zones[b].top));
    final out = <int>[];
    var band = <int>[];
    void flush() {
      if (band.isEmpty) return;
      // Columns: union of zones whose x-ranges overlap.
      final cols = <List<int>>[];
      final sorted = [...band]
        ..sort((a, b) => zones[a].left.compareTo(zones[b].left));
      final colRight = <double>[];
      for (final z in sorted) {
        final r = zones[z];
        var placed = false;
        for (var c = 0; c < cols.length; c++) {
          final overlap = math.min(colRight[c], r.right) - r.left;
          if (overlap > math.min(r.width, 40) * 0.3) {
            cols[c].add(z);
            colRight[c] = math.max(colRight[c], r.right);
            placed = true;
            break;
          }
        }
        if (!placed) {
          cols.add([z]);
          colRight.add(r.right);
        }
      }
      if (cols.length >= 2) bands++;
      for (var ci = 0; ci < cols.length; ci++) {
        final c =
            cols[ci]..sort((a, b) => zones[a].top.compareTo(zones[b].top));
        out.addAll(c);
        if (cols.length >= 2) {
          for (final z in c) {
            bandOf?[z] = bands - 1;
            colOf?[z] = ci;
          }
        }
      }
      band = [];
    }

    // A zone no other zone sits beside (a centred author line, a short
    // heading across the page) also splits the page like a wide zone.
    bool alone(int z) {
      final r = zones[z];
      for (var o = 0; o < zones.length; o++) {
        if (o == z) continue;
        final q = zones[o];
        final vy = math.min(r.bottom, q.bottom) - math.max(r.top, q.top);
        if (vy > math.min(r.height, q.height) * 0.3) return false;
      }
      return true;
    }

    for (final z in byTop) {
      if (zones[z].width > width * 0.55 || alone(z)) {
        flush();
        out.add(z);
      } else {
        band.add(z);
      }
    }
    flush();
    return out;
  }

  /// Column bands of table rows: the x-intervals cells cover, merged where
  /// they overlap, so left, right and centred columns all line up.
  static List<(double, double)> _columns(List<List<List<PWord>>> rows) {
    final spans = <(double, double)>[];
    for (final row in rows) {
      for (final c in row) {
        final b = _bounds(c);
        spans.add((b.left, b.right));
      }
    }
    spans.sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(double, double)>[];
    for (final s in spans) {
      if (merged.isNotEmpty && s.$1 <= merged.last.$2 + 3) {
        final m = merged.removeLast();
        merged.add((m.$1, math.max(m.$2, s.$2)));
      } else {
        merged.add(s);
      }
    }
    // Every row must use at least two of the bands.
    for (final row in rows) {
      final used = <int>{};
      for (final c in row) {
        final cx = _bounds(c).center.dx;
        for (var i = 0; i < merged.length; i++) {
          if (cx >= merged[i].$1 - 1 && cx <= merged[i].$2 + 1) used.add(i);
        }
      }
      if (used.length < 2) return const [];
    }
    return merged;
  }

  static final _bullet = RegExp(r'^([•▪◦●■\-–*]|\d{1,3}[.)]|[a-zA-Z][.)])$');

  /// Whether [next] continues the paragraph made of [lines].
  static bool _continues(
    List<List<PWord>> lines,
    List<PWord> next,
    double textLeft,
    double textRight,
  ) {
    final prev = lines.last;
    final pb = _bounds(prev), nb = _bounds(next);
    final pSize = _median(prev.map((w) => w.size));
    final nSize = _median(next.map((w) => w.size));
    if ((pSize - nSize).abs() > 1.2) return false;
    final pBold = prev.every((w) => w.bold), nBold = next.every((w) => w.bold);
    if (pBold != nBold) return false;
    final gap = nb.top - pb.bottom;
    if (gap > pb.height * 0.8 || gap < -pb.height * 0.5) return false;
    if (_bullet.hasMatch(next.first.text)) return false;
    // A short previous line ends its paragraph (unless the text is centred).
    final width = textRight - textLeft;
    final centred =
        ((pb.left - textLeft) - (textRight - pb.right)).abs() < width * 0.04 &&
        pb.left - textLeft > width * 0.05;
    // (shorter than the line after it by a good margin).
    if (!centred && pb.right < nb.right - width * 0.15) return false;
    // Left edges: the same, or the first line indented.
    final bodyLeft = lines.length > 1 ? _bounds(lines[1]).left : nb.left;
    if ((nb.left - bodyLeft).abs() > pSize * 0.8 && !centred) return false;
    return true;
  }

  /// A paragraph for [lines]; returns it and the y where it ends.
  static (LPara, double) _paragraph(
    List<List<PWord>> lines,
    Map<PWord, Ink> colors, {
    double bodySize = 0,
    required double textLeft,
    required double textRight,
    required double textW,
    required double cursor,
    double pageRightMargin = 0,
    int headingHint = 0,
  }) {
    final boxes = lines.map(_bounds).toList();
    final size = _median(lines.expand((l) => l).map((w) => w.size));
    final first = boxes.first;
    final left =
        boxes.length > 1
            ? boxes.skip(1).map((b) => b.left).reduce(math.min)
            : first.left;
    final centre = (textLeft + textRight) / 2;
    final tol = math.max(4.0, textW * 0.02);
    String align = 'left';
    final pageCentre = (textRight + pageRightMargin) / 2; // page width / 2
    bool centredOn(double c) =>
        boxes.every((b) => (b.center.dx - c).abs() < textW * 0.03);
    double? centreAt;
    if (boxes.every((b) => b.left - textLeft > textW * 0.05)) {
      if (centredOn(centre)) {
        centreAt = centre;
      } else if (centredOn(pageCentre)) {
        centreAt = pageCentre;
      }
    }
    if (centreAt != null) {
      align = 'center';
    } else if (boxes.every((b) => (b.right - textRight).abs() < tol) &&
        boxes.any((b) => b.left - textLeft > textW * 0.1)) {
      align = 'right';
    } else if (boxes.length >= 2 &&
        boxes
            .take(boxes.length - 1)
            .every((b) => (b.right - textRight).abs() < tol)) {
      align = 'both';
    }
    final rtl = lines
        .expand((l) => l)
        .any(
          (w) => RegExp(
            r'[\u0590-\u06FF\u0750-\u077F\uFB50-\uFEFF]',
          ).hasMatch(w.text),
        );
    double pitch;
    if (boxes.length >= 2) {
      final deltas = <double>[
        for (var i = 1; i < boxes.length; i++) boxes[i].top - boxes[i - 1].top,
      ];
      pitch = _median(deltas);
    } else {
      pitch = math.max(first.height, size) * 1.2;
    }
    pitch = pitch.clamp(size * 0.9, size * 4);
    // Word puts the extra leading above the text in an exact-height line.
    final top = first.top - math.max(0, pitch - first.height) * 0.8;
    final before = math.max(0.0, top - cursor);

    // A list item: the bullet / number becomes a Word list label.
    String? listKind;
    var listStart = 1;
    double? labelLeft, textStart;
    final firstWords = lines.first;
    if (firstWords.length >= 2 && _bullet.hasMatch(firstWords.first.text)) {
      final t = firstWords.first.text;
      final num = RegExp(r'^(\d{1,3})[.)]$').firstMatch(t);
      if (num != null) {
        listKind = 'decimal';
        listStart = int.parse(num[1]!);
      } else if (!RegExp(r'^[a-zA-Z][.)]$').hasMatch(t)) {
        listKind = 'bullet';
      }
      if (listKind != null) {
        labelLeft = firstWords.first.r.left;
        textStart = firstWords[1].r.left;
      }
    }
    final runs = <LRun>[];
    final tabs = <double>{};
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) runs.add(LRun.lineBreak);
      var line = lines[i];
      if (i == 0 && listKind != null) line = line.sublist(1);
      final cs = cells(line);
      for (var c = 0; c < cs.length; c++) {
        if (c > 0) {
          runs.add(const LRun('\t'));
          tabs.add(math.max(0, _bounds(cs[c]).left - textLeft));
        }
        runs.addAll(_runs(cs[c], colors));
      }
    }
    // Heading level by size against the body text (short paragraphs only).
    var heading = 0;
    final chars = lines.fold<int>(
      0,
      (a, l) => a + l.fold<int>(0, (b, w) => b + w.text.length),
    );
    if (bodySize > 0 && lines.length <= 3 && chars <= 200 && listKind == null) {
      final ratio = size / bodySize;
      final allBold = lines.every((l) => l.every((w) => w.bold));
      final text = lines.last.last.text;
      if (ratio >= 1.7) {
        heading = 1;
      } else if (ratio >= 1.32) {
        heading = 2;
      } else if (ratio >= 1.12) {
        heading = 3;
      } else if (allBold &&
          lines.length == 1 &&
          chars <= 80 &&
          ratio >= 0.95 &&
          !RegExp(r'[.,;:]$').hasMatch(text)) {
        heading = 4;
      }
    }
    // The layout model marked it a title: a heading even when it is set in
    // the body size (Heading 4 = one level below the sized headings).
    // (Only for lines that look like a title too: bold or larger than the
    // body; a plain body-size line the model calls a title stays text.)
    final looksTitle =
        lines.every((l) => l.every((w) => w.bold)) ||
        (bodySize > 0 && size >= bodySize * 1.05);
    if (heading == 0 &&
        headingHint > 0 &&
        looksTitle &&
        listKind == null &&
        chars <= 200) {
      heading =
          headingHint == 1 && bodySize > 0 && size < bodySize * 1.12
              ? 4
              : headingHint;
    }
    // Word centres between the indents: shift them so the centre lands
    // where it was (the page's centre when the margins are uneven).
    final shift = centreAt == null ? 0.0 : 2 * (centreAt - centre);
    final indentLeft =
        align == 'center'
            ? math.max(0.0, shift)
            : align == 'right'
            ? 0.0
            : math.max(0.0, left - textLeft);
    var firstLine =
        align == 'center' || align == 'right'
            ? 0.0
            : first.left - textLeft - indentLeft;
    var listIndent = indentLeft;
    if (listKind != null && textStart != null && labelLeft != null) {
      // Text at the hanging indent, the label where it was.
      listIndent = math.max(0.0, textStart - textLeft);
      firstLine = -(textStart - labelLeft);
    }
    // A little room on the right so a slightly wider substitute font does
    // not wrap a line that fitted in the PDF (not for justified text, which
    // would stretch into it).
    final slack = align == 'both' ? 0.0 : math.min(14.0, textW * 0.03);
    return (
      LPara(
        _mergeRuns(runs),
        align: rtl && align == 'left' ? 'right' : align,
        indentLeft: listKind != null ? listIndent : indentLeft,
        indentRight:
            align == 'center'
                ? (shift == 0 ? -slack : math.max(0.0, -shift))
                : (align == 'left' ? -slack : 0),
        firstLine: firstLine,
        spaceBefore: before,
        line: pitch,
        tabs: (tabs.toList()..sort()),
        rtl: rtl,
        heading: heading,
        listKind: listKind,
        listStart: listStart,
        listLevel:
            labelLeft == null
                ? 0
                : ((labelLeft - textLeft) / 18).floor().clamp(0, 4),
        listRestart: listKind == 'decimal' && listStart == 1,
      ),
      math.max(top, cursor) + pitch * lines.length,
    );
  }

  /// Runs for the words of one cell or line: words with the same look
  /// become one run, separated by spaces.
  static List<LRun> _runs(List<PWord> ws, Map<PWord, Ink> colors) {
    final out = <LRun>[];
    for (var i = 0; i < ws.length; i++) {
      final w = ws[i];
      final ink = colors[w];
      // The space before a word is underlined / struck only when the word
      // before it is too (so the line runs on between them).
      final prev = i == 0 ? null : colors[ws[i - 1]];
      if (i > 0) {
        final u = (ink?.underline ?? false) && (prev?.underline ?? false);
        final st = (ink?.strike ?? false) && (prev?.strike ?? false);
        final hl =
            ink?.highlight != null && prev?.highlight == ink?.highlight
                ? ink?.highlight
                : null;
        out.add(
          LRun(
            ' ',
            font: mapFont(w.font),
            size: (w.size * 2).round() / 2,
            bold: w.bold,
            italic: w.italic,
            color: ink?.color,
            underline: u,
            strike: st,
            highlight: hl,
          ),
        );
      }
      out.add(
        LRun(
          w.text,
          font: mapFont(w.font),
          size: (w.size * 2).round() / 2,
          bold: w.bold,
          italic: w.italic,
          color: ink?.color,
          underline: ink?.underline ?? false,
          strike: ink?.strike ?? false,
          highlight: ink?.highlight,
        ),
      );
    }
    return _mergeRuns(out);
  }

  static List<LRun> _mergeRuns(List<LRun> runs) {
    final out = <LRun>[];
    for (final r in runs) {
      final last = out.isEmpty ? null : out.last;
      final plainSpace =
          r.text == ' ' &&
          !r.underline &&
          !r.strike &&
          r.highlight == null &&
          last != null &&
          !last.underline &&
          !last.strike &&
          last.highlight == null;
      if (last != null &&
          (r.text == '\t' ||
              r.text == '\n' ||
              plainSpace ||
              last.sameLook(r))) {
        out[out.length - 1] = last.withText(last.text + r.text);
      } else {
        out.add(r);
      }
    }
    return out;
  }

  /// Underline, strikethrough and highlight of a word, read from the
  /// rendered page: a line of ink under the baseline or through the middle
  /// of the word, and a background colour behind the word that is not the
  /// page's.
  ///
  /// A line only counts as an underline when it ends with the text: [row]
  /// holds the other words on the word's line, and an underlined phrase may
  /// run on under its neighbours, but a line that carries on past the
  /// phrase (under empty space or into other cells) is a table border or a
  /// rule, not an underline.
  static (bool, bool, int?) decorations(
    img.Image im,
    double scale,
    PWord w,
    int bg, {
    List<PWord> row = const [],
  }) {
    if (w.rotated) return (false, false, null);
    final x0 = (w.r.left * scale).ceil() + 1;
    final x1 = math.min(im.width - 1, (w.r.right * scale).floor() - 1);
    if (x1 - x0 < 6) return (false, false, null);
    final top = math.max(0, (w.r.top * scale).floor());
    final bottom = math.min(im.height - 1, (w.r.bottom * scale).ceil());
    final below = math.min(
      im.height - 1,
      (w.r.bottom * scale + w.size * 0.2 * scale).ceil(),
    );
    if (bottom - top < 3) return (false, false, null);
    // Background behind the word.
    final counts = <int, int>{};
    var total = 0;
    for (var y = top; y <= bottom; y += 1) {
      for (var x = x0; x <= x1; x += 2) {
        final p = im.getPixel(x, y);
        final key =
            ((p.r.toInt() >> 4) << 8) |
            ((p.g.toInt() >> 4) << 4) |
            (p.b.toInt() >> 4);
        counts[key] = (counts[key] ?? 0) + 1;
        total++;
      }
    }
    int? highlight;
    if (counts.isNotEmpty) {
      final mode = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
      final c =
          (((mode.key >> 8) & 0xF) * 17) << 16 |
          (((mode.key >> 4) & 0xF) * 17) << 8 |
          ((mode.key & 0xF) * 17);
      final lum =
          0.3 * ((c >> 16) & 0xFF) +
          0.59 * ((c >> 8) & 0xFF) +
          0.11 * (c & 0xFF);
      if (mode.value > total * 0.45 &&
          _dist((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF, bg) > 60 &&
          lum > 90) {
        highlight = c;
      }
    }
    final local = highlight ?? bg;
    double runAt(int y, int a, int z) {
      var best = 0, cur = 0, gap = 0;
      for (var x = a; x <= z; x++) {
        final p = im.getPixel(x, y);
        if (_dist(p.r, p.g, p.b, local) > 90) {
          cur += 1 + gap;
          gap = 0;
          if (cur > best) best = cur;
        } else if (cur > 0 && gap < 1) {
          gap++;
        } else {
          cur = 0;
          gap = 0;
        }
      }
      return best / (z - a + 1);
    }

    bool inkAt(int x, int y) {
      if (x < 0 || x >= im.width) return false;
      final p = im.getPixel(x, y);
      return _dist(p.r, p.g, p.b, local) > 90;
    }

    final em = w.size * scale;
    final baseline = (w.r.bottom * scale) - em * 0.21;
    // The phrase the word belongs to: neighbours on the same line closer
    // than about a word space, chained left and right.
    var pl = w.r.left, pr = w.r.right;
    final gapPt = w.size * 0.9;
    final others = [
      for (final o in row)
        if (!identical(o, w) &&
            !o.rotated &&
            o.r.top < w.r.bottom &&
            o.r.bottom > w.r.top)
          o,
    ];
    for (var grew = true; grew;) {
      grew = false;
      for (final o in others) {
        if (o.r.right > pr && o.r.left <= pr + gapPt) {
          pr = o.r.right;
          grew = true;
        }
        if (o.r.left < pl && o.r.right >= pl - gapPt) {
          pl = o.r.left;
          grew = true;
        }
      }
    }
    // How far the ink of row y reaches from the word, allowing 1px gaps.
    (int, int) reach(int y) {
      var a = x0, z = x1;
      while (a - 1 >= 0 && (inkAt(a - 1, y) || inkAt(a - 2, y))) {
        a--;
      }
      while (z + 1 < im.width && (inkAt(z + 1, y) || inkAt(z + 2, y))) {
        z++;
      }
      return (a, z);
    }

    final tol = em * 0.8;
    var underline = false, strike = false;
    for (var y = (baseline - em * 0.02).floor(); y <= below; y++) {
      if (y < 0 || y >= im.height) continue;
      if (runAt(y, x0, x1) >= 0.92) {
        final (a, z) = reach(y);
        if (a < pl * scale - tol || z > pr * scale + tol) {
          // Carries on past the text: a border or rule. Keep looking
          // (a real underline sits closer to the baseline).
          continue;
        }
        underline = true;
        break;
      }
    }
    for (
      var y = (baseline - em * 0.42).floor();
      y <= (baseline - em * 0.16).ceil();
      y++
    ) {
      if (y < 0 || y >= im.height) continue;
      if (runAt(y, x0, x1) >= 0.94) {
        strike = true;
        break;
      }
    }
    return (underline, strike, highlight);
  }

  static double _median(Iterable<double> xs) {
    final l = xs.toList()..sort();
    if (l.isEmpty) return 11;
    return l[l.length ~/ 2];
  }
}
