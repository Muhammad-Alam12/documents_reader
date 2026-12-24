import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import '../../office/office_zip.dart';
import 'rich_model.dart';

/// Text-like sources as formatted documents: Markdown (headings, bold,
/// italic, strikethrough, code, links, lists, quotes, rules, tables),
/// HTML and EPUB (the same, plus inline colours / sizes / fonts /
/// alignment, tables with spans, borders and fills, and pictures), plain
/// text (paragraphs and line breaks) and code (JSON / XML in a monospace
/// font). Pure Dart.
class MarkupRich {
  MarkupRich._();

  static const body = RStyle(font: 'Calibri', size: 11);
  static const mono = RStyle(font: 'Courier New', size: 9.5);

  static RStyle heading(int level) => switch (level) {
    1 => const RStyle(font: 'Calibri Light', size: 20, color: 0x1F3864),
    2 => const RStyle(font: 'Calibri Light', size: 16, color: 0x2F5496),
    3 => const RStyle(font: 'Calibri', size: 13.5, bold: true, color: 0x1F3864),
    4 => const RStyle(font: 'Calibri', size: 12, bold: true, italic: true),
    5 => const RStyle(font: 'Calibri', size: 11, bold: true),
    _ => const RStyle(font: 'Calibri', size: 10.5, bold: true, italic: true),
  };

  static RSection page(List<RBlock> blocks) => RSection(
    marginTop: 60,
    marginBottom: 60,
    marginLeft: 60,
    marginRight: 60,
    footer: [
      const RPara([
        RRun('1', RStyle(size: 9, color: 0x808080), field: RField.page),
      ], align: 'center'),
    ],
    footerDistance: 28,
    blocks: blocks,
  );

  // -------------------------------------------------------------- plain
  static RDoc plain(String text, {String title = '', RStyle style = body}) {
    final blocks = <RBlock>[];
    for (final para in text
        .replaceAll('\r\n', '\n')
        .split(RegExp(r'\n[ \t]*\n'))) {
      final t = para.trimRight();
      if (t.trim().isEmpty) continue;
      blocks.add(
        RPara([RRun(t, style)], spaceAfter: 8, line: 1.08, markStyle: style),
      );
    }
    if (blocks.isEmpty) blocks.add(RPara(const [], markStyle: style));
    return RDoc([page(blocks)], title: title);
  }

  /// JSON / XML / code: monospace, original line breaks; JSON indented.
  static RDoc code(String text, {String title = '', bool json = false}) {
    var t = text;
    if (json) {
      try {
        t = const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
      } catch (_) {}
    }
    final blocks = <RBlock>[
      for (final l in t.replaceAll('\r\n', '\n').split('\n'))
        RPara(
          [RRun(l.replaceAll('\t', '    '), mono)],
          markStyle: mono,
          line: 1.0,
        ),
    ];
    return RDoc([page(blocks)], title: title);
  }

  // ----------------------------------------------------------- markdown
  static RDoc markdown(String src, {String title = ''}) {
    final lines = src.replaceAll('\r\n', '\n').split('\n');
    final blocks = <RBlock>[];
    var i = 0;
    final para = <String>[];
    void flushPara() {
      if (para.isEmpty) return;
      final text = para.join('\n');
      para.clear();
      // Two trailing spaces or a backslash end a line; other breaks join.
      final joined = text
          .replaceAll(RegExp(r'( {2,}|\\)\n'), '\u2028')
          .replaceAll('\n', ' ')
          .replaceAll('\u2028', '\n');
      blocks.add(
        RPara(
          _inline(joined, body),
          spaceAfter: 8,
          line: 1.08,
          markStyle: body,
        ),
      );
    }

    final counters = <int, int>{};
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();
      // Fenced code.
      final fence = RegExp(r'^\s*(```|~~~)').firstMatch(line);
      if (fence != null) {
        flushPara();
        final mark = fence[1]!;
        i++;
        final code = <String>[];
        while (i < lines.length && !lines[i].trim().startsWith(mark)) {
          code.add(lines[i]);
          i++;
        }
        i++;
        for (var k = 0; k < code.length; k++) {
          blocks.add(
            RPara(
              [RRun(code[k].replaceAll('\t', '    '), mono)],
              shading: 0xF3F3F3,
              indentLeft: 6,
              indentRight: 6,
              spaceBefore: k == 0 ? 4 : 0,
              spaceAfter: k == code.length - 1 ? 8 : 0,
              line: 1.0,
              markStyle: mono,
            ),
          );
        }
        continue;
      }
      if (trimmed.isEmpty) {
        flushPara();
        counters.clear();
        i++;
        continue;
      }
      // ATX heading.
      final h = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$').firstMatch(line);
      if (h != null) {
        flushPara();
        final level = h[1]!.length;
        final st = heading(level);
        blocks.add(
          RPara(
            _inline(h[2]!, st),
            heading: level,
            spaceBefore: level <= 2 ? 14 : 10,
            spaceAfter: 6,
            keepNext: true,
            borders:
                level == 1
                    ? const RBorders(
                      bottom: RBorder(width: 0.75, color: 0x8EAADB, space: 2),
                    )
                    : RBorders.none,
            markStyle: st,
          ),
        );
        i++;
        continue;
      }
      // Setext heading.
      if (para.isNotEmpty &&
          RegExp(r'^\s{0,3}(=+|-+)\s*$').hasMatch(line) &&
          para.length == 1) {
        final level = trimmed.startsWith('=') ? 1 : 2;
        final text = para.removeLast();
        final st = heading(level);
        blocks.add(
          RPara(
            _inline(text, st),
            heading: level,
            spaceBefore: 14,
            spaceAfter: 6,
            keepNext: true,
            markStyle: st,
          ),
        );
        i++;
        continue;
      }
      // Horizontal rule.
      if (RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$').hasMatch(line)) {
        flushPara();
        blocks.add(
          const RPara(
            [],
            borders: RBorders(bottom: RBorder(width: 0.75, color: 0xA0A0A0)),
            spaceAfter: 8,
            markStyle: RStyle(size: 4),
          ),
        );
        i++;
        continue;
      }
      // Table.
      if (line.contains('|') &&
          i + 1 < lines.length &&
          RegExp(
            r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$',
          ).hasMatch(lines[i + 1])) {
        flushPara();
        List<String> cells(String l) {
          var s = l.trim();
          if (s.startsWith('|')) s = s.substring(1);
          if (s.endsWith('|')) s = s.substring(0, s.length - 1);
          return s.split(RegExp(r'(?<!\\)\|')).map((c) => c.trim()).toList();
        }

        final aligns =
            cells(lines[i + 1]).map((c) {
              if (c.startsWith(':') && c.endsWith(':')) return 'center';
              if (c.endsWith(':')) return 'right';
              return 'left';
            }).toList();
        final rows = <List<String>>[cells(line)];
        i += 2;
        while (i < lines.length &&
            lines[i].contains('|') &&
            lines[i].trim().isNotEmpty) {
          rows.add(cells(lines[i]));
          i++;
        }
        blocks.add(_table(rows, aligns, header: true));
        blocks.add(const RPara([], spaceAfter: 4, markStyle: RStyle(size: 4)));
        continue;
      }
      // Lists.
      final li = RegExp(r'^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$').firstMatch(line);
      if (li != null) {
        flushPara();
        final indent = li[1]!.replaceAll('\t', '    ').length;
        final level = (indent / 2).floor().clamp(0, 8);
        final marker = li[2]!;
        var text = li[3]!;
        var label = '•';
        if (RegExp(r'\d').hasMatch(marker[0])) {
          final start = int.parse(marker.substring(0, marker.length - 1));
          final n = counters[level] == null ? start : counters[level]! + 1;
          counters[level] = n;
          counters.removeWhere((k, _) => k > level);
          label = '$n${marker[marker.length - 1]}';
        } else {
          label = level == 0 ? '•' : (level == 1 ? '◦' : '▪');
        }
        // Task lists.
        final task = RegExp(r'^\[( |x|X)\]\s+').firstMatch(text);
        if (task != null) {
          label = task[1] == ' ' ? '☐' : '☑';
          text = text.substring(task.end);
        }
        // Continuation lines (indented, not a new item).
        i++;
        while (i < lines.length &&
            lines[i].trim().isNotEmpty &&
            !RegExp(r'^\s*([-*+]|\d{1,9}[.)])\s+').hasMatch(lines[i]) &&
            RegExp(r'^\s{2,}').hasMatch(lines[i])) {
          text += ' ${lines[i].trim()}';
          i++;
        }
        blocks.add(
          RPara(
            _inline(text, body),
            label: label,
            labelStyle: body,
            indentLeft: 22 + level * 18,
            firstLine: -16,
            spaceAfter: 3,
            line: 1.08,
            markStyle: body,
          ),
        );
        continue;
      }
      // Block quote.
      final q = RegExp(r'^\s{0,3}>\s?(.*)$').firstMatch(line);
      if (q != null) {
        flushPara();
        final quote = <String>[q[1]!];
        i++;
        while (i < lines.length) {
          final m = RegExp(r'^\s{0,3}>\s?(.*)$').firstMatch(lines[i]);
          if (m == null) break;
          quote.add(m[1]!);
          i++;
        }
        const qs = RStyle(
          font: 'Calibri',
          size: 11,
          italic: true,
          color: 0x595959,
        );
        blocks.add(
          RPara(
            _inline(quote.join(' '), qs),
            indentLeft: 18,
            borders: const RBorders(
              left: RBorder(width: 2.5, color: 0xBFBFBF, space: 8),
            ),
            spaceAfter: 8,
            markStyle: qs,
          ),
        );
        continue;
      }
      para.add(trimmed);
      i++;
    }
    flushPara();
    if (blocks.isEmpty) blocks.add(const RPara([], markStyle: body));
    return RDoc([page(blocks)], title: title);
  }

  static RTable _table(
    List<List<String>> rows,
    List<String> aligns, {
    bool header = false,
  }) {
    final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    const border = RBorder(width: 0.5, color: 0xA6A6A6);
    return RTable(
      const [],
      [
        for (var r = 0; r < rows.length; r++)
          RRow([
            for (var c = 0; c < cols; c++)
              RCell(
                [
                  RPara(
                    _inline(
                      c < rows[r].length ? rows[r][c] : '',
                      header && r == 0 ? body.copyWith(bold: true) : body,
                    ),
                    align: c < aligns.length ? aligns[c] : 'left',
                    markStyle: body,
                  ),
                ],
                fill: header && r == 0 ? 0xF2F2F2 : null,
                padTop: 2,
                padBottom: 2,
              ),
          ], header: header && r == 0),
      ],
      borders: const RBorders(
        top: border,
        left: border,
        bottom: border,
        right: border,
        insideH: border,
        insideV: border,
      ),
      widthPct: 1,
    );
  }

  /// Markdown inline formatting: **bold**, *italic* / _italic_,
  /// ~~strike~~, `code`, [links](url), images as their alt text.
  static List<RRun> _inline(String text, RStyle base) {
    final out = <RRun>[];
    final re = RegExp(
      r'(\*\*\*|___)(.+?)\1|(\*\*|__)(.+?)\3|(?<![\w*])([*_])(?!\s)(.+?)(?<!\s)\5(?![\w*])|~~(.+?)~~|`([^`]+)`|!\[([^\]]*)\]\([^)]*\)|\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)|<(https?://[^>]+)>',
    );
    var pos = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > pos)
        out.add(RRun(_unescape(text.substring(pos, m.start)), base));
      if (m[2] != null) {
        out.addAll(_inline(m[2]!, base.copyWith(bold: true, italic: true)));
      } else if (m[4] != null) {
        out.addAll(_inline(m[4]!, base.copyWith(bold: true)));
      } else if (m[6] != null) {
        out.addAll(_inline(m[6]!, base.copyWith(italic: true)));
      } else if (m[7] != null) {
        out.addAll(_inline(m[7]!, base.copyWith(strike: true)));
      } else if (m[8] != null) {
        out.add(
          RRun(
            m[8]!,
            mono.copyWith(size: base.size * 0.9, highlight: 0xF0F0F0),
          ),
        );
      } else if (m[9] != null) {
        if (m[9]!.isNotEmpty)
          out.add(
            RRun('[${m[9]}]', base.copyWith(italic: true, color: 0x808080)),
          );
      } else if (m[10] != null) {
        out.addAll(
          _inline(
            m[10]!,
            base.copyWith(underline: true, color: 0x0563C1, link: m[11]),
          ),
        );
      } else if (m[12] != null) {
        out.add(
          RRun(
            m[12]!,
            base.copyWith(underline: true, color: 0x0563C1, link: m[12]),
          ),
        );
      }
      pos = m.end;
    }
    if (pos < text.length) out.add(RRun(_unescape(text.substring(pos)), base));
    return out;
  }

  static String _unescape(String s) =>
      s.replaceAllMapped(RegExp(r'\\([\\`*_{}\[\]()#+\-.!|~>])'), (m) => m[1]!);

  // --------------------------------------------------------------- HTML
  static RDoc htmlDoc(
    String src, {
    String title = '',
    Uint8List? Function(String src)? resource,
  }) {
    final doc = html.parse(src);
    final blocks = HtmlRich(resource).convert(doc.body ?? doc.documentElement!);
    if (blocks.isEmpty) blocks.add(const RPara([], markStyle: body));
    final t =
        title.isNotEmpty
            ? title
            : (doc.querySelector('title')?.text.trim() ?? '');
    return RDoc([page(blocks)], title: t);
  }

  // --------------------------------------------------------------- EPUB
  static RDoc epub(List<int> bytes, {String title = ''}) {
    final arc = OfficeArchive.decode(bytes);
    var order = <String>[];
    var bookTitle = title;
    try {
      final container = XmlDocument.parse(
        utf8.decode(
          arc.findFile('META-INF/container.xml')!.content as List<int>,
        ),
      );
      final opfPath =
          container
              .findAllElements('rootfile', namespaceUri: '*')
              .first
              .getAttribute('full-path')!;
      final base =
          opfPath.contains('/')
              ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
              : '';
      final opf = XmlDocument.parse(
        utf8.decode(arc.findFile(opfPath)!.content as List<int>),
      );
      final manifest = {
        for (final i in opf.findAllElements('item', namespaceUri: '*'))
          i.getAttribute('id'): i.getAttribute('href'),
      };
      order =
          opf
              .findAllElements('itemref', namespaceUri: '*')
              .map((r) => manifest[r.getAttribute('idref')])
              .whereType<String>()
              .map((h) => Uri.decodeFull('$base$h'))
              .toList();
      final t =
          opf
              .findAllElements('title', namespaceUri: '*')
              .firstOrNull
              ?.innerText
              .trim();
      if (bookTitle.isEmpty && t != null) bookTitle = t;
    } catch (_) {
      order =
          arc.files
              .where((f) => f.name.endsWith('html'))
              .map((f) => f.name)
              .toList()
            ..sort();
    }
    final blocks = <RBlock>[];
    for (final name in order) {
      final f = arc.findFile(name);
      if (f == null) continue;
      final dir =
          name.contains('/') ? name.substring(0, name.lastIndexOf('/')) : '';
      Uint8List? res(String src) {
        final path = _resolve(dir, Uri.decodeFull(src.split('#').first));
        final r = arc.findFile(path);
        return r == null ? null : Uint8List.fromList(r.content as List<int>);
      }

      final d = html.parse(
        utf8.decode(f.content as List<int>, allowMalformed: true),
      );
      final chapter = HtmlRich(res).convert(d.body ?? d.documentElement!);
      if (chapter.every(
        (b) =>
            b is RPara &&
            b.text.trim().isEmpty &&
            b.runs.every((r) => r.image == null),
      )) {
        continue;
      }
      if (blocks.isNotEmpty) blocks.add(const RPageBreak());
      blocks.addAll(chapter);
    }
    if (blocks.isEmpty) blocks.add(const RPara([], markStyle: body));
    return RDoc([page(blocks)], title: bookTitle);
  }

  static String _resolve(String dir, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final parts = [...dir.split('/'), ...target.split('/')];
    final out = <String>[];
    for (final p in parts) {
      if (p == '..') {
        if (out.isNotEmpty) out.removeLast();
      } else if (p.isNotEmpty && p != '.') {
        out.add(p);
      }
    }
    return out.join('/');
  }

  static Archive? archiveOf(List<int> bytes) {
    try {
      return OfficeArchive.decode(bytes);
    } catch (_) {
      return null;
    }
  }
}

/// HTML DOM -> blocks.
class HtmlRich {
  HtmlRich(this.resource);
  final Uint8List? Function(String src)? resource;

  static const _blockTags = {
    'p', 'div', 'section', 'article', 'main', 'header', 'footer', 'aside', //
    'nav', 'figure', 'figcaption', 'address', 'center', 'body', 'html',
    'form', 'fieldset', 'details', 'summary', 'dl', 'dt', 'dd',
  };

  List<RBlock> convert(dom.Element root) {
    final out = <RBlock>[];
    _blocks(root, out, MarkupRich.body, const _Ctx());
    return out;
  }

  static int? _color(String? v) {
    if (v == null) return null;
    final s = v.trim().toLowerCase();
    const named = {
      'black': 0x000000,
      'white': 0xFFFFFF,
      'red': 0xFF0000,
      'green': 0x008000,
      'blue': 0x0000FF,
      'yellow': 0xFFFF00,
      'gray': 0x808080,
      'grey': 0x808080,
      'silver': 0xC0C0C0,
      'maroon': 0x800000,
      'navy': 0x000080,
      'purple': 0x800080,
      'teal': 0x008080,
      'olive': 0x808000,
      'orange': 0xFFA500,
      'lime': 0x00FF00,
      'aqua': 0x00FFFF,
      'fuchsia': 0xFF00FF,
      'darkblue': 0x00008B,
      'darkred': 0x8B0000,
      'darkgreen': 0x006400,
      'lightgray': 0xD3D3D3,
      'lightgrey': 0xD3D3D3,
    };
    if (named.containsKey(s)) return named[s];
    final hex = RegExp(r'^#([0-9a-f]{3}|[0-9a-f]{6})$').firstMatch(s);
    if (hex != null) {
      var h = hex[1]!;
      if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
      return int.parse(h, radix: 16);
    }
    final rgb = RegExp(r'rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)').firstMatch(s);
    if (rgb != null) {
      return (int.parse(rgb[1]!).clamp(0, 255) << 16) |
          (int.parse(rgb[2]!).clamp(0, 255) << 8) |
          int.parse(rgb[3]!).clamp(0, 255);
    }
    return null;
  }

  static Map<String, String> _css(dom.Element e) {
    final out = <String, String>{};
    for (final d in (e.attributes['style'] ?? '').split(';')) {
      final i = d.indexOf(':');
      if (i <= 0) continue;
      out[d.substring(0, i).trim().toLowerCase()] = d.substring(i + 1).trim();
    }
    return out;
  }

  static double? _len(String? v, double base) {
    if (v == null) return null;
    final m = RegExp(
      r'^(-?[\d.]+)\s*(px|pt|em|rem|%|cm|mm|in)?',
    ).firstMatch(v.trim());
    if (m == null) return null;
    final n = double.tryParse(m[1]!) ?? 0;
    return switch (m[2]) {
      'px' || null => n * 0.75,
      'em' || 'rem' => n * base,
      '%' => n / 100 * base,
      'cm' => n * 72 / 2.54,
      'mm' => n * 72 / 25.4,
      'in' => n * 72,
      _ => n,
    };
  }

  RStyle _styleOf(dom.Element e, RStyle s) {
    var st = s;
    switch (e.localName) {
      case 'b' || 'strong':
        st = st.copyWith(bold: true);
      case 'i' || 'em' || 'cite' || 'var' || 'dfn':
        st = st.copyWith(italic: true);
      case 'u' || 'ins':
        st = st.copyWith(underline: true);
      case 's' || 'strike' || 'del':
        st = st.copyWith(strike: true);
      case 'code' || 'kbd' || 'samp' || 'tt':
        st = st.copyWith(font: 'Courier New', size: st.size * 0.9);
      case 'sup':
        st = st.copyWith(vertAlign: 1);
      case 'sub':
        st = st.copyWith(vertAlign: -1);
      case 'mark':
        st = st.copyWith(highlight: 0xFFFF00);
      case 'small':
        st = st.copyWith(size: st.size * 0.85);
      case 'big':
        st = st.copyWith(size: st.size * 1.2);
      case 'a':
        final href = e.attributes['href'];
        if (href != null && href.startsWith(RegExp(r'https?:|mailto:'))) {
          st = st.copyWith(link: href, underline: true, color: 0x0563C1);
        }
      case 'font':
        final c = _color(e.attributes['color']);
        if (c != null) st = st.copyWith(color: c);
        final face = e.attributes['face'];
        if (face != null) st = st.copyWith(font: face.split(',').first.trim());
        final size = int.tryParse(e.attributes['size'] ?? '');
        if (size != null) {
          st = st.copyWith(
            size:
                const <double>[7.5, 10, 12, 13.5, 18, 24, 36][(size - 1).clamp(
                  0,
                  6,
                )],
          );
        }
    }
    final css = _css(e);
    if (css.isEmpty) return st;
    final c = _color(css['color']);
    if (c != null) st = st.copyWith(color: c);
    final bg = _color(css['background-color'] ?? css['background']);
    if (bg != null && !_isBlock(e)) st = st.copyWith(highlight: bg);
    final fs = _len(css['font-size'], st.size);
    if (fs != null && fs > 2) st = st.copyWith(size: fs);
    final ff = css['font-family'];
    if (ff != null) {
      st = st.copyWith(
        font: ff.split(',').first.replaceAll(RegExp('["\']'), '').trim(),
      );
    }
    final fw = css['font-weight'];
    if (fw != null) {
      st = st.copyWith(
        bold:
            fw == 'bold' || fw == 'bolder' || (int.tryParse(fw) ?? 400) >= 600,
      );
    }
    final fst = css['font-style'];
    if (fst != null)
      st = st.copyWith(
        italic: fst.contains('italic') || fst.contains('oblique'),
      );
    final td = css['text-decoration'] ?? css['text-decoration-line'];
    if (td != null) {
      if (td.contains('underline')) st = st.copyWith(underline: true);
      if (td.contains('line-through')) st = st.copyWith(strike: true);
    }
    return st;
  }

  static bool _isBlock(dom.Element e) =>
      _blockTags.contains(e.localName) ||
      const {
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'ul',
        'ol',
        'li',
        'table',
        'pre',
        'blockquote',
        'hr',
      }.contains(e.localName);

  void _blocks(dom.Node node, List<RBlock> out, RStyle style, _Ctx ctx) {
    final inline = <RRun>[];
    String align = ctx.align;
    void flush() {
      if (inline.isEmpty) return;
      // Trim leading / trailing white space of the paragraph.
      while (inline.isNotEmpty &&
          inline.first.image == null &&
          inline.first.text.trim().isEmpty) {
        inline.removeAt(0);
      }
      while (inline.isNotEmpty &&
          inline.last.image == null &&
          inline.last.text.trim().isEmpty) {
        inline.removeLast();
      }
      if (inline.isNotEmpty) {
        out.add(
          RPara(
            [...inline],
            align: align,
            indentLeft: ctx.indent,
            spaceAfter: ctx.tight ? 2 : 8,
            line: 1.08,
            markStyle: style,
          ),
        );
      }
      inline.clear();
    }

    for (final n in node.nodes) {
      if (n is dom.Text) {
        final t = n.text.replaceAll(RegExp(r'\s+'), ' ');
        if (t.isNotEmpty) {
          if (inline.isEmpty && t.trim().isEmpty) continue;
          inline.add(RRun(t, style));
        }
        continue;
      }
      if (n is! dom.Element) continue;
      final e = n;
      final tag = e.localName ?? '';
      if (const {
        'script',
        'style',
        'head',
        'title',
        'meta',
        'link',
        'noscript',
        'template',
        'svg',
      }.contains(tag)) {
        continue;
      }
      final css = _css(e);
      final ownAlign =
          (css['text-align'] ?? e.attributes['align'])?.toLowerCase();
      final blockAlign = switch (ownAlign) {
        'center' => 'center',
        'right' || 'end' => 'right',
        'justify' => 'both',
        'left' || 'start' => 'left',
        _ => null,
      };
      if (tag == 'br') {
        inline.add(RRun('\n', style));
        continue;
      }
      if (tag == 'img') {
        final img = _img(e);
        if (img != null) {
          inline.add(RRun('', style, image: img));
        } else {
          final alt = e.attributes['alt'];
          if (alt != null && alt.isNotEmpty)
            inline.add(
              RRun('[$alt]', style.copyWith(italic: true, color: 0x808080)),
            );
        }
        continue;
      }
      if (RegExp(r'^h[1-6]$').hasMatch(tag)) {
        flush();
        final level = int.parse(tag.substring(1));
        final hs = _styleOf(
          e,
          MarkupRich.heading(level).copyWith(color: style.color),
        );
        final runs = <RRun>[];
        _inlineRuns(e, runs, MarkupRich.heading(level));
        out.add(
          RPara(
            _trim(runs),
            heading: level,
            align: blockAlign ?? align,
            spaceBefore: level <= 2 ? 14 : 10,
            spaceAfter: 6,
            keepNext: true,
            markStyle: hs,
          ),
        );
        continue;
      }
      if (tag == 'hr') {
        flush();
        out.add(
          const RPara(
            [],
            borders: RBorders(bottom: RBorder(width: 0.75, color: 0xA0A0A0)),
            spaceAfter: 8,
            markStyle: RStyle(size: 4),
          ),
        );
        continue;
      }
      if (tag == 'pre') {
        flush();
        final text = e.text;
        final ps = MarkupRich.mono;
        for (final l in text.replaceAll('\r\n', '\n').split('\n')) {
          out.add(
            RPara(
              [RRun(l.replaceAll('\t', '    '), ps)],
              shading: 0xF3F3F3,
              indentLeft: ctx.indent + 6,
              line: 1.0,
              markStyle: ps,
            ),
          );
        }
        out.add(const RPara([], spaceAfter: 4, markStyle: RStyle(size: 4)));
        continue;
      }
      if (tag == 'ul' || tag == 'ol') {
        flush();
        var n = int.tryParse(e.attributes['start'] ?? '') ?? 1;
        final type = e.attributes['type'];
        for (final li in e.children.where((c) => c.localName == 'li')) {
          final runs = <RRun>[];
          final nested = <dom.Element>[];
          for (final c in li.nodes) {
            if (c is dom.Element &&
                (c.localName == 'ul' || c.localName == 'ol')) {
              nested.add(c);
            } else if (c is dom.Element &&
                (c.localName == 'p' || c.localName == 'div')) {
              if (runs.isNotEmpty) runs.add(RRun(' ', style));
              _inlineRuns(c, runs, style);
            } else if (c is dom.Element) {
              _inlineRuns(c, runs, _styleOf(c, style), self: true);
            } else if (c is dom.Text) {
              final t = c.text.replaceAll(RegExp(r'\s+'), ' ');
              if (t.trim().isNotEmpty || runs.isNotEmpty)
                runs.add(RRun(t, style));
            }
          }
          final label =
              tag == 'ol'
                  ? switch (type) {
                    'a' => '${String.fromCharCode(96 + n)}.',
                    'A' => '${String.fromCharCode(64 + n)}.',
                    'i' => '${_roman(n).toLowerCase()}.',
                    'I' => '${_roman(n)}.',
                    _ => '$n.',
                  }
                  : (ctx.depth == 0 ? '•' : (ctx.depth == 1 ? '◦' : '▪'));
          n++;
          out.add(
            RPara(
              _trim(runs),
              label: label,
              labelStyle: style,
              indentLeft: ctx.indent + 22,
              firstLine: -16,
              spaceAfter: 3,
              line: 1.08,
              markStyle: style,
            ),
          );
          for (final c in nested) {
            _blocks(
              dom.Element.tag('div')..append(c.clone(true)),
              out,
              style,
              _Ctx(
                indent: ctx.indent + 22,
                depth: ctx.depth + 1,
                tight: true,
                align: align,
              ),
            );
          }
        }
        continue;
      }
      if (tag == 'blockquote') {
        flush();
        final inner = <RBlock>[];
        _blocks(
          e,
          inner,
          style.copyWith(italic: true, color: style.color ?? 0x595959),
          _Ctx(indent: ctx.indent + 18, depth: ctx.depth, align: align),
        );
        for (final b in inner) {
          if (b is RPara) {
            out.add(
              RPara(
                b.runs,
                align: b.align,
                indentLeft: b.indentLeft,
                spaceAfter: b.spaceAfter,
                borders: const RBorders(
                  left: RBorder(width: 2.5, color: 0xBFBFBF, space: 8),
                ),
                markStyle: b.markStyle,
              ),
            );
          } else {
            out.add(b);
          }
        }
        continue;
      }
      if (tag == 'table') {
        flush();
        final t = _tableOf(e, style);
        if (t != null) {
          out.add(t);
          out.add(const RPara([], spaceAfter: 4, markStyle: RStyle(size: 4)));
        }
        continue;
      }
      if (_isBlock(e)) {
        flush();
        final bs = _styleOf(e, style);
        final bg = _color(css['background-color'] ?? css['background']);
        final before = out.length;
        _blocks(
          e,
          out,
          bs,
          _Ctx(
            indent:
                ctx.indent +
                (_len(css['margin-left'] ?? css['padding-left'], bs.size) ?? 0)
                    .clamp(0.0, 200.0),
            depth: ctx.depth,
            align: blockAlign ?? align,
            tight: ctx.tight,
          ),
        );
        if (bg != null) {
          for (var k = before; k < out.length; k++) {
            final b = out[k];
            if (b is RPara && b.shading == null) {
              out[k] = RPara(
                b.runs,
                align: b.align,
                indentLeft: b.indentLeft,
                firstLine: b.firstLine,
                spaceBefore: b.spaceBefore,
                spaceAfter: b.spaceAfter,
                label: b.label,
                labelStyle: b.labelStyle,
                heading: b.heading,
                shading: bg,
                markStyle: b.markStyle,
              );
            }
          }
        }
        continue;
      }
      // Inline element.
      _inlineRuns(e, inline, style, self: true);
    }
    flush();
  }

  static List<RRun> _trim(List<RRun> runs) {
    final out = [...runs];
    while (out.isNotEmpty &&
        out.first.image == null &&
        out.first.text.trim().isEmpty) {
      out.removeAt(0);
    }
    while (out.isNotEmpty &&
        out.last.image == null &&
        out.last.text.trim().isEmpty) {
      out.removeLast();
    }
    if (out.isNotEmpty && out.first.image == null) {
      out[0] = RRun(out[0].text.trimLeft(), out[0].style);
    }
    return out;
  }

  void _inlineRuns(
    dom.Element e,
    List<RRun> out,
    RStyle style, {
    bool self = false,
  }) {
    final st = self ? _styleOf(e, style) : style;
    for (final n in e.nodes) {
      if (n is dom.Text) {
        final t = n.text.replaceAll(RegExp(r'\s+'), ' ');
        if (t.isNotEmpty) out.add(RRun(t, st));
      } else if (n is dom.Element) {
        if (n.localName == 'br') {
          out.add(RRun('\n', st));
        } else if (n.localName == 'img') {
          final img = _img(n);
          if (img != null) out.add(RRun('', st, image: img));
        } else if (!const {'script', 'style'}.contains(n.localName)) {
          _inlineRuns(n, out, st, self: true);
        }
      }
    }
  }

  RImage? _img(dom.Element e) {
    final src = e.attributes['src'] ?? '';
    Uint8List? bytes;
    if (src.startsWith('data:')) {
      final comma = src.indexOf(',');
      if (comma > 0 && src.substring(0, comma).contains('base64')) {
        try {
          bytes = base64Decode(src.substring(comma + 1).trim());
        } catch (_) {}
      }
    } else if (resource != null && src.isNotEmpty) {
      bytes = resource!(src);
    }
    if (bytes == null || bytes.isEmpty) return null;
    final css = _css(e);
    var w = _len(e.attributes['width'] ?? css['width'], 11);
    var h = _len(e.attributes['height'] ?? css['height'], 11);
    if (w == null || h == null) {
      final size = _imageSize(bytes);
      if (size != null) {
        final (pw, ph) = size;
        if (w == null && h == null) {
          w = pw * 0.75;
          h = ph * 0.75;
        } else if (w == null) {
          w = h! * pw / ph;
        } else {
          h = w * ph / pw;
        }
      }
    }
    return RImage(bytes, w ?? 200, h ?? 150, alt: e.attributes['alt'] ?? '');
  }

  /// Pixel size from a PNG / JPEG / GIF header.
  static (double, double)? _imageSize(Uint8List b) {
    try {
      if (b.length > 24 && b[0] == 0x89 && b[1] == 0x50) {
        final d = ByteData.sublistView(b);
        return (d.getUint32(16).toDouble(), d.getUint32(20).toDouble());
      }
      if (b.length > 10 && b[0] == 0x47 && b[1] == 0x49) {
        return ((b[6] | b[7] << 8).toDouble(), (b[8] | b[9] << 8).toDouble());
      }
      if (b.length > 4 && b[0] == 0xFF && b[1] == 0xD8) {
        var i = 2;
        while (i + 9 < b.length) {
          if (b[i] != 0xFF) return null;
          final m = b[i + 1];
          final len = b[i + 2] << 8 | b[i + 3];
          if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
            return (
              (b[i + 7] << 8 | b[i + 8]).toDouble(),
              (b[i + 5] << 8 | b[i + 6]).toDouble(),
            );
          }
          i += 2 + len;
        }
      }
    } catch (_) {}
    return null;
  }

  RTable? _tableOf(dom.Element table, RStyle style) {
    final rows = <RRow>[];
    final border = int.tryParse(table.attributes['border'] ?? '') ?? 0;
    final tcss = _css(table);
    final hasBorder =
        border > 0 || (tcss['border'] ?? '').contains(RegExp(r'\d'));
    final bc =
        _color(
          RegExp(
            r'#[0-9a-fA-F]{3,6}|rgb\([^)]*\)',
          ).firstMatch(tcss['border'] ?? '')?.group(0),
        ) ??
        0x808080;
    final trs = <dom.Element>[];
    void collect(dom.Element p) {
      for (final c in p.children) {
        if (c.localName == 'tr') trs.add(c);
        if (const {'thead', 'tbody', 'tfoot'}.contains(c.localName)) collect(c);
      }
    }

    collect(table);
    if (trs.isEmpty) return null;
    // Rowspans become vertical merges: remember open spans per column.
    final open = <int, int>{}; // column -> rows still covered
    final openSpan = <int, int>{}; // column -> colspan of that cell
    for (final tr in trs) {
      final cells = <RCell>[];
      var col = 0;
      final tds =
          tr.children
              .where((c) => c.localName == 'td' || c.localName == 'th')
              .toList();
      var ti = 0;
      final rowBg = _color(
        _css(tr)['background-color'] ?? tr.attributes['bgcolor'],
      );
      while (ti < tds.length || open.keys.any((k) => k >= col)) {
        if ((open[col] ?? 0) > 0) {
          final span = openSpan[col] ?? 1;
          cells.add(RCell(const [], span: span, vMerge: 'continue'));
          open[col] = open[col]! - 1;
          col += span;
          continue;
        }
        if (ti >= tds.length) break;
        final td = tds[ti++];
        final cs = (int.tryParse(td.attributes['colspan'] ?? '') ?? 1).clamp(
          1,
          50,
        );
        final rs = (int.tryParse(td.attributes['rowspan'] ?? '') ?? 1).clamp(
          1,
          500,
        );
        final css = _css(td);
        final th = td.localName == 'th';
        final cellStyle = _styleOf(td, th ? style.copyWith(bold: true) : style);
        final blocks = <RBlock>[];
        _blocks(
          td,
          blocks,
          cellStyle,
          _Ctx(tight: true, align: th ? 'center' : 'left'),
        );
        final fill =
            _color(
              css['background-color'] ??
                  css['background'] ??
                  td.attributes['bgcolor'],
            ) ??
            rowBg;
        final b =
            hasBorder || css.containsKey('border')
                ? RBorder(width: 0.5, color: bc)
                : null;
        cells.add(
          RCell(
            blocks.isEmpty ? [RPara(const [], markStyle: cellStyle)] : blocks,
            span: cs,
            vMerge: rs > 1 ? 'restart' : null,
            fill: fill,
            borders:
                b == null
                    ? RBorders.none
                    : RBorders(top: b, left: b, bottom: b, right: b),
            vAlign: switch ((css['vertical-align'] ?? td.attributes['valign'])
                ?.toLowerCase()) {
              'middle' => 'center',
              'bottom' => 'bottom',
              _ => 'top',
            },
            padTop: 2,
            padBottom: 2,
          ),
        );
        if (rs > 1) {
          open[col] = rs - 1;
          openSpan[col] = cs;
        }
        col += cs;
      }
      rows.add(RRow(cells, header: tr.parent?.localName == 'thead'));
    }
    final width = table.attributes['width'] ?? tcss['width'];
    double? pct;
    if (width != null && width.endsWith('%'))
      pct = (double.tryParse(width.replaceAll('%', '')) ?? 100) / 100;
    return RTable(const [], rows, widthPct: pct ?? 1.0);
  }

  static String _roman(int n) {
    const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const s = [
      'M',
      'CM',
      'D',
      'CD',
      'C',
      'XC',
      'L',
      'XL',
      'X',
      'IX',
      'V',
      'IV',
      'I',
    ];
    final b = StringBuffer();
    var x = n;
    for (var i = 0; i < v.length; i++) {
      while (x >= v[i]) {
        b.write(s[i]);
        x -= v[i];
      }
    }
    return b.toString();
  }
}

class _Ctx {
  final double indent;
  final int depth;
  final bool tight;
  final String align;
  const _Ctx({
    this.indent = 0,
    this.depth = 0,
    this.tight = false,
    this.align = 'left',
  });
}
