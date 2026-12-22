import 'dart:typed_data';

/// What a TrueType font covers and how tall its lines are, read straight
/// from its `cmap`, `head`, `hhea` and `OS/2` tables (pure Dart).
class TtfInfo {
  /// Code points with a glyph.
  final Set<int> codepoints;

  /// hhea ascender / descender (descender negative) per 1000 units: what
  /// the PDF library uses to place the baseline.
  final double ascent, descent;

  /// Word's single line height per 1000 units (OS/2 winAscent + winDescent).
  final double lineHeight;

  const TtfInfo(this.codepoints, this.ascent, this.descent, this.lineHeight);

  bool covers(int cp) => codepoints.contains(cp);

  static TtfInfo parse(Uint8List b) {
    final d = ByteData.sublistView(b);
    int u16(int o) => d.getUint16(o);
    int i16(int o) => d.getInt16(o);
    int u32(int o) => d.getUint32(o);
    final tables = <String, int>{};
    final n = u16(4);
    for (var i = 0; i < n; i++) {
      final rec = 12 + i * 16;
      final tag = String.fromCharCodes(b.sublist(rec, rec + 4));
      tables[tag] = u32(rec + 8);
    }
    var upm = 1000;
    if (tables['head'] case final h?) upm = u16(h + 18);
    var asc = 800.0, desc = -200.0, gap = 0.0;
    if (tables['hhea'] case final h?) {
      asc = i16(h + 4).toDouble();
      desc = i16(h + 6).toDouble();
      gap = i16(h + 8).toDouble();
    }
    var winA = asc, winD = -desc;
    if (tables['OS/2'] case final o?) {
      winA = u16(o + 74).toDouble();
      winD = u16(o + 76).toDouble();
    }
    final cps = <int>{};
    if (tables['cmap'] case final c?) {
      final count = u16(c + 2);
      int? best;
      var bestFmt = 0;
      for (var i = 0; i < count; i++) {
        final pid = u16(c + 4 + i * 8);
        final eid = u16(c + 6 + i * 8);
        final off = c + u32(c + 8 + i * 8);
        final fmt = u16(off);
        final unicode = pid == 0 || (pid == 3 && (eid == 1 || eid == 10));
        if (!unicode) continue;
        if (fmt == 12 && bestFmt != 12) {
          best = off;
          bestFmt = 12;
        } else if (fmt == 4 && bestFmt == 0) {
          best = off;
          bestFmt = 4;
        }
      }
      if (best != null && bestFmt == 4) {
        final segX2 = u16(best + 6);
        final ends = best + 14;
        final starts = ends + segX2 + 2;
        final deltas = starts + segX2;
        final ranges = deltas + segX2;
        for (var s = 0; s < segX2 ~/ 2; s++) {
          final end = u16(ends + s * 2), start = u16(starts + s * 2);
          final delta = i16(deltas + s * 2);
          final roOff = ranges + s * 2;
          final ro = u16(roOff);
          for (var ch = start; ch <= end && ch != 0xFFFF; ch++) {
            var g = 0;
            if (ro == 0) {
              g = (ch + delta) & 0xFFFF;
            } else {
              final gi = roOff + ro + (ch - start) * 2;
              if (gi + 1 < b.length) {
                g = u16(gi);
                if (g != 0) g = (g + delta) & 0xFFFF;
              }
            }
            if (g != 0) cps.add(ch);
          }
        }
      } else if (best != null && bestFmt == 12) {
        final groups = u32(best + 12);
        for (var g = 0; g < groups; g++) {
          final o = best + 16 + g * 12;
          final s = u32(o), e = u32(o + 4);
          for (var ch = s; ch <= e && ch < 0x110000; ch++) {
            cps.add(ch);
          }
        }
      }
    }
    final k = 1000 / upm;
    return TtfInfo(
      cps,
      asc * k,
      desc * k,
      (winA + winD > 0 ? winA + winD : asc - desc + gap) * k,
    );
  }
}
