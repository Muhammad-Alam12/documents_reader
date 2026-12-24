import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../convert/rich/rich_model.dart';
import 'office_zip.dart';

/// OpenDocument text (.odt) as a formatted document: page size and
/// margins, named and automatic paragraph / text styles (fonts, sizes,
/// bold, italic, underline, strikethrough, colours, highlight, alignment,
/// indents, spacing), headings, lists, tables (column widths, cell fills
/// and borders, spans) and pictures.
class OdtRich {
  OdtRich._(this._files);
  final Map<String, Uint8List> _files;
  final _styles = <String, XmlElement>{};
  final _lists = <String, XmlElement>{};

  static RDoc read(List<int> bytes, {String title = ''}) {
    final arc = OfficeArchive.decode(bytes);
    final files = <String, Uint8List>{};
    for (final f in arc.files) {
      if (f.isFile) files[f.name] = Uint8List.fromList(f.content as List<int>);
    }
    return OdtRich._(files)._read(title);
  }

  static String? _a(XmlElement? e, String local) {
    if (e == null) return null;
    for (final a in e.attributes) {
      if (a.localName == local) return a.value;
    }
    return null;
  }

  static XmlElement? _c(XmlElement? e, String local) {
    if (e == null) return null;
    for (final c in e.childElements) {
      if (c.localName == local) return c;
    }
    return null;
  }

  static double? len(String? v) {
    if (v == null) return null;
    final m = RegExp(
      r'^(-?[\d.]+)\s*(cm|mm|in|pt|pc|px)?',
    ).firstMatch(v.trim());
    if (m == null) return null;
    final n = double.tryParse(m[1]!) ?? 0;
    return switch (m[2]) {
      'cm' => n * 72 / 2.54,
      'mm' => n * 72 / 25.4,
      'in' => n * 72,
      'pc' => n * 12,
      'px' => n * 0.75,
      _ => n,
    };
  }

  static int? _hex(String? v) {
    if (v == null || !v.startsWith('#') || v.length != 7) return null;
    return int.tryParse(v.substring(1), radix: 16);
  }

  XmlDocument? _xml(String name) {
    final b = _files[name];
    if (b == null) return null;
    try {
      return XmlDocument.parse(utf8.decode(b, allowMalformed: true));
    } catch (_) {
      return null;
    }
  }

  void _collect(XmlDocument? d) {
    if (d == null) return;
    for (final s in d.findAllElements('style', namespaceUri: '*')) {
      final n = _a(s, 'name');
      if (n != null) _styles[n] = s;
    }
    for (final s in d.findAllElements('default-style', namespaceUri: '*')) {
      _styles['__default_${_a(s, 'family')}'] = s;
    }
    for (final l in d.findAllElements('list-style', namespaceUri: '*')) {
      final n = _a(l, 'name');
      if (n != null) _lists[n] = l;
    }
  }

  /// Style chain, base first (default style, parents, the style).
  List<XmlElement> _chain(String? name, String family) {
    final out = <XmlElement>[];
    final seen = <String>{};
    var cur = name;
    while (cur != null && seen.add(cur)) {
      final s = _styles[cur];
      if (s == null) break;
      out.insert(0, s);
      cur = _a(s, 'parent-style-name');
    }
    final def = _styles['__default_$family'];
    if (def != null) out.insert(0, def);
    return out;
  }

  RStyle _text(List<XmlElement> chain, RStyle base) {
    var st = base;
    for (final s in chain) {
      final tp = _c(s, 'text-properties');
      if (tp == null) continue;
      final font = _a(tp, 'font-name') ?? _a(tp, 'font-family');
      final size = len(_a(tp, 'font-size'));
      final pct = _a(tp, 'font-size');
      final w = _a(tp, 'font-weight');
      final i = _a(tp, 'font-style');
      final u = _a(tp, 'text-underline-style');
      final lt = _a(tp, 'text-line-through-style');
      final color = _hex(_a(tp, 'color'));
      final bg = _hex(_a(tp, 'background-color'));
      final pos = _a(tp, 'text-position') ?? '';
      st = st.copyWith(
        font: font?.replaceAll("'", ''),
        size:
            pct != null && pct.endsWith('%')
                ? st.size *
                    (double.tryParse(pct.replaceAll('%', '')) ?? 100) /
                    100
                : size,
        bold:
            w == null ? null : (w == 'bold' || (int.tryParse(w) ?? 400) >= 600),
        italic: i == null ? null : i != 'normal',
        underline: u == null ? null : u != 'none',
        strike: lt == null ? null : lt != 'none',
        color: color,
        highlight: bg,
        vertAlign:
            pos.startsWith('super') || pos.startsWith('33%')
                ? 1
                : (pos.startsWith('sub') || pos.startsWith('-') ? -1 : null),
        caps: _a(tp, 'text-transform') == 'uppercase' ? true : null,
        smallCaps: _a(tp, 'font-variant') == 'small-caps' ? true : null,
      );
    }
    return st;
  }

  RDoc _read(String title) {
    final styles = _xml('styles.xml');
    final content = _xml('content.xml');
    if (content == null)
      throw const FormatException('This is not an OpenDocument file');
    _collect(styles);
    _collect(content);
    // Page layout of the default master page.
    var sec = const RSection();
    final layout =
        styles
            ?.findAllElements('page-layout-properties', namespaceUri: '*')
            .firstOrNull;
    if (layout != null) {
      sec = RSection(
        pageWidth: len(_a(layout, 'page-width')) ?? 595.3,
        pageHeight: len(_a(layout, 'page-height')) ?? 841.9,
        marginTop: len(_a(layout, 'margin-top')) ?? 56.7,
        marginBottom: len(_a(layout, 'margin-bottom')) ?? 56.7,
        marginLeft: len(_a(layout, 'margin-left')) ?? 56.7,
        marginRight: len(_a(layout, 'margin-right')) ?? 56.7,
      );
    }
    final body =
        content
            .findAllElements('text', namespaceUri: '*')
            .where((e) => e.parentElement?.localName == 'body')
            .firstOrNull;
    final blocks = <RBlock>[];
    if (body != null) _blocks(body, blocks, 0, null);
    return RDoc([sec.withBlocks(blocks)], title: title);
  }

  void _blocks(
    XmlElement parent,
    List<RBlock> out,
    int listLevel,
    String? listStyle,
  ) {
    final counters = <int, int>{};
    for (final e in parent.childElements) {
      switch (e.localName) {
        case 'p':
        case 'h':
          out.add(_para(e, null, 0));
        case 'list':
          final ls = _a(e, 'style-name') ?? listStyle;
          var n = 0;
          for (final item in e.childElements.where(
            (c) => c.localName == 'list-item' || c.localName == 'list-header',
          )) {
            n++;
            for (final c in item.childElements) {
              if (c.localName == 'p' || c.localName == 'h') {
                final label = _listLabel(ls, listLevel, n);
                out.add(_para(c, label, listLevel + 1));
                // Only the first paragraph of an item gets the label.
              } else if (c.localName == 'list') {
                _blocks(
                  XmlElement(const XmlName.parts('wrap'), [], [c.copy()]),
                  out,
                  listLevel + 1,
                  ls,
                );
              }
            }
          }
          counters.clear();
        case 'table':
          final t = _table(e);
          if (t != null) out.add(t);
        case 'section':
        case 'index-body':
        case 'table-of-content':
        case 'alphabetical-index':
          _blocks(e, out, listLevel, listStyle);
        case 'soft-page-break':
          break;
      }
    }
  }

  String _listLabel(String? style, int level, int n) {
    final ls = style == null ? null : _lists[style];
    if (ls != null) {
      for (final l in ls.childElements) {
        if ((int.tryParse(_a(l, 'level') ?? '') ?? 1) != level + 1) continue;
        if (l.localName == 'list-level-style-bullet') {
          final ch = _a(l, 'bullet-char') ?? '•';
          return ch.runes.any((r) => r >= 0xE000 && r <= 0xF8FF) ? '•' : ch;
        }
        if (l.localName == 'list-level-style-number') {
          final fmt = _a(l, 'num-format') ?? '1';
          final suffix = _a(l, 'num-suffix') ?? '.';
          final prefix = _a(l, 'num-prefix') ?? '';
          final core = switch (fmt) {
            'a' => String.fromCharCode(96 + (n - 1) % 26 + 1),
            'A' => String.fromCharCode(64 + (n - 1) % 26 + 1),
            'i' => _roman(n).toLowerCase(),
            'I' => _roman(n),
            '' => '',
            _ => '$n',
          };
          return '$prefix$core$suffix';
        }
      }
    }
    return '•';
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

  RPara _para(XmlElement p, String? label, int level) {
    final chain = _chain(_a(p, 'style-name'), 'paragraph');
    var base = _text(chain, const RStyle(font: 'Liberation Serif', size: 12));
    final outline = int.tryParse(_a(p, 'outline-level') ?? '');
    final isH = p.localName == 'h';
    if (isH && chain.every((s) => _c(s, 'text-properties') == null)) {
      base = base.copyWith(
        bold: true,
        size: switch (outline ?? 1) {
          1 => 18.0,
          2 => 16.0,
          3 => 14.0,
          _ => 12.0,
        },
      );
    }
    String align = 'left';
    double left = 0, right = 0, first = 0, before = 0, after = 0;
    var lineRule = 'auto';
    var line = 1.0;
    int? shading;
    var pageBreak = false;
    for (final s in chain) {
      final pp = _c(s, 'paragraph-properties');
      if (pp == null) continue;
      align = switch (_a(pp, 'text-align')) {
        'center' => 'center',
        'end' || 'right' => 'right',
        'justify' => 'both',
        'start' || 'left' => 'left',
        _ => align,
      };
      left = len(_a(pp, 'margin-left')) ?? left;
      right = len(_a(pp, 'margin-right')) ?? right;
      first = len(_a(pp, 'text-indent')) ?? first;
      before = len(_a(pp, 'margin-top')) ?? before;
      after = len(_a(pp, 'margin-bottom')) ?? after;
      final lh = _a(pp, 'line-height');
      if (lh != null) {
        if (lh.endsWith('%')) {
          line = (double.tryParse(lh.replaceAll('%', '')) ?? 100) / 100;
          lineRule = 'auto';
        } else if (len(lh) != null) {
          line = len(lh)!;
          lineRule = 'exact';
        }
      }
      final bg = _hex(_a(pp, 'background-color'));
      if (bg != null) shading = bg;
      if (_a(pp, 'break-before') == 'page') pageBreak = true;
    }
    final runs = <RRun>[];
    void walk(XmlElement e, RStyle st) {
      for (final n in e.children) {
        if (n is XmlText) {
          final t = n.value.replaceAll(RegExp(r'[\n\r\t]+'), ' ');
          if (t.isNotEmpty) runs.add(RRun(t, st));
        } else if (n is XmlElement) {
          switch (n.localName) {
            case 'span':
              walk(n, _text(_chain(_a(n, 'style-name'), 'text'), st));
            case 'a':
              final href = _a(n, 'href');
              walk(
                n,
                href == null
                    ? st
                    : st.copyWith(
                      link: href,
                      underline: true,
                      color: st.color ?? 0x0563C1,
                    ),
              );
            case 's':
              runs.add(RRun(' ' * (int.tryParse(_a(n, 'c') ?? '') ?? 1), st));
            case 'tab':
              runs.add(RRun('\t', st));
            case 'line-break':
              runs.add(RRun('\n', st));
            case 'page-number':
              runs.add(RRun('1', st, field: RField.page));
            case 'page-count':
              runs.add(RRun('1', st, field: RField.pages));
            case 'frame':
              final img = _c(n, 'image');
              final href = _a(img, 'href');
              final w = len(_a(n, 'width')) ?? 100;
              final h = len(_a(n, 'height')) ?? 100;
              final b = href == null ? null : _files[href];
              if (b != null) {
                runs.add(RRun('', st, image: RImage(b, w, h)));
              } else {
                final tb = _c(n, 'text-box');
                if (tb != null) {
                  for (final c in tb.childElements.where(
                    (c) => c.localName == 'p',
                  )) {
                    walk(c, st);
                  }
                }
              }
            case 'note':
              break;
            case 'bookmark':
            case 'bookmark-start':
            case 'bookmark-end':
            case 'soft-page-break':
              break;
            default:
              walk(n, st);
          }
        }
      }
    }

    walk(p, base);
    return RPara(
      runs,
      align: align,
      indentLeft: label != null ? left + level * 18 + 18 : left,
      indentRight: right,
      firstLine: label != null ? -18 : first,
      spaceBefore: before,
      spaceAfter: after,
      lineRule: lineRule,
      line: line,
      label: label,
      labelStyle: label == null ? null : base,
      shading: shading,
      heading: isH ? (outline ?? 1) : 0,
      keepNext: isH,
      pageBreakBefore: pageBreak,
      markStyle: base,
    );
  }

  RTable? _table(XmlElement t) {
    final cols = <double>[];
    for (final c in t.descendants.whereType<XmlElement>().where(
      (e) => e.localName == 'table-column',
    )) {
      final s = _styles[_a(c, 'style-name')];
      final w = len(_a(_c(s, 'table-column-properties'), 'column-width')) ?? 0;
      final rep = int.tryParse(_a(c, 'number-columns-repeated') ?? '') ?? 1;
      for (var i = 0; i < rep && cols.length < 200; i++) {
        cols.add(w);
      }
    }
    final rows = <RRow>[];
    for (final r in t.descendants.whereType<XmlElement>().where(
      (e) => e.localName == 'table-row',
    )) {
      final cells = <RCell>[];
      for (final c in r.childElements) {
        if (c.localName == 'covered-table-cell') {
          cells.add(const RCell([], vMerge: 'continue'));
          continue;
        }
        if (c.localName != 'table-cell') continue;
        final s = _styles[_a(c, 'style-name')];
        final cp = _c(s, 'table-cell-properties');
        RBorder? b(String side) {
          final v = _a(cp, 'border-$side') ?? _a(cp, 'border');
          if (v == null || v == 'none') return null;
          final m = RegExp(
            r'([\d.]+\w+)\s+(\w+)\s+(#[0-9a-fA-F]{6})',
          ).firstMatch(v);
          if (m == null) return const RBorder();
          return RBorder(
            width: (len(m[1]) ?? 0.5).clamp(0.25, 4.0),
            color: _hex(m[3]) ?? 0,
            style: m[2] == 'double' ? 'double' : 'single',
          );
        }

        final blocks = <RBlock>[];
        _blocks(c, blocks, 0, null);
        final span = int.tryParse(_a(c, 'number-columns-spanned') ?? '') ?? 1;
        final rspan = int.tryParse(_a(c, 'number-rows-spanned') ?? '') ?? 1;
        cells.add(
          RCell(
            blocks,
            span: span,
            vMerge: rspan > 1 ? 'restart' : null,
            fill: _hex(_a(cp, 'background-color')),
            borders: RBorders(
              top: b('top'),
              left: b('left'),
              bottom: b('bottom'),
              right: b('right'),
            ),
            padLeft: len(_a(cp, 'padding')) ?? 4,
            padRight: len(_a(cp, 'padding')) ?? 4,
            padTop: len(_a(cp, 'padding')) ?? 2,
            padBottom: len(_a(cp, 'padding')) ?? 2,
          ),
        );
        // Columns covered by the span come as covered cells; skip them.
      }
      // Drop covered cells that only stand for horizontal spans.
      final fixed = <RCell>[];
      var skip = 0;
      for (final c in cells) {
        if (skip > 0 && c.vMerge == 'continue' && c.blocks.isEmpty) {
          skip--;
          continue;
        }
        skip = c.span - 1;
        fixed.add(c);
      }
      rows.add(RRow(fixed));
    }
    if (rows.isEmpty) return null;
    return RTable(cols, rows);
  }
}

/// RTF as a formatted document: fonts, sizes, bold / italic / underline /
/// strikethrough, colours, highlight, super/subscript, alignment, indents,
/// spacing, page size and margins, simple tables, pictures (PNG / JPEG)
/// and page breaks.
class RtfRich {
  RtfRich._();

  static const _skip = {
    'stylesheet',
    'info',
    'header',
    'footer',
    'headerl',
    'headerr',
    'headerf', //
    'footerl',
    'footerr',
    'footerf',
    'listtable',
    'listoverridetable',
    'rsidtbl',
    'generator', 'xmlnstbl', 'themedata', 'colorschememapping', 'datastore',
    'latentstyles', 'mmathPr', 'fldinst', 'filetbl', 'revtbl', 'pgdsctbl',
    'bkmkstart', 'bkmkend', 'nonshppict', 'object', 'footnote', 'annotation',
  };

  static const _cp1252High = [
    0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
    0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
  ];

  static RDoc read(String rtf, {String title = ''}) {
    final fonts = <int, String>{};
    final colors = <int?>[];
    // Font and colour tables first.
    final ft = RegExp(
      r'\{\\fonttbl(.*?)\}\s*(?=\{\\colortbl|\{\\stylesheet|\{\\\*|\\)',
      dotAll: true,
    ).firstMatch(rtf);
    if (ft != null) {
      for (final m in RegExp(
        r'\\f(\d+)[^ ;{}]*(?:\s|\\[a-z]+\d*\s?)*([^;{}\\]+);',
      ).allMatches(ft[1]!)) {
        fonts[int.parse(m[1]!)] = m[2]!.trim();
      }
    }
    final ct = RegExp(
      r'\{\\colortbl\s*;?(.*?)\}',
      dotAll: true,
    ).firstMatch(rtf);
    if (ct != null) {
      colors.add(null);
      for (final c in ct[1]!.split(';')) {
        final r = RegExp(r'\\red(\d+)').firstMatch(c),
            g = RegExp(r'\\green(\d+)').firstMatch(c),
            b = RegExp(r'\\blue(\d+)').firstMatch(c);
        if (r == null && g == null && b == null) continue;
        colors.add(
          (int.parse(r?[1] ?? '0') << 16) |
              (int.parse(g?[1] ?? '0') << 8) |
              int.parse(b?[1] ?? '0'),
        );
      }
    }
    final w =
        (int.tryParse(RegExp(r'\\paperw(\d+)').firstMatch(rtf)?[1] ?? '') ??
            11906) /
        20;
    final h =
        (int.tryParse(RegExp(r'\\paperh(\d+)').firstMatch(rtf)?[1] ?? '') ??
            16838) /
        20;
    double mg(String k, double d) =>
        (int.tryParse(RegExp('\\\\marg$k(\\d+)').firstMatch(rtf)?[1] ?? '') ??
            (d * 20)) /
        20;
    final deff =
        int.tryParse(RegExp(r'\\deff(\d+)').firstMatch(rtf)?[1] ?? '') ?? 0;
    // v1.0.17: paragraph styles named "heading N" (the stylesheet is
    // skipped below, so its names are read here).
    final headingStyles = <int, int>{};
    for (final m in RegExp(
      r'\{[^{}]*?\\s(\d+)(?![a-z\d])[^{}]*?\s([^\\{};]+);\}',
    ).allMatches(rtf)) {
      final h = RegExp(
        r'^heading\s*(\d)$',
        caseSensitive: false,
      ).firstMatch(m[2]!.trim());
      if (h != null) headingStyles[int.parse(m[1]!)] = int.parse(h[1]!);
    }

    final blocks = <RBlock>[];
    var st = _St(font: fonts[deff]);
    final stack = <(_St, bool)>[];
    var skip = false;
    var uc = 1;
    var pendingSkip = 0;
    var runs = <RRun>[];
    var p = _Pp();
    // Table state.
    List<RCell>? rowCells;
    List<List<RCell>> tableRows = [];
    List<double> cellX = [];
    List<RBlock> cellBlocks = [];
    var inTable = false;
    // Picture state.
    var inPict = false;
    var pictHex = StringBuffer();
    double pictW = 0, pictH = 0, picScaleX = 100, picScaleY = 100;
    var pictOk = false;
    var pictDepth = 0;

    RStyle rs() => RStyle(
      font: st.font ?? fonts[deff] ?? 'Times New Roman',
      size: st.size,
      bold: st.bold,
      italic: st.italic,
      underline: st.underline,
      strike: st.strike,
      color: st.color < colors.length ? colors[st.color] : null,
      highlight:
          st.highlight > 0 && st.highlight < colors.length
              ? colors[st.highlight]
              : null,
      vertAlign: st.vert,
      caps: st.caps,
    );

    void endPara({bool force = true}) {
      final para = RPara(
        runs,
        align: p.align,
        indentLeft: p.left,
        indentRight: p.right,
        firstLine: p.first,
        spaceBefore: p.before,
        spaceAfter: p.after,
        lineRule: p.lineRule,
        line: p.line,
        heading: p.heading,
        keepNext: p.heading > 0,
        markStyle: rs(),
      );
      runs = <RRun>[];
      if (inTable || p.inTable) {
        cellBlocks.add(para);
      } else {
        if (tableRows.isNotEmpty) {
          blocks.add(_table(tableRows, cellX));
          tableRows = [];
        }
        blocks.add(para);
      }
    }

    void emit(String s) {
      if (skip || inPict) return;
      if (runs.isNotEmpty &&
          runs.last.image == null &&
          identical(runs.last.style, _lastStyle) &&
          _lastSt == st.key) {
        runs[runs.length - 1] = RRun(runs.last.text + s, runs.last.style);
      } else {
        final style = rs();
        _lastStyle = style;
        _lastSt = st.key;
        runs.add(RRun(s, style));
      }
    }

    var i = 0;
    final n = rtf.length;
    var depth = 0;
    while (i < n) {
      final c = rtf[i];
      if (c == '{') {
        stack.add((st.copy(), skip));
        depth++;
        i++;
        continue;
      }
      if (c == '}') {
        if (inPict && depth == pictDepth) {
          inPict = false;
          if (pictOk && pictHex.isNotEmpty) {
            final hex = pictHex.toString().replaceAll(
              RegExp(r'[^0-9a-fA-F]'),
              '',
            );
            final bytes = Uint8List(hex.length ~/ 2);
            for (var k = 0; k < bytes.length; k++) {
              bytes[k] = int.parse(hex.substring(k * 2, k * 2 + 2), radix: 16);
            }
            runs.add(
              RRun(
                '',
                rs(),
                image: RImage(
                  bytes,
                  pictW * picScaleX / 100,
                  pictH * picScaleY / 100,
                ),
              ),
            );
          }
          pictHex = StringBuffer();
        }
        if (stack.isNotEmpty) {
          final (s, k) = stack.removeLast();
          st = s;
          skip = k;
        }
        depth--;
        pendingSkip = 0;
        i++;
        continue;
      }
      if (c == '\\') {
        if (i + 1 >= n) break;
        final d = rtf[i + 1];
        if (d == '\\' || d == '{' || d == '}') {
          if (pendingSkip > 0) {
            pendingSkip--;
          } else {
            emit(d);
          }
          i += 2;
          continue;
        }
        if (d == '\'') {
          final v = int.tryParse(
            i + 4 <= n ? rtf.substring(i + 2, i + 4) : '',
            radix: 16,
          );
          i += 4;
          if (pendingSkip > 0) {
            pendingSkip--;
            continue;
          }
          if (v != null)
            emit(
              String.fromCharCode(
                v >= 0x80 && v < 0xA0 ? _cp1252High[v - 0x80] : v,
              ),
            );
          continue;
        }
        if (d == '*') {
          skip = true;
          i += 2;
          continue;
        }
        if (d == '~') {
          emit('\u00A0');
          i += 2;
          continue;
        }
        if (d == '-' || d == '_') {
          if (d == '_') emit('-');
          i += 2;
          continue;
        }
        if (d == '\n' || d == '\r') {
          if (!skip) endPara();
          i += 2;
          continue;
        }
        var j = i + 1;
        while (j < n && RegExp(r'[a-zA-Z]').hasMatch(rtf[j])) {
          j++;
        }
        final word = rtf.substring(i + 1, j);
        var k = j;
        if (k < n && (rtf[k] == '-' || RegExp(r'\d').hasMatch(rtf[k]))) {
          k++;
          while (k < n && RegExp(r'\d').hasMatch(rtf[k])) {
            k++;
          }
        }
        final param = int.tryParse(rtf.substring(j, k));
        if (k < n && rtf[k] == ' ') k++;
        i = k;
        if (word.isEmpty) continue;
        if (word == 'fonttbl' || word == 'colortbl') {
          skip = true;
          continue;
        }
        if (_skip.contains(word)) {
          skip = true;
          continue;
        }
        if (word == 'pict') {
          inPict = true;
          pictDepth = depth;
          pictOk = false;
          pictW = pictH = 0;
          picScaleX = picScaleY = 100;
          continue;
        }
        if (inPict) {
          switch (word) {
            case 'pngblip':
            case 'jpegblip':
              pictOk = true;
            case 'picwgoal':
              pictW = (param ?? 0) / 20;
            case 'pichgoal':
              pictH = (param ?? 0) / 20;
            case 'picscalex':
              picScaleX = (param ?? 100).toDouble();
            case 'picscaley':
              picScaleY = (param ?? 100).toDouble();
          }
          continue;
        }
        if (skip) continue;
        final on = param == null || param != 0;
        switch (word) {
          case 'par':
            endPara();
          case 'line':
            emit('\n');
          case 'tab':
            emit('\t');
          case 'page':
            endPara();
            blocks.add(const RPageBreak());
          case 'pard':
            p = _Pp();
            inTable = false;
          case 's':
            p.heading = headingStyles[param ?? 0] ?? p.heading;
          case 'outlinelevel':
            if (param != null && param >= 0 && param < 9) p.heading = param + 1;
          case 'plain':
            st = _St(font: fonts[deff]);
          case 'b':
            st.bold = on;
          case 'i':
            st.italic = on;
          case 'ul':
          case 'uld':
          case 'uldb':
          case 'ulw':
            st.underline = on;
          case 'ulnone':
            st.underline = false;
          case 'strike':
          case 'striked':
            st.strike = on;
          case 'caps':
            st.caps = on;
          case 'super':
            st.vert = 1;
          case 'sub':
            st.vert = -1;
          case 'nosupersub':
            st.vert = 0;
          case 'fs':
            st.size = (param ?? 24) / 2;
          case 'f':
            st.font = fonts[param ?? 0] ?? st.font;
          case 'cf':
            st.color = param ?? 0;
          case 'highlight':
          case 'cb':
            st.highlight = param ?? 0;
          case 'ql':
            p.align = 'left';
          case 'qc':
            p.align = 'center';
          case 'qr':
            p.align = 'right';
          case 'qj':
            p.align = 'both';
          case 'li':
            p.left = (param ?? 0) / 20;
          case 'ri':
            p.right = (param ?? 0) / 20;
          case 'fi':
            p.first = (param ?? 0) / 20;
          case 'sb':
            p.before = (param ?? 0) / 20;
          case 'sa':
            p.after = (param ?? 0) / 20;
          case 'sl':
            final v = param ?? 0;
            if (v > 0) {
              p.lineRule = 'atLeast';
              p.line = v / 20;
            } else if (v < 0) {
              p.lineRule = 'exact';
              p.line = -v / 20;
            }
          case 'slmult':
            if (param == 1 && p.lineRule == 'atLeast') {
              p.lineRule = 'auto';
              p.line = p.line / 12;
            }
          case 'uc':
            uc = param ?? 1;
          case 'u':
            if (param != null) {
              var v = param;
              if (v < 0) v += 65536;
              emit(String.fromCharCode(v));
              pendingSkip = uc;
            }
          case 'emdash':
            emit('—');
          case 'endash':
            emit('–');
          case 'bullet':
            emit('•');
          case 'lquote':
            emit('‘');
          case 'rquote':
            emit('’');
          case 'ldblquote':
            emit('“');
          case 'rdblquote':
            emit('”');
          case 'trowd':
            rowCells = [];
            cellX = [];
            inTable = true;
          case 'cellx':
            cellX.add((param ?? 0) / 20);
          case 'intbl':
            inTable = true;
            p.inTable = true;
          case 'cell':
            endPara();
            rowCells ??= [];
            rowCells.add(
              RCell(
                [...cellBlocks],
                borders: const RBorders(
                  top: RBorder(),
                  left: RBorder(),
                  bottom: RBorder(),
                  right: RBorder(),
                ),
              ),
            );
            cellBlocks = [];
          case 'row':
            if (rowCells != null) tableRows.add(rowCells);
            rowCells = [];
            inTable = false;
            p.inTable = false;
        }
        continue;
      }
      if (c == '\r' || c == '\n') {
        i++;
        continue;
      }
      if (inPict) {
        pictHex.write(c);
        i++;
        continue;
      }
      if (pendingSkip > 0) {
        pendingSkip--;
      } else {
        emit(c);
      }
      i++;
    }
    if (runs.isNotEmpty) endPara();
    if (tableRows.isNotEmpty) blocks.add(_table(tableRows, cellX));
    return RDoc([
      RSection(
        pageWidth: w,
        pageHeight: h,
        marginLeft: mg('l', 90),
        marginRight: mg('r', 90),
        marginTop: mg('t', 72),
        marginBottom: mg('b', 72),
        blocks: blocks,
      ),
    ], title: title);
  }

  static RStyle? _lastStyle;
  static String? _lastSt;

  static RTable _table(List<List<RCell>> rows, List<double> cellX) {
    final grid = <double>[];
    var prev = 0.0;
    for (final x in cellX) {
      grid.add((x - prev).clamp(10.0, 2000.0));
      prev = x;
    }
    return RTable(grid, [for (final r in rows) RRow(r)]);
  }
}

class _St {
  String? font;
  double size = 12;
  bool bold = false,
      italic = false,
      underline = false,
      strike = false,
      caps = false;
  int color = 0, highlight = 0, vert = 0;
  _St({this.font});
  _St copy() =>
      _St(font: font)
        ..size = size
        ..bold = bold
        ..italic = italic
        ..underline = underline
        ..strike = strike
        ..caps = caps
        ..color = color
        ..highlight = highlight
        ..vert = vert;
  String get key =>
      '$font|$size|$bold|$italic|$underline|$strike|$caps|$color|$highlight|$vert';
}

class _Pp {
  String align = 'left';
  double left = 0, right = 0, first = 0, before = 0, after = 0;
  String lineRule = 'auto';
  double line = 1.0;
  bool inTable = false;

  /// Heading level (v1.0.17): from \\outlinelevel or a "heading N" style.
  int heading = 0;
}
