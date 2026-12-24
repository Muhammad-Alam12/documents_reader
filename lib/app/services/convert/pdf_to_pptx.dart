import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:image/image.dart' as img;

import '../office/pptx_writer.dart';
import 'pdf_layout.dart';

/// How PDF -> PowerPoint builds each slide.
enum PdfSlideMode {
  /// The page as the slide's picture with its text taken out, and the
  /// text on top as editable text boxes in the same fonts, sizes, colours
  /// and places: looks like the page, text can be edited.
  layered,

  /// Only editable content: text boxes plus the page's pictures cut out
  /// and placed where they were, on the page's background colour.
  editable,

  /// Each page as one picture (exactly like the PDF, nothing editable).
  picture,
}

/// Input for one slide in a background isolate.
class SlideJob {
  final PPage page;
  final Uint8List? png;
  final PdfSlideMode mode;
  const SlideJob(this.page, this.png, this.mode);
}

class PdfToPptx {
  PdfToPptx._();

  /// One slide (run in a background isolate).
  static PptxSlide buildSlide(SlideJob job) {
    final page = job.page;
    img.Image? raster;
    if (job.png != null) {
      try {
        final decoded = img.decodePng(job.png!);
        // v1.0.16: Android renders PDF pages with a transparent background
        // (pages without their own white fill, e.g. made from Word or
        // Excel). JPEG has no alpha, so those pixels became black: black
        // slides with black text. Flatten onto white first.
        raster = decoded == null ? null : onWhite(decoded);
      } catch (_) {}
    }
    final scale = raster == null ? 0.0 : raster.width / page.width;
    final words =
        page.words
            .where((w) => w.text.trim().isNotEmpty && !w.rotated)
            .toList();
    if (job.mode == PdfSlideMode.picture ||
        page.turned ||
        (raster != null && words.isEmpty)) {
      return PptxSlide(pictures: [if (raster != null) _full(raster, page)]);
    }
    final bg = raster == null ? 0xFFFFFF : PdfLayout.backgroundOf(raster);
    final inks = <PWord, Ink>{};
    if (raster != null) {
      for (final w in words) {
        final d = PdfLayout.decorations(raster, scale, w, bg);
        inks[w] = Ink(
          PdfLayout.inkColor(raster, scale, w.r, bg, local: d.$3),
          underline: d.$1,
          strike: d.$2,
          highlight: d.$3,
        );
      }
    }
    final texts = _boxes(words, inks);
    final pictures = <PptxPicture>[];
    if (raster != null && job.mode == PdfSlideMode.layered) {
      // Take the text out of the picture: each word's box is filled with
      // the colour around it (so highlights and panels stay).
      final clean = img.Image.from(raster);
      for (final w in page.words) {
        if (w.rotated) continue;
        final r = w.r.inflate(0.8);
        final x0 = (r.left * scale).floor().clamp(0, clean.width - 1);
        final x1 = (r.right * scale).ceil().clamp(0, clean.width - 1);
        final y0 = (r.top * scale).floor().clamp(0, clean.height - 1);
        final y1 = (r.bottom * scale).ceil().clamp(0, clean.height - 1);
        final fill = _around(raster, x0, y0, x1, y1);
        img.fillRect(
          clean,
          x1: x0,
          y1: y0,
          x2: x1,
          y2: y1,
          color: img.ColorRgb8(
            (fill >> 16) & 0xFF,
            (fill >> 8) & 0xFF,
            fill & 0xFF,
          ),
        );
      }
      pictures.add(
        PptxPicture(
          Uint8List.fromList(img.encodeJpg(clean, quality: 88)),
          0,
          0,
          page.width,
          page.height,
          ext: 'jpeg',
          alt: 'Page background',
        ),
      );
    } else if (raster != null) {
      // Editable only: the pictures of the page cut out.
      List<Region> regs = const [];
      try {
        regs = PdfLayout.regions(raster, scale, page.words);
      } catch (_) {}
      for (final reg in regs.where((r) => !r.thin)) {
        final box = reg.r.inflate(1);
        final crop = img.copyCrop(
          raster,
          x: (box.left * scale).floor().clamp(0, raster.width - 1),
          y: (box.top * scale).floor().clamp(0, raster.height - 1),
          width: (box.width * scale).ceil().clamp(1, raster.width),
          height: (box.height * scale).ceil().clamp(1, raster.height),
        );
        final big = crop.width * crop.height > 250000;
        pictures.add(
          PptxPicture(
            Uint8List.fromList(
              big ? img.encodeJpg(crop, quality: 88) : img.encodePng(crop),
            ),
            box.left,
            box.top,
            box.width,
            box.height,
            ext: big ? 'jpeg' : 'png',
            alt: 'Picture',
          ),
        );
      }
    }
    return PptxSlide(
      background:
          job.mode == PdfSlideMode.editable && bg != 0xFFFFFF ? bg : null,
      pictures: pictures,
      texts: texts,
    );
  }

  /// [im] composited onto opaque white (RGB, no alpha). Returns [im]
  /// itself when it has no alpha channel.
  static img.Image onWhite(img.Image im) {
    if (!im.hasAlpha) return im;
    final out = img.Image(width: im.width, height: im.height, numChannels: 3);
    final maxA = im.maxChannelValue.toDouble();
    for (final p in im) {
      final a = (p.a.toDouble() / maxA).clamp(0.0, 1.0);
      int ch(num c) =>
          (c.toDouble() * 255 / maxA * a + 255 * (1 - a)).round().clamp(0, 255);
      out.setPixelRgb(p.x, p.y, ch(p.r), ch(p.g), ch(p.b));
    }
    return out;
  }

  static PptxPicture _full(img.Image raster, PPage page) => PptxPicture(
    Uint8List.fromList(img.encodeJpg(raster, quality: 85)),
    0,
    0,
    page.width,
    page.height,
    ext: 'jpeg',
    alt:
        page.plainText.length > 1000
            ? '${page.plainText.substring(0, 1000)}…'
            : page.plainText,
  );

  /// The usual colour just outside a box (median of its border pixels).
  static int _around(img.Image im, int x0, int y0, int x1, int y1) {
    final rs = <int>[], gs = <int>[], bs = <int>[];
    void add(int x, int y) {
      if (x < 0 || y < 0 || x >= im.width || y >= im.height) return;
      final p = im.getPixel(x, y);
      rs.add(p.r.toInt());
      gs.add(p.g.toInt());
      bs.add(p.b.toInt());
    }

    final step = math.max(1, (x1 - x0) ~/ 12);
    for (var x = x0 - 1; x <= x1 + 1; x += step) {
      add(x, y0 - 2);
      add(x, y1 + 2);
    }
    for (var y = y0; y <= y1; y += math.max(1, (y1 - y0) ~/ 4)) {
      add(x0 - 2, y);
      add(x1 + 2, y);
    }
    if (rs.isEmpty) return 0xFFFFFF;
    int med(List<int> l) => (l..sort())[l.length ~/ 2];
    return (med(rs) << 16) | (med(gs) << 8) | med(bs);
  }

  /// Text boxes: the words of a line split where they are far apart, and
  /// lines below one another with the same left edge, size and spacing
  /// joined into one box.
  static List<PptxText> _boxes(List<PWord> words, Map<PWord, Ink> inks) {
    final frags = <_Frag>[];
    for (final row in PdfLayout.rows(words)) {
      for (final cell in PdfLayout.cells(row)) {
        var l = double.infinity,
            t = double.infinity,
            r = -double.infinity,
            b = -double.infinity;
        for (final w in cell) {
          l = math.min(l, w.r.left);
          t = math.min(t, w.r.top);
          r = math.max(r, w.r.right);
          b = math.max(b, w.r.bottom);
        }
        final sizes = cell.map((w) => w.size).toList()..sort();
        frags.add(
          _Frag(cell, Rect.fromLTRB(l, t, r, b), sizes[sizes.length ~/ 2]),
        );
      }
    }
    frags.sort(
      (a, b) =>
          a.r.top != b.r.top
              ? a.r.top.compareTo(b.r.top)
              : a.r.left.compareTo(b.r.left),
    );
    final used = List<bool>.filled(frags.length, false);
    final out = <PptxText>[];
    for (var i = 0; i < frags.length; i++) {
      if (used[i]) continue;
      used[i] = true;
      final group = [frags[i]];
      var last = frags[i];
      for (var j = i + 1; j < frags.length; j++) {
        if (used[j]) continue;
        final f = frags[j];
        final gap = f.r.top - last.r.bottom;
        if (gap > last.r.height * 0.9) {
          if (f.r.top > last.r.bottom + last.r.height * 3) break;
          continue;
        }
        if (gap < -last.r.height * 0.3) continue;
        final sameLeft =
            (f.r.left - last.r.left).abs() < math.max(3, last.size * 0.4);
        final sameCentre =
            (f.r.center.dx - last.r.center.dx).abs() <
            math.max(3, last.size * 0.5);
        if ((f.size - last.size).abs() > 1 || !(sameLeft || sameCentre))
          continue;
        group.add(f);
        used[j] = true;
        last = f;
      }
      var l = double.infinity,
          t = double.infinity,
          r = -double.infinity,
          b = -double.infinity;
      for (final g in group) {
        l = math.min(l, g.r.left);
        t = math.min(t, g.r.top);
        r = math.max(r, g.r.right);
        b = math.max(b, g.r.bottom);
      }
      var align = 'l';
      if (group.length > 1) {
        final lefts = group.map((g) => g.r.left);
        final spread = lefts.reduce(math.max) - lefts.reduce(math.min);
        if (spread > group.first.size * 0.6) {
          final centres = group.map((g) => g.r.center.dx);
          if (centres.reduce(math.max) - centres.reduce(math.min) <
              group.first.size * 0.6)
            align = 'ctr';
        }
      }
      double pitch = 0;
      if (group.length > 1) {
        final d = <double>[
          for (var k = 1; k < group.length; k++)
            group[k].r.top - group[k - 1].r.top,
        ]..sort();
        pitch = d[d.length ~/ 2];
      }
      final lines = <List<PptxRun>>[];
      for (final g in group) {
        final runs = <PptxRun>[];
        for (var k = 0; k < g.words.length; k++) {
          final w = g.words[k];
          final ink = inks[w];
          final run = PptxRun(
            k == 0 ? w.text : ' ${w.text}',
            font: PdfLayout.mapFont(w.font),
            size: (w.size * 2).round() / 2,
            bold: w.bold,
            italic: w.italic,
            underline: ink?.underline ?? false,
            strike: ink?.strike ?? false,
            color: ink?.color,
            highlight: ink?.highlight,
          );
          final prev = runs.isEmpty ? null : runs.last;
          if (prev != null &&
              prev.font == run.font &&
              prev.size == run.size &&
              prev.bold == run.bold &&
              prev.italic == run.italic &&
              prev.underline == run.underline &&
              prev.strike == run.strike &&
              prev.color == run.color &&
              prev.highlight == run.highlight) {
            runs[runs.length - 1] = PptxRun(
              prev.text + run.text,
              font: prev.font,
              size: prev.size,
              bold: prev.bold,
              italic: prev.italic,
              underline: prev.underline,
              strike: prev.strike,
              color: prev.color,
              highlight: prev.highlight,
            );
          } else {
            runs.add(run);
          }
        }
        lines.add(runs);
      }
      // The box starts a little above the words: PowerPoint puts the
      // baseline about 0.8 of the line below the top.
      final size = group.first.size;
      final lineH = pitch > 0 ? pitch : size * 1.2;
      final top = t - math.max(0, lineH - (group.first.r.height)) * 0.6;
      out.add(
        PptxText(
          l,
          top,
          (r - l) * 1.04 + 2,
          math.max(b - top, lineH * group.length),
          lines,
          align: align,
          lineSpacing: pitch > 0 ? pitch : 0,
        ),
      );
    }
    return out;
  }
}

class _Frag {
  final List<PWord> words;
  final Rect r;
  final double size;
  const _Frag(this.words, this.r, this.size);
}
