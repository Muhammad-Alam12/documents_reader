/// Word heading styles that follow the document's own headings (v1.0.17).
///
/// Converters used to write Heading 1-3 either with no look at all (PDF ->
/// Word) or with Word's stock blue Calibri Light look (other sources), so a
/// heading's own font could be overridden by the style wherever a run did
/// not repeat every property, and "Heading 1" applied later in Word looked
/// nothing like the document's headings. These helpers build heading
/// styles from the headings actually in the document, plus a font table
/// that tells Word whether each font is serif, sans or monospace (so a
/// missing font is replaced by one of the same kind).
library;

/// The look of one heading level, taken from the document.
class HeadingLook {
  final String? font;

  /// Points.
  final double size;
  final bool bold, italic;

  /// 0xRRGGBB or null (automatic).
  final int? color;

  /// Points before / after the paragraph.
  final double before, after;

  /// Exact line pitch in points (0 = automatic, [lineAuto] multiple).
  final double lineExact;
  final double lineAuto;

  const HeadingLook({
    this.font,
    required this.size,
    this.bold = false,
    this.italic = false,
    this.color,
    this.before = 0,
    this.after = 0,
    this.lineExact = 0,
    this.lineAuto = 0,
  });
}

class WordHeadingStyles {
  WordHeadingStyles._();

  static String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String hex(int c) =>
      (c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  static int tw(double pt) => (pt * 20).round();

  /// A Heading [level] style (1-9) whose paragraph and run properties are
  /// [look]: outline level, keep with next, spacing, font, size, bold,
  /// italic and colour.
  static String style(int level, HeadingLook look) {
    final b = StringBuffer(
      '<w:style w:type="paragraph" w:styleId="Heading$level">'
      '<w:name w:val="heading $level"/><w:basedOn w:val="Normal"/>'
      '<w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:keepLines/>',
    );
    final line =
        look.lineExact > 0
            ? ' w:line="${tw(look.lineExact)}" w:lineRule="exact"'
            : look.lineAuto > 0
            ? ' w:line="${(look.lineAuto * 240).round()}" w:lineRule="auto"'
            : '';
    b.write(
      '<w:spacing w:before="${tw(look.before.clamp(0, 1584))}" '
      'w:after="${tw(look.after.clamp(0, 1584))}"$line/>',
    );
    b.write(
      '<w:outlineLvl w:val="${(level - 1).clamp(0, 8)}"/></w:pPr><w:rPr>',
    );
    if (look.font != null && look.font!.isNotEmpty) {
      final f = esc(look.font!);
      b.write(
        '<w:rFonts w:ascii="$f" w:hAnsi="$f" w:cs="$f" w:eastAsia="$f"/>',
      );
    }
    b.write(
      look.bold ? '<w:b/><w:bCs/>' : '<w:b w:val="0"/><w:bCs w:val="0"/>',
    );
    b.write(
      look.italic ? '<w:i/><w:iCs/>' : '<w:i w:val="0"/><w:iCs w:val="0"/>',
    );
    b.write(
      '<w:color w:val="${look.color == null ? 'auto' : hex(look.color!)}"/>',
    );
    final hp = (look.size * 2).round().clamp(2, 3276);
    b.write('<w:sz w:val="$hp"/><w:szCs w:val="$hp"/></w:rPr></w:style>');
    return b.toString();
  }

  /// The most common value, weighted (ties: the first seen).
  static T? dominant<T>(Iterable<(T, int)> xs) {
    final w = <T, int>{};
    final order = <T>[];
    for (final (v, n) in xs) {
      if (!w.containsKey(v)) order.add(v);
      w[v] = (w[v] ?? 0) + n;
    }
    T? best;
    var bn = -1;
    for (final v in order) {
      if (w[v]! > bn) {
        best = v;
        bn = w[v]!;
      }
    }
    return best;
  }

  static double median(List<double> xs) {
    if (xs.isEmpty) return 0;
    final l = [...xs]..sort();
    return l[l.length ~/ 2];
  }

  /// Word's font family class for [font]: roman (serif), modern
  /// (monospace) or swiss (sans serif).
  static String familyOf(String font) {
    final n = font.toLowerCase();
    if (RegExp(
      r'courier|consolas|mono|lucida console|menlo|monaco|fixed',
    ).hasMatch(n)) {
      return 'modern';
    }
    if (RegExp(r'sans|gothic|grotesk').hasMatch(n)) return 'swiss';
    if (RegExp(
      r'times|roman|georgia|garamond|cambria|antiqua|palatino|century|minion|'
      r'serif|constantia|baskerville|bodoni|book|caslon|didot|merriweather|'
      r'playfair|lora|charter|bookman|perpetua|rockwell',
    ).hasMatch(n)) {
      return 'roman';
    }
    if (RegExp(r'symbol|wingdings|dingbat').hasMatch(n)) return 'decorative';
    return 'swiss';
  }

  /// word/fontTable.xml naming every font the document uses.
  static String fontTable(Iterable<String> fonts) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:fonts xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">',
    );
    final seen = <String>{};
    for (final f in fonts) {
      if (f.trim().isEmpty || !seen.add(f)) continue;
      final fam = familyOf(f);
      final cs = fam == 'decorative' ? '02' : '00';
      b.write(
        '<w:font w:name="${esc(f)}"><w:charset w:val="$cs"/>'
        '<w:family w:val="$fam"/>'
        '<w:pitch w:val="${fam == 'modern' ? 'fixed' : 'variable'}"/></w:font>',
      );
    }
    b.write('</w:fonts>');
    return b.toString();
  }

  static const fontTableRel =
      '<Relationship Id="rIdFontTable" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/fontTable" Target="fontTable.xml"/>';
  static const fontTableType =
      '<Override PartName="/word/fontTable.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.fontTable+xml"/>';
}
