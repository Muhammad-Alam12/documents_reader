import 'dart:io';
import 'dart:typed_data';

import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'ttf_info.dart';

/// The open fonts bundled for conversions (SIL OFL, `assets/fonts/doc/`),
/// as bytes so they can be sent to a background isolate.
///
///  * Carlito: metric-compatible with Calibri (Word's default since 2007),
///  * Caladea: metric-compatible with Cambria,
///  * Noto Sans Mono: Unicode monospace text,
///  * Noto Sans / Noto Naskh Arabic / Noto Sans Devanagari: everything the
///    Latin fonts do not cover.
///
/// Arial / Helvetica, Times New Roman and Courier New text is set in the
/// PDF standard fonts Helvetica, Times and Courier, which have the same
/// widths, so lines break where they did in the original.
class DocFontKit {
  final Map<String, Uint8List> files;
  const DocFontKit(this.files);

  static const empty = DocFontKit({});

  /// Asset file of each key.
  static const assets = {
    'carlito-r': 'assets/fonts/doc/Carlito-Regular.ttf',
    'carlito-b': 'assets/fonts/doc/Carlito-Bold.ttf',
    'carlito-i': 'assets/fonts/doc/Carlito-Italic.ttf',
    'carlito-bi': 'assets/fonts/doc/Carlito-BoldItalic.ttf',
    'caladea-r': 'assets/fonts/doc/Caladea-Regular.ttf',
    'caladea-b': 'assets/fonts/doc/Caladea-Bold.ttf',
    'caladea-i': 'assets/fonts/doc/Caladea-Italic.ttf',
    'caladea-bi': 'assets/fonts/doc/Caladea-BoldItalic.ttf',
    'mono-r': 'assets/fonts/doc/NotoSansMono-Regular.ttf',
    'mono-b': 'assets/fonts/doc/NotoSansMono-Bold.ttf',
    'noto-r': 'assets/fonts/NotoSans-Regular.ttf',
    'arabic': 'assets/fonts/NotoNaskhArabic-Regular.ttf',
    'devanagari': 'assets/fonts/NotoSansDevanagari-Regular.ttf',
  };

  /// Loads the kit with [load] (the asset bundle in the app); missing
  /// files are skipped (the standard fonts still work).
  static Future<DocFontKit> loadWith(
    Future<Uint8List?> Function(String asset) load,
  ) async {
    final out = <String, Uint8List>{};
    for (final e in assets.entries) {
      try {
        final b = await load(e.value);
        if (b != null && b.isNotEmpty) out[e.key] = b;
      } catch (_) {}
    }
    return DocFontKit(out);
  }

  /// Reads the kit from the project folder (tests, tools).
  static DocFontKit fromProject([String root = '.']) {
    final out = <String, Uint8List>{};
    for (final e in assets.entries) {
      final f = File('$root/${e.value}');
      if (f.existsSync()) out[e.key] = f.readAsBytesSync();
    }
    return DocFontKit(out);
  }
}

/// Which bundled face a document font name is drawn with.
enum FaceClass { calibri, cambria, sans, serif, mono }

FaceClass classifyFont(String? family) {
  final n = (family ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
  if (n.isEmpty) return FaceClass.calibri;
  if (n.startsWith('calibri') ||
      n.startsWith('carlito') ||
      n.startsWith('candara') ||
      n.startsWith('corbel') ||
      n.startsWith('aptos') ||
      n.startsWith('selawik')) {
    return FaceClass.calibri;
  }
  if (n.startsWith('cambria') ||
      n.startsWith('caladea') ||
      n.startsWith('constantia') ||
      n.startsWith('georgia') ||
      n.startsWith('bookantiqua') ||
      n.startsWith('palatino') ||
      n.startsWith('sitka') ||
      n.startsWith('notoserif') ||
      n.startsWith('merriweather') ||
      n.startsWith('lora') ||
      n.startsWith('playfair')) {
    return FaceClass.cambria;
  }
  if (n.contains('mono') ||
      n.contains('courier') ||
      n.contains('consol') ||
      n.contains('code') ||
      n.contains('console') ||
      n.startsWith('menlo') ||
      n.startsWith('monaco') ||
      n.startsWith('inconsolata') ||
      n.startsWith('fixedsys') ||
      n.startsWith('lucidasanstypewriter')) {
    return FaceClass.mono;
  }
  if (n.contains('sans') || n.contains('gothic') || n.contains('grotesk')) {
    return FaceClass.sans;
  }
  if (n.contains('times') ||
      n.contains('serif') ||
      n.contains('roman') ||
      n.contains('garamond') ||
      n.contains('baskerville') ||
      n.contains('bookman') ||
      n.contains('century') && !n.contains('gothic') ||
      n.contains('didot') ||
      n.contains('bodoni') ||
      n.contains('minion') ||
      n.contains('mincho') ||
      n.contains('song') ||
      n.contains('batang') ||
      n.contains('caslon') ||
      n.contains('goudy') ||
      n.contains('perpetua') ||
      n.contains('rockwell') ||
      n.contains('cooper') ||
      n.contains('charter') ||
      n.contains('cochin') ||
      n.contains('hoefler') ||
      n.contains('liberationserif') ||
      n.contains('dejavuserif') ||
      n.startsWith('tinos') ||
      n.startsWith('pt') && n.contains('serif')) {
    return FaceClass.serif;
  }
  return FaceClass.sans;
}

/// A font resolved for one piece of text.
class ResolvedFont {
  final PdfFont font;

  /// Baseline below the top of the drawn box, in points.
  final double ascent;

  /// Descent below the baseline (positive), points.
  final double descent;

  /// Word's single line height for this font, points.
  final double lineHeight;
  const ResolvedFont(this.font, this.ascent, this.descent, this.lineHeight);
}

/// Picks and caches PDF fonts for document text: the face for the
/// document's font name, then fallbacks per character (a run with Greek,
/// Arabic or symbols mixed in is split across fonts that have them).
/// Bound to one PDF document: make a new one per document.
class PdfFontBook {
  PdfFontBook(this.kit);
  final DocFontKit kit;

  final _infos = <String, TtfInfo>{};
  final _fonts = <String, ResolvedFont>{};
  final _widths = <String, double>{};

  TtfInfo? _info(String key) {
    final b = kit.files[key];
    if (b == null) return null;
    return _infos.putIfAbsent(key, () {
      try {
        return TtfInfo.parse(b);
      } catch (_) {
        return const TtfInfo({}, 800, -200, 1200);
      }
    });
  }

  /// The PDF standard fonts take Latin-1 only.
  static bool _latin1(int cp) =>
      (cp >= 0x20 && cp <= 0x7E) || (cp >= 0xA0 && cp <= 0xFF) || cp == 9;

  static String _style(bool b, bool i) =>
      b && i
          ? 'bi'
          : b
          ? 'b'
          : i
          ? 'i'
          : 'r';

  /// Font keys to try, best first ('std:helvetica-b' … or kit keys).
  List<String> chain(String? family, bool bold, bool italic) {
    final st = _style(bold, italic);
    final cls = classifyFont(family);
    final mono = bold ? 'mono-b' : 'mono-r';
    final out = switch (cls) {
      FaceClass.calibri => ['carlito-$st', 'std:helvetica-$st'],
      FaceClass.cambria => ['caladea-$st', 'std:times-$st', 'carlito-$st'],
      FaceClass.sans => ['std:helvetica-$st', 'carlito-$st'],
      FaceClass.serif => ['std:times-$st', 'caladea-$st', 'carlito-$st'],
      FaceClass.mono => ['std:courier-$st', mono, 'carlito-$st'],
    };
    return [
      for (final k in out)
        if (k.startsWith('std:') || kit.files.containsKey(k)) k,
      if (cls != FaceClass.mono && kit.files.containsKey(mono)) mono,
      if (kit.files.containsKey('noto-r')) 'noto-r',
      if (kit.files.containsKey('arabic')) 'arabic',
      if (kit.files.containsKey('devanagari')) 'devanagari',
    ];
  }

  bool _covers(String key, int cp) {
    if (key.startsWith('std:')) return _latin1(cp);
    return _info(key)?.covers(cp) ?? false;
  }

  /// [text] split into pieces, each with the first font of the chain that
  /// has all its characters.
  List<(String, ResolvedFont)> split(
    String text,
    String? family,
    double size, {
    bool bold = false,
    bool italic = false,
  }) {
    final keys = chain(family, bold, italic);
    if (keys.isEmpty) {
      return [(text, resolve('std:helvetica-${_style(bold, italic)}', size))];
    }
    final out = <(String, ResolvedFont)>[];
    var curKey = '';
    final buf = StringBuffer();
    void flush() {
      if (buf.isEmpty) return;
      out.add((buf.toString(), resolve(curKey, size)));
      buf.clear();
    }

    for (final cp in text.runes) {
      String key;
      // Spaces and marks stay with the font around them.
      final neutral = cp == 0x20 || cp == 0xA0 || cp == 9 || cp == 0x200B;
      if (neutral && curKey.isNotEmpty) {
        key = curKey;
      } else if (curKey.isNotEmpty && _covers(curKey, cp)) {
        key = curKey;
        // Go back to the preferred font as soon as it covers again.
        if (curKey != keys.first && _covers(keys.first, cp)) key = keys.first;
      } else {
        key = keys.firstWhere((k) => _covers(k, cp), orElse: () => keys.first);
      }
      if (key != curKey) {
        flush();
        curKey = key;
      }
      buf.writeCharCode(cp);
    }
    flush();
    return out;
  }

  /// The first font of the chain for [family] (for labels and measuring).
  ResolvedFont primary(
    String? family,
    double size, {
    bool bold = false,
    bool italic = false,
  }) {
    final keys = chain(family, bold, italic);
    return resolve(
      keys.isEmpty ? 'std:helvetica-${_style(bold, italic)}' : keys.first,
      size,
    );
  }

  ResolvedFont resolve(String key, double size) {
    final s = (size.clamp(1.0, 400.0) * 4).round() / 4;
    return _fonts.putIfAbsent('$key|$s', () {
      if (key.startsWith('std:')) {
        final parts = key.substring(4).split('-');
        final st = parts.length > 1 ? parts[1] : 'r';
        final styles = <PdfFontStyle>[
          if (st.contains('b')) PdfFontStyle.bold,
          if (st.contains('i')) PdfFontStyle.italic,
        ];
        final fam = switch (parts[0]) {
          'times' => PdfFontFamily.timesRoman,
          'courier' => PdfFontFamily.courier,
          _ => PdfFontFamily.helvetica,
        };
        final (a, d, lh) = switch ((parts[0], st.contains('b'))) {
          ('times', false) => (898.0, 218.0, 1107.0),
          ('times', true) => (935.0, 218.0, 1107.0),
          ('courier', false) => (805.0, 250.0, 1133.0),
          ('courier', true) => (801.0, 250.0, 1133.0),
          (_, false) => (931.0, 225.0, 1117.0),
          (_, true) => (962.0, 228.0, 1117.0),
        };
        return ResolvedFont(
          PdfStandardFont(fam, s, multiStyle: styles),
          a * s / 1000,
          d * s / 1000,
          lh * s / 1000,
        );
      }
      final info = _info(key)!;
      return ResolvedFont(
        PdfTrueTypeFont(kit.files[key]!, s),
        info.ascent * s / 1000,
        -info.descent * s / 1000,
        info.lineHeight * s / 1000,
      );
    });
  }

  /// Width of [text] in [f], cached.
  double width(String text, ResolvedFont f) {
    if (text.isEmpty) return 0;
    final k = '${identityHashCode(f)}|$text';
    final hit = _widths[k];
    if (hit != null) return hit;
    double w;
    try {
      w = f.font.measureString(text).width;
    } catch (_) {
      w = text.length * f.font.size * 0.5;
    }
    if (_widths.length > 20000) _widths.clear();
    return _widths[k] = w;
  }
}
