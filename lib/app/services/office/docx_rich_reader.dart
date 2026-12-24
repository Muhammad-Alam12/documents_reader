import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../convert/rich/rich_model.dart';
import 'office_zip.dart';

/// Reads a .docx into an [RDoc] for Word -> PDF: styles (document
/// defaults, paragraph / character / table styles with `basedOn`
/// inheritance and table conditional formatting), theme fonts and colours,
/// numbering (bullets and numbered lists with their indents), run and
/// paragraph formatting, tables (grid widths, borders, shading, merged
/// cells, row heights, header rows), inline and floating pictures, text
/// boxes, sections (paper size, orientation, margins, columns), headers and
/// footers with page numbers, page breaks, links and footnotes.
/// Pure Dart; run it in a background isolate.
class DocxRichReader {
  DocxRichReader._(this._arc);

  final Archive _arc;
  final _styles = <String, XmlElement>{};
  String? _defaultPara, _defaultTable, _defaultChar;
  XmlElement? _defRPr, _defPPr;
  final _theme = <String, int>{};
  String _minorFont = 'Calibri', _majorFont = 'Calibri Light';
  String? _minorEa, _majorEa;
  final _abstract = <String, XmlElement>{};
  final _nums = <String, XmlElement>{};
  final _counters = <String, List<int>>{};
  final _numStarted = <String, List<bool>>{};
  double _defaultTab = 36;
  bool _evenOdd = false;
  final _footnotes = <String, XmlElement>{};
  final _footnoteOrder = <(int, List<RBlock>)>[];
  final _notes = <String>{};

  static const _emu = 12700.0;

  static RDoc read(List<int> bytes, {String title = ''}) =>
      DocxRichReader._(OfficeArchive.decode(bytes))._read(title);

  // ------------------------------------------------------------ helpers
  XmlDocument? _xml(String path) {
    final f = _arc.findFile(path);
    if (f == null) return null;
    try {
      return XmlDocument.parse(
        utf8.decode(f.content as List<int>, allowMalformed: true),
      );
    } catch (_) {
      return null;
    }
  }

  Uint8List? _bytes(String path) {
    final f = _arc.findFile(path);
    return f == null ? null : Uint8List.fromList(f.content as List<int>);
  }

  static XmlElement? _c(XmlElement? e, String local) {
    if (e == null) return null;
    for (final c in e.childElements) {
      if (c.localName == local) return c;
    }
    return null;
  }

  static Iterable<XmlElement> _cs(XmlElement? e, String local) =>
      e == null ? const [] : e.childElements.where((c) => c.localName == local);

  static String? _a(XmlElement? e, String local) {
    if (e == null) return null;
    for (final a in e.attributes) {
      if (a.localName == local) return a.value;
    }
    return null;
  }

  static double? _num(XmlElement? e, String local) =>
      double.tryParse(_a(e, local) ?? '');

  /// A toggle such as `<w:b/>` or `<w:b w:val="0"/>`.
  static bool? _on(XmlElement? parent, String local) {
    final e = _c(parent, local);
    if (e == null) return null;
    final v = _a(e, 'val');
    return v == null ||
        !(v == '0' || v == 'false' || v == 'off' || v == 'none');
  }

  final _relCache = <String, Map<String, (String, bool)>>{};

  /// Relationship id -> (target path or URL, external).
  Map<String, (String, bool)> _rels(String part) => _relCache.putIfAbsent(
    part,
    () {
      final dir =
          part.contains('/') ? part.substring(0, part.lastIndexOf('/')) : '';
      final name = part.split('/').last;
      final doc = _xml('$dir/_rels/$name.rels');
      final out = <String, (String, bool)>{};
      if (doc == null) return out;
      for (final r in doc.findAllElements('Relationship', namespaceUri: '*')) {
        final ext = r.getAttribute('TargetMode') == 'External';
        var t = r.getAttribute('Target') ?? '';
        if (!ext) t = _resolve(dir, t);
        out[r.getAttribute('Id') ?? ''] = (t, ext);
      }
      return out;
    },
  );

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

  static int? _hex(String? v) {
    if (v == null || v == 'auto' || v.length != 6) return null;
    return int.tryParse(v, radix: 16);
  }

  int? _color(
    XmlElement? e, {
    String val = 'val',
    String theme = 'themeColor',
  }) {
    if (e == null) return null;
    final t = _a(e, theme);
    if (t != null) {
      final key = switch (t) {
        'text1' || 'dark1' => 'dk1',
        'background1' || 'light1' => 'lt1',
        'text2' || 'dark2' => 'dk2',
        'background2' || 'light2' => 'lt2',
        'hyperlink' => 'hlink',
        'followedHyperlink' => 'folHlink',
        _ => t,
      };
      var c = _theme[key];
      if (c != null) {
        final tint = int.tryParse(
          _a(e, theme == 'themeFill' ? 'themeFillTint' : 'themeTint') ?? '',
          radix: 16,
        );
        final shade = int.tryParse(
          _a(e, theme == 'themeFill' ? 'themeFillShade' : 'themeShade') ?? '',
          radix: 16,
        );
        int ch(int v) {
          var x = v.toDouble();
          if (tint != null) x = x + (255 - x) * (1 - tint / 255);
          if (shade != null) x = x * shade / 255;
          return x.round().clamp(0, 255);
        }

        c =
            (ch((c >> 16) & 0xFF) << 16) |
            (ch((c >> 8) & 0xFF) << 8) |
            ch(c & 0xFF);
        return c;
      }
    }
    return _hex(_a(e, val));
  }

  // ---------------------------------------------------------- loading
  void _loadTheme() {
    final doc = _xml('word/theme/theme1.xml');
    if (doc == null) return;
    final scheme =
        doc.findAllElements('clrScheme', namespaceUri: '*').firstOrNull;
    for (final c in scheme?.childElements ?? const <XmlElement>[]) {
      for (final v in c.childElements) {
        final hex =
            v.localName == 'srgbClr'
                ? _hex(v.getAttribute('val'))
                : v.localName == 'sysClr'
                ? _hex(v.getAttribute('lastClr'))
                : null;
        if (hex != null) _theme[c.localName] = hex;
      }
    }
    final fs = doc.findAllElements('fontScheme', namespaceUri: '*').firstOrNull;
    String? face(String which, String script) =>
        _a(_c(_c(fs, which), script), 'typeface');
    _majorFont = face('majorFont', 'latin') ?? _majorFont;
    _minorFont = face('minorFont', 'latin') ?? _minorFont;
    _majorEa = face('majorFont', 'ea');
    _minorEa = face('minorFont', 'ea');
  }

  void _loadStyles() {
    final doc = _xml('word/styles.xml');
    if (doc == null) return;
    final root = doc.rootElement;
    final dd = _c(root, 'docDefaults');
    _defRPr = _c(_c(dd, 'rPrDefault'), 'rPr');
    _defPPr = _c(_c(dd, 'pPrDefault'), 'pPr');
    for (final s in _cs(root, 'style')) {
      final id = _a(s, 'styleId');
      if (id == null) continue;
      _styles[id] = s;
      final def = _a(s, 'default');
      if (def == '1' || def == 'true') {
        switch (_a(s, 'type')) {
          case 'paragraph':
            _defaultPara = id;
          case 'table':
            _defaultTable = id;
          case 'character':
            _defaultChar = id;
        }
      }
    }
  }

  void _loadNumbering() {
    final doc = _xml('word/numbering.xml');
    if (doc == null) return;
    for (final a in _cs(doc.rootElement, 'abstractNum')) {
      final id = _a(a, 'abstractNumId');
      if (id != null) _abstract[id] = a;
    }
    for (final n in _cs(doc.rootElement, 'num')) {
      final id = _a(n, 'numId');
      if (id != null) _nums[id] = n;
    }
  }

  void _loadSettings() {
    final doc = _xml('word/settings.xml');
    if (doc == null) return;
    final t = _num(_c(doc.rootElement, 'defaultTabStop'), 'val');
    if (t != null && t > 0) _defaultTab = t / 20;
    _evenOdd = _on(doc.rootElement, 'evenAndOddHeaders') ?? false;
  }

  void _loadFootnotes() {
    final doc = _xml('word/footnotes.xml');
    if (doc == null) return;
    for (final f in _cs(doc.rootElement, 'footnote')) {
      final t = _a(f, 'type');
      if (t == 'separator' || t == 'continuationSeparator') continue;
      final id = _a(f, 'id');
      if (id != null) _footnotes[id] = f;
    }
  }

  /// Style chain, base first.
  List<XmlElement> _chain(String? id) {
    final out = <XmlElement>[];
    final seen = <String>{};
    var cur = id;
    while (cur != null && seen.add(cur)) {
      final s = _styles[cur];
      if (s == null) break;
      out.insert(0, s);
      cur = _a(_c(s, 'basedOn'), 'val');
    }
    return out;
  }

  // ------------------------------------------------------------- read
  RDoc _read(String title) {
    _loadTheme();
    _loadStyles();
    _loadNumbering();
    _loadSettings();
    _loadFootnotes();
    final doc = _xml('word/document.xml');
    if (doc == null) throw const FormatException('This is not a Word document');
    final root = doc.rootElement;
    final body = _c(root, 'body');
    if (body == null) return RDoc(const [], title: title);
    int? background;
    final bg = _c(root, 'background');
    if (bg != null) {
      final c = _color(bg, val: 'color', theme: 'themeColor');
      if (c != null && c != 0xFFFFFF) background = c;
    }
    const part = 'word/document.xml';
    final sections = <RSection>[];
    var cur = <RBlock>[];
    for (final e in body.childElements) {
      if (e.localName == 'sectPr') continue;
      _block(e, part, cur, null);
      // A section ends with a paragraph holding a sectPr.
      if (e.localName == 'p') {
        final sp = _c(_c(e, 'pPr'), 'sectPr');
        if (sp != null) {
          sections.add(_section(sp, part, cur, background));
          cur = <RBlock>[];
        }
      }
    }
    final last = _c(body, 'sectPr');
    if (_footnoteOrder.isNotEmpty) {
      cur.add(
        const RPara(
          [RRun('', RStyle(size: 4))],
          borders: RBorders(top: RBorder(width: 0.5, color: 0x808080)),
          spaceBefore: 12,
          indentRight: 300,
        ),
      );
      for (final (n, blocks) in _footnoteOrder) {
        for (var i = 0; i < blocks.length; i++) {
          final b = blocks[i];
          if (i == 0 && b is RPara) {
            cur.add(
              RPara(
                [
                  RRun(
                    '$n ',
                    (b.runs.firstOrNull?.style ?? const RStyle(size: 9))
                        .copyWith(vertAlign: 1),
                  ),
                  ...b.runs,
                ],
                align: b.align,
                spaceAfter: 2,
              ),
            );
          } else {
            cur.add(b);
          }
        }
      }
    }
    if (last != null || sections.isEmpty || cur.isNotEmpty) {
      sections.add(_section(last, part, cur, background));
    }
    return RDoc(sections, title: title, notes: _notes.toList());
  }

  RSection _section(
    XmlElement? sp,
    String part,
    List<RBlock> blocks,
    int? background,
  ) {
    final pgSz = _c(sp, 'pgSz');
    var w = (_num(pgSz, 'w') ?? 11906) / 20;
    var h = (_num(pgSz, 'h') ?? 16838) / 20;
    if (_a(pgSz, 'orient') == 'landscape' && w < h) {
      final t = w;
      w = h;
      h = t;
    }
    final m = _c(sp, 'pgMar');
    double mg(String k, double d) => (_num(m, k) ?? d * 20) / 20;
    final gutter = mg('gutter', 0);
    // A section without its own header/footer keeps the previous one's.
    List<RBlock>? hf(String kind, String type) {
      final key = '$kind/$type';
      final has = _cs(
        sp,
        '${kind}Reference',
      ).any((r) => (_a(r, 'type') ?? 'default') == type);
      if (!has) return _lastHF[key];
      return _lastHF[key] = _hfRead(sp, part, kind, type);
    }

    final cols = _c(sp, 'cols');
    final n = int.tryParse(_a(cols, 'num') ?? '') ?? 1;
    final start = int.tryParse(_a(_c(sp, 'pgNumType'), 'start') ?? '');
    return RSection(
      pageWidth: w,
      pageHeight: h,
      marginTop: mg('top', 72).abs(),
      marginBottom: mg('bottom', 72).abs(),
      marginLeft: mg('left', 72) + gutter,
      marginRight: mg('right', 72),
      headerDistance: mg('header', 36),
      footerDistance: mg('footer', 36),
      header: hf('header', 'default') ?? const [],
      footer: hf('footer', 'default') ?? const [],
      firstHeader: hf('header', 'first'),
      firstFooter: hf('footer', 'first'),
      evenHeader: _evenOdd ? hf('header', 'even') : null,
      evenFooter: _evenOdd ? hf('footer', 'even') : null,
      titlePage: _on(sp, 'titlePg') ?? false,
      blocks: blocks,
      pageStart: start,
      background: background,
      columns: n.clamp(1, 6),
      columnSpace:
          (_num(cols, 'space') ?? _num(_c(cols, 'col'), 'space') ?? 720) / 20,
      continuous: _a(_c(sp, 'type'), 'val') == 'continuous',
    );
  }

  final _lastHF = <String, List<RBlock>?>{};

  List<RBlock>? _hfRead(XmlElement? sp, String part, String kind, String type) {
    for (final r in _cs(sp, '${kind}Reference')) {
      if ((_a(r, 'type') ?? 'default') != type) continue;
      final target = _rels(part)[_a(r, 'id')];
      if (target == null) return null;
      final x = _xml(target.$1);
      if (x == null) return null;
      final out = <RBlock>[];
      for (final e in x.rootElement.childElements) {
        _block(e, target.$1, out, null);
      }
      return out;
    }
    return null;
  }

  // ----------------------------------------------------------- blocks
  void _block(XmlElement e, String part, List<RBlock> out, _TblCtx? tc) {
    switch (e.localName) {
      case 'p':
        _para(e, part, out, tc);
      case 'tbl':
        final t = _table(e, part);
        if (t != null) out.add(t);
      case 'sdt':
        for (final c
            in _c(e, 'sdtContent')?.childElements ?? const <XmlElement>[]) {
          _block(c, part, out, tc);
        }
      case 'customXml':
      case 'ins':
      case 'moveTo':
        for (final c in e.childElements) {
          _block(c, part, out, tc);
        }
      case 'AlternateContent':
        final ch = _c(e, 'Choice') ?? _c(e, 'Fallback');
        for (final c in ch?.childElements ?? const <XmlElement>[]) {
          _block(c, part, out, tc);
        }
    }
  }

  // ------------------------------------------------- paragraph props
  _P _pProps(XmlElement? pPr, _TblCtx? tc) {
    final p = _P();
    p.apply(_defPPr, this);
    final styleId = _a(_c(pPr, 'pStyle'), 'val') ?? _defaultPara;
    // A table style's paragraph formatting beats the default paragraph
    // style (Word's rule), but not a style the paragraph chose.
    final tableWins = styleId == _defaultPara;
    if (tc != null && !tableWins) {
      for (final x in tc.pPrs) {
        p.apply(x, this);
      }
    }
    for (final s in _chain(styleId)) {
      p.apply(_c(s, 'pPr'), this);
    }
    if (tc != null && tableWins) {
      for (final x in tc.pPrs) {
        p.apply(x, this);
      }
    }
    p.styleId = styleId;
    // Numbering indents sit between the style and the paragraph's own.
    final direct = _P()..apply(pPr, this);
    final numId = direct.numId ?? p.numId;
    final ilvl = direct.ilvl ?? p.ilvl ?? 0;
    if (numId != null && numId != '0') {
      final lvl = _level(numId, ilvl);
      p.apply(_c(lvl, 'pPr'), this, indentOnly: true);
    }
    p.apply(pPr, this);
    p.numId = numId;
    p.ilvl = ilvl;
    return p;
  }

  XmlElement? _level(String numId, int ilvl) {
    final num = _nums[numId];
    if (num == null) return null;
    for (final o in _cs(num, 'lvlOverride')) {
      if (_a(o, 'ilvl') == '$ilvl') {
        final l = _c(o, 'lvl');
        if (l != null) return l;
      }
    }
    var abs = _abstract[_a(_c(num, 'abstractNumId'), 'val')];
    // numStyleLink: the list is defined by a numbering style.
    final link = _a(_c(abs, 'numStyleLink'), 'val');
    if (link != null) {
      final st = _styles[link];
      final nid = _a(_c(_c(_c(st, 'pPr'), 'numPr'), 'numId'), 'val');
      final n2 = nid == null ? null : _nums[nid];
      abs = _abstract[_a(_c(n2, 'abstractNumId'), 'val')] ?? abs;
    }
    for (final l in _cs(abs, 'lvl')) {
      if (_a(l, 'ilvl') == '$ilvl') return l;
    }
    return null;
  }

  int _startOf(String numId, int ilvl) {
    final num = _nums[numId];
    for (final o in _cs(num, 'lvlOverride')) {
      if (_a(o, 'ilvl') == '$ilvl') {
        final s = int.tryParse(_a(_c(o, 'startOverride'), 'val') ?? '');
        if (s != null) return s;
      }
    }
    return int.tryParse(_a(_c(_level(numId, ilvl), 'start'), 'val') ?? '') ?? 1;
  }

  /// The label of the next item of list [numId] at [ilvl].
  (String, XmlElement?)? _label(String numId, int ilvl) {
    final lvl = _level(numId, ilvl);
    if (lvl == null) return null;
    final fmt = _a(_c(lvl, 'numFmt'), 'val') ?? 'decimal';
    // Counters are per abstract list (lists sharing one continue).
    final num = _nums[numId];
    final key = _a(_c(num, 'abstractNumId'), 'val') ?? numId;
    final counts = _counters.putIfAbsent(key, () => List.filled(9, 0));
    final started = _numStarted.putIfAbsent(key, () => List.filled(9, false));
    if (!started[ilvl]) {
      counts[ilvl] = _startOf(numId, ilvl) - 1;
      started[ilvl] = true;
    }
    counts[ilvl]++;
    for (var k = ilvl + 1; k < 9; k++) {
      started[k] = false;
    }
    if (fmt == 'none') return ('', lvl);
    var text = _a(_c(lvl, 'lvlText'), 'val') ?? '';
    if (fmt == 'bullet') {
      final font = _a(_c(_c(lvl, 'rPr'), 'rFonts'), 'ascii') ?? '';
      return (_bullet(text, font), lvl);
    }
    text = text.replaceAllMapped(RegExp(r'%(\d)'), (m) {
      final l = int.parse(m[1]!) - 1;
      if (l < 0 || l > 8) return '';
      if (!started[l] && l != ilvl) {
        counts[l] = _startOf(numId, l);
        started[l] = true;
      }
      final lf =
          l == ilvl
              ? fmt
              : (_a(_c(_level(numId, l), 'numFmt'), 'val') ?? 'decimal');
      final isLgl = _c(lvl, 'isLgl') != null;
      return _fmtNum(counts[l], isLgl ? 'decimal' : lf);
    });
    return (text, lvl);
  }

  static String _bullet(String t, String font) {
    if (t.isEmpty) return '•';
    final cp = t.runes.first;
    final code = cp >= 0xF000 && cp <= 0xF0FF ? cp - 0xF000 : cp;
    final f = font.toLowerCase();
    if (f.contains('symbol')) {
      return switch (code) {
        0xB7 => '•',
        0xA8 => '♦',
        0xD8 => '¬',
        0x6F => '○',
        _ => '•',
      };
    }
    if (f.contains('wingdings')) {
      return switch (code) {
        0xA7 => '▪',
        0xA8 => '◆',
        0x6E => '■',
        0x6C => '●',
        0x71 => '❑',
        0x76 => '❖',
        0xD8 => '➢',
        0xE0 => '➢',
        0xFC => '✓',
        0xFB => '✗',
        0x9F => '•',
        _ => '•',
      };
    }
    if (cp >= 0xF000 && cp <= 0xF0FF) return '•';
    return t;
  }

  static String _fmtNum(int n, String fmt) {
    switch (fmt) {
      case 'lowerLetter':
      case 'upperLetter':
        var s = '';
        var v = n;
        if (v <= 0) return '$n';
        final reps = (v - 1) ~/ 26 + 1;
        s = String.fromCharCode(97 + (v - 1) % 26) * reps;
        return fmt == 'upperLetter' ? s.toUpperCase() : s;
      case 'lowerRoman':
      case 'upperRoman':
        final r = _roman(n);
        return fmt == 'lowerRoman' ? r.toLowerCase() : r;
      case 'decimalZero':
        return n < 10 ? '0$n' : '$n';
      case 'ordinal':
        return '$n${_ordinal(n)}';
      default:
        return '$n';
    }
  }

  static String _ordinal(int n) {
    if (n % 100 >= 11 && n % 100 <= 13) return 'th';
    return switch (n % 10) {
      1 => 'st',
      2 => 'nd',
      3 => 'rd',
      _ => 'th',
    };
  }

  static String _roman(int n) {
    if (n <= 0 || n > 3999) return '$n';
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

  // ------------------------------------------------------- run props
  _R _rBase(_P p, _TblCtx? tc) {
    final r = _R();
    r.apply(_defRPr, this);
    final tableWins = p.styleId == _defaultPara;
    if (tc != null && !tableWins) {
      for (final x in tc.rPrs) {
        r.apply(x, this);
      }
    }
    for (final s in _chain(p.styleId)) {
      r.apply(_c(s, 'rPr'), this);
    }
    if (tc != null && tableWins) {
      for (final x in tc.rPrs) {
        r.apply(x, this);
      }
    }
    return r;
  }

  _R _rProps(_R base, XmlElement? rPr) {
    final r = base.copy();
    final cs = _a(_c(rPr, 'rStyle'), 'val') ?? _defaultChar;
    if (cs != null) {
      for (final s in _chain(cs)) {
        r.apply(_c(s, 'rPr'), this);
      }
    }
    r.apply(rPr, this);
    return r;
  }

  String _fontOf(_R r) {
    String themed(String? t) => switch (t) {
      'majorHAnsi' || 'majorAscii' || 'majorBidi' => _majorFont,
      'minorHAnsi' || 'minorAscii' || 'minorBidi' => _minorFont,
      'majorEastAsia' => _majorEa ?? _majorFont,
      'minorEastAsia' => _minorEa ?? _minorFont,
      _ => _minorFont,
    };
    if (r.asciiTheme != null) return themed(r.asciiTheme);
    return r.ascii ?? _minorFont;
  }

  RStyle _style(_R r) => RStyle(
    font: _fontOf(r),
    size: r.size ?? 10,
    bold: r.bold ?? false,
    italic: r.italic ?? false,
    underline: r.underline != null && r.underline != 'none',
    doubleUnderline: r.underline == 'double',
    strike: (r.strike ?? false) || (r.dstrike ?? false),
    color: r.color,
    highlight: r.highlight,
    vertAlign: r.vert,
    caps: r.caps ?? false,
    smallCaps: r.smallCaps ?? false,
    spacing: r.spacing ?? 0,
    hidden: r.hidden ?? false,
  );

  // -------------------------------------------------------- paragraph
  void _para(XmlElement pe, String part, List<RBlock> out, _TblCtx? tc) {
    final pPr = _c(pe, 'pPr');
    final p = _pProps(pPr, tc);
    final base = _rBase(p, tc);
    final markR = _rProps(base, _c(pPr, 'rPr'));
    final mark = _style(markR);

    String? label;
    RStyle? labelStyle;
    if (p.numId != null && p.numId != '0') {
      final l = _label(p.numId!, p.ilvl ?? 0);
      if (l != null) {
        label = l.$1;
        final lr = markR.copy()..apply(_c(l.$2, 'rPr'), this);
        // Bullet glyph fonts are mapped to Unicode characters.
        final ls = _style(lr);
        final fontName = ls.font?.toLowerCase() ?? '';
        labelStyle =
            fontName.contains('symbol') ||
                    fontName.contains('wingdings') ||
                    fontName.contains('webdings')
                ? ls.copyWith(font: mark.font, underline: false)
                : ls.copyWith(underline: false);
        final suff = _a(_c(l.$2, 'suff'), 'val');
        if (suff == 'space') label = '$label ';
      }
    }

    final runs = <RRun>[];
    final floats = <RFloat>[];
    final pending = <RBlock>[]; // blocks split off by page breaks
    final inlineBlocks = <RBlock>[]; // wrapped pictures shown as blocks
    var pageBreakBefore = p.pageBreakBefore ?? false;

    RPara make(List<RRun> rs, {bool first = true}) => RPara(
      rs,
      align: p.align ?? 'left',
      indentLeft: p.left ?? 0,
      indentRight: p.right ?? 0,
      firstLine: p.firstLine ?? 0,
      spaceBefore: p.before ?? 0,
      spaceAfter: p.after ?? 0,
      lineRule: p.lineRule ?? 'auto',
      line: p.line ?? 1.0,
      label: first ? label : null,
      labelStyle: labelStyle,
      tabs: p.tabs,
      defaultTab: _defaultTab,
      shading: p.shading,
      borders: p.borders,
      pageBreakBefore: first && pageBreakBefore,
      keepNext: p.keepNext ?? false,
      rtl: p.bidi ?? false,
      heading: _headingOf(p),
      floats: first ? floats : const [],
      markStyle: mark,
    );

    var firstPart = true;
    final fields = <_Field>[];

    void emitBreak([bool column = false]) {
      final blank = runs.every(
        (r) => r.text.trim().isEmpty && r.image == null && r.field == null,
      );
      if (!blank || floats.isNotEmpty) {
        pending.add(make([...runs], first: firstPart));
        firstPart = false;
      }
      pending.add(RPageBreak(column: column));
      runs.clear();
      pageBreakBefore = false;
    }

    void walk(XmlElement parent, String? link) {
      for (final e in parent.childElements) {
        switch (e.localName) {
          case 'r':
            _run(
              e,
              part,
              base,
              link,
              runs,
              floats,
              inlineBlocks,
              fields,
              emitBreak,
            );
          case 'hyperlink':
            String? url;
            final id = _a(e, 'id');
            if (id != null) url = _rels(part)[id]?.$1;
            url ??= _a(e, 'anchor') == null ? null : '#${_a(e, 'anchor')}';
            walk(e, url);
          case 'fldSimple':
            final instr = (_a(e, 'instr') ?? '').trim().toUpperCase();
            final st = _style(_rProps(base, _c(_c(e, 'r'), 'rPr')));
            if (instr.startsWith('PAGE')) {
              runs.add(RRun('1', st, field: RField.page));
            } else if (instr.startsWith('NUMPAGES') ||
                instr.startsWith('SECTIONPAGES')) {
              runs.add(RRun('1', st, field: RField.pages));
            } else {
              walk(e, link);
            }
          case 'ins':
          case 'moveTo':
          case 'smartTag':
          case 'customXml':
          case 'dir':
          case 'bdo':
            walk(e, link);
          case 'sdt':
            final c = _c(e, 'sdtContent');
            if (c != null) walk(c, link);
          case 'AlternateContent':
            final ch = _c(e, 'Choice') ?? _c(e, 'Fallback');
            if (ch != null) walk(ch, link);
        }
      }
    }

    walk(pe, null);
    out.addAll(pending);
    out.addAll(inlineBlocks);
    var para = make(runs, first: firstPart);
    // Contextual spacing: no space between paragraphs of the same style.
    final prev = out.isEmpty ? null : out.last;
    if ((p.contextual ?? false) &&
        prev is RPara &&
        _styleOf[prev] == p.styleId &&
        pending.isEmpty &&
        inlineBlocks.isEmpty) {
      out[out.length - 1] = _respace(prev, after: 0);
      para = _respace(para, before: 0);
    }
    _styleOf[para] = p.styleId ?? '';
    out.add(para);
  }

  final _styleOf = Expando<String>();

  static RPara _respace(RPara p, {double? before, double? after}) => RPara(
    p.runs,
    align: p.align,
    indentLeft: p.indentLeft,
    indentRight: p.indentRight,
    firstLine: p.firstLine,
    spaceBefore: before ?? p.spaceBefore,
    spaceAfter: after ?? p.spaceAfter,
    lineRule: p.lineRule,
    line: p.line,
    label: p.label,
    labelStyle: p.labelStyle,
    tabs: p.tabs,
    defaultTab: p.defaultTab,
    shading: p.shading,
    borders: p.borders,
    pageBreakBefore: p.pageBreakBefore,
    keepNext: p.keepNext,
    rtl: p.rtl,
    heading: p.heading,
    floats: p.floats,
    markStyle: p.markStyle,
  );

  int _headingOf(_P p) {
    if (p.outline != null && p.outline! < 9) return p.outline! + 1;
    final id = (p.styleId ?? '').toLowerCase();
    final name =
        (_a(_c(_styles[p.styleId], 'name'), 'val') ?? '').toLowerCase();
    if (id == 'title' || name == 'title') return 1;
    final m =
        RegExp(r'heading ?(\d)').firstMatch(name) ??
        RegExp(r'^heading(\d)').firstMatch(id);
    return m == null ? 0 : int.parse(m[1]!);
  }

  void _run(
    XmlElement r,
    String part,
    _R base,
    String? link,
    List<RRun> runs,
    List<RFloat> floats,
    List<RBlock> inlineBlocks,
    List<_Field> fields,
    void Function([bool column]) pageBreak,
  ) {
    final rPr = _c(r, 'rPr');
    final props = _rProps(base, rPr);
    var st = _style(props);
    final activeLink =
        link ?? fields.where((f) => f.link != null).lastOrNull?.link;
    if (activeLink != null) st = st.copyWith(link: activeLink);
    // Inside a field's instruction, or the old result of a page field.
    bool skipping() => fields.any((f) => f.inInstr || f.skipResult);
    for (final e in r.childElements) {
      switch (e.localName) {
        case 'fldChar':
          final t = _a(e, 'fldCharType');
          if (t == 'begin') {
            fields.add(_Field());
          } else if (t == 'separate' && fields.isNotEmpty) {
            final f = fields.last;
            f.inInstr = false;
            final instr = f.instr.toString().trim();
            final up = instr.toUpperCase();
            if (up.startsWith('PAGE') && !up.startsWith('PAGEREF')) {
              runs.add(RRun('1', st, field: RField.page));
              f.skipResult = true;
            } else if (up.startsWith('NUMPAGES') ||
                up.startsWith('SECTIONPAGES')) {
              runs.add(RRun('1', st, field: RField.pages));
              f.skipResult = true;
            } else if (up.startsWith('HYPERLINK')) {
              final m = RegExp(r'"([^"]+)"').firstMatch(instr);
              f.link = m?.group(1);
            }
          } else if (t == 'end' && fields.isNotEmpty) {
            final f = fields.removeLast();
            if (f.inInstr) {
              // A field with no result: page numbers still show.
              final up = f.instr.toString().trim().toUpperCase();
              if (up.startsWith('PAGE') && !up.startsWith('PAGEREF')) {
                runs.add(RRun('1', st, field: RField.page));
              } else if (up.startsWith('NUMPAGES')) {
                runs.add(RRun('1', st, field: RField.pages));
              }
            }
          }
        case 'instrText':
          if (fields.isNotEmpty && fields.last.inInstr) {
            fields.last.instr.write(e.innerText);
          }
        case 't':
          if (skipping()) continue;
          final t = e.innerText;
          if (t.isNotEmpty) runs.add(RRun(t, st));
        case 'delText':
          break;
        case 'tab':
          if (!skipping()) runs.add(RRun('\t', st));
        case 'br':
          if (skipping()) continue;
          final type = _a(e, 'type');
          if (type == 'page') {
            pageBreak();
          } else if (type == 'column') {
            pageBreak(true);
          } else {
            runs.add(RRun('\n', st));
          }
        case 'cr':
          if (!skipping()) runs.add(RRun('\n', st));
        case 'noBreakHyphen':
          if (!skipping()) runs.add(RRun('\u2011', st));
        case 'sym':
          if (skipping()) continue;
          final ch = int.tryParse(_a(e, 'char') ?? '', radix: 16);
          if (ch != null) {
            final font = _a(e, 'font') ?? '';
            final mapped = _bullet(String.fromCharCode(ch), font);
            runs.add(RRun(mapped, st));
          }
        case 'lastRenderedPageBreak':
          break;
        case 'footnoteReference':
        case 'endnoteReference':
          final id = _a(e, 'id');
          final n = _footnoteOrder.length + 1;
          runs.add(RRun('$n', st.copyWith(vertAlign: 1)));
          final fn = id == null ? null : _footnotes[id];
          if (fn != null) {
            final blocks = <RBlock>[];
            for (final c in fn.childElements) {
              _block(c, 'word/footnotes.xml', blocks, null);
            }
            // Strip the footnote's own reference mark.
            _footnoteOrder.add((
              n,
              [
                for (final b in blocks)
                  if (b is RPara)
                    RPara(
                      [
                        for (final x in b.runs)
                          if (!(x.style.vertAlign == 1 &&
                              x.text.trim().isEmpty))
                            x,
                      ],
                      align: b.align,
                      markStyle: b.markStyle,
                    )
                  else
                    b,
              ],
            ));
          }
        case 'drawing':
          _drawing(e, part, st, runs, floats, inlineBlocks);
        case 'pict':
        case 'object':
          _vml(e, part, st, runs, floats);
        case 'AlternateContent':
          final choice = _c(e, 'Choice');
          final fb = _c(e, 'Fallback');
          final use =
              choice != null &&
                      choice.descendants.whereType<XmlElement>().any(
                        (x) =>
                            x.localName == 'inline' || x.localName == 'anchor',
                      )
                  ? choice
                  : (fb ?? choice);
          if (use != null) {
            for (final c in use.childElements) {
              if (c.localName == 'drawing') {
                _drawing(c, part, st, runs, floats, inlineBlocks);
              } else if (c.localName == 'pict') {
                _vml(c, part, st, runs, floats);
              }
            }
          }
      }
    }
  }

  // --------------------------------------------------------- pictures
  RImage? _blipImage(XmlElement holder, String part, double w, double h) {
    final blip =
        holder.descendants
            .whereType<XmlElement>()
            .where((x) => x.localName == 'blip')
            .firstOrNull;
    final chart = holder.descendants.whereType<XmlElement>().any(
      (x) => x.localName == 'chart',
    );
    if (blip == null) {
      if (chart) {
        _notes.add('Charts are shown as placeholders.');
        return RImage(Uint8List(0), w, h, alt: 'Chart');
      }
      if (holder.descendants.whereType<XmlElement>().any(
        (x) => x.localName == 'relIds' || x.localName == 'dgm',
      )) {
        _notes.add('SmartArt is shown as a placeholder.');
        return RImage(Uint8List(0), w, h, alt: 'SmartArt');
      }
      return null;
    }
    final id = _a(blip, 'embed') ?? _a(blip, 'link');
    final target = id == null ? null : _rels(part)[id];
    if (target == null || target.$2) return null;
    final b = _bytes(target.$1);
    if (b == null) return null;
    return RImage(b, w, h, alt: target.$1.split('/').last);
  }

  void _drawing(
    XmlElement d,
    String part,
    RStyle st,
    List<RRun> runs,
    List<RFloat> floats,
    List<RBlock> inlineBlocks,
  ) {
    for (final e in d.childElements) {
      final ext = _c(e, 'extent');
      final w = (_num(ext, 'cx') ?? 0) / _emu;
      final h = (_num(ext, 'cy') ?? 0) / _emu;
      if (w <= 0 || h <= 0) continue;
      if (e.localName == 'inline') {
        final im = _blipImage(e, part, w, h);
        if (im != null) runs.add(RRun('', st, image: im));
        continue;
      }
      if (e.localName != 'anchor') continue;
      final behind = _a(e, 'behindDoc') == '1' || _a(e, 'behindDoc') == 'true';
      final wrapNone = _c(e, 'wrapNone') != null;
      final ph = _c(e, 'positionH'), pv = _c(e, 'positionV');
      final relH = _a(ph, 'relativeFrom') ?? 'column';
      final relV = _a(pv, 'relativeFrom') ?? 'paragraph';
      final offH =
          (double.tryParse(_c(ph, 'posOffset')?.innerText ?? '') ?? 0) / _emu;
      final offV =
          (double.tryParse(_c(pv, 'posOffset')?.innerText ?? '') ?? 0) / _emu;
      final alignH = _c(ph, 'align')?.innerText;
      final alignV = _c(pv, 'align')?.innerText;
      final im = _blipImage(e, part, w, h);
      // Text box / shape.
      final wsp =
          e.descendants
              .whereType<XmlElement>()
              .where((x) => x.localName == 'wsp')
              .firstOrNull;
      final txbx =
          wsp?.descendants
              .whereType<XmlElement>()
              .where((x) => x.localName == 'txbxContent')
              .firstOrNull;
      final text = <RBlock>[];
      for (final c in txbx?.childElements ?? const <XmlElement>[]) {
        _block(c, part, text, null);
      }
      int? fill;
      RBorder? line;
      final spPr = _c(wsp, 'spPr');
      if (spPr != null) {
        fill = _dmlColor(_c(spPr, 'solidFill'));
        final ln = _c(spPr, 'ln');
        if (ln != null && _c(ln, 'noFill') == null) {
          final lc = _dmlColor(_c(ln, 'solidFill'));
          if (lc != null) {
            line = RBorder(width: (_num(ln, 'w') ?? 9525) / _emu, color: lc);
          }
        }
      }
      final ellipse = _a(_c(spPr, 'prstGeom'), 'prst') == 'ellipse';
      if (im == null && text.isEmpty && fill == null && line == null) continue;
      String rx(String r) => switch (r) {
        'page' => 'page',
        'margin' ||
        'leftMargin' ||
        'insideMargin' => r == 'margin' ? 'margin' : 'page',
        _ => 'column',
      };
      String ry(String r) => switch (r) {
        'page' => 'page',
        'margin' || 'topMargin' => r == 'margin' ? 'margin' : 'page',
        _ => 'paragraph',
      };
      // Pictures that text wraps around in Word: shown in their own line
      // where they are anchored (text does not flow beside them here).
      final wraps = !behind && !wrapNone && text.isEmpty && fill == null;
      if (wraps && im != null && ry(relV) == 'paragraph') {
        inlineBlocks.add(
          RPara(
            [RRun('', st, image: im)],
            align:
                alignH == 'center'
                    ? 'center'
                    : alignH == 'right'
                    ? 'right'
                    : 'left',
            indentLeft:
                alignH == null && rx(relH) == 'column'
                    ? offH.clamp(0, 2000)
                    : 0,
            spaceAfter: 4,
          ),
        );
        continue;
      }
      floats.add(
        RFloat(
          x: offH,
          y: offV,
          width: w,
          height: h,
          relX: rx(relH),
          relY: ry(relV),
          image: im,
          text: text,
          fill: fill,
          line: line,
          behind: behind,
          ellipse: ellipse,
          alignX: alignH,
          alignY: alignV,
        ),
      );
    }
  }

  int? _dmlColor(XmlElement? holder) {
    if (holder == null) return null;
    for (final c in holder.childElements) {
      if (c.localName == 'srgbClr') return _hex(c.getAttribute('val'));
      if (c.localName == 'schemeClr') {
        final v = c.getAttribute('val');
        final key = switch (v) {
          'tx1' => 'dk1',
          'bg1' => 'lt1',
          'tx2' => 'dk2',
          'bg2' => 'lt2',
          _ => v ?? '',
        };
        var base = _theme[key];
        if (base == null) return null;
        for (final m in c.childElements) {
          final f =
              (int.tryParse(m.getAttribute('val') ?? '') ?? 100000) / 100000;
          int ch(int x) => switch (m.localName) {
            'lumMod' || 'shade' => (x * f).round(),
            'lumOff' => (x + 255 * f).round(),
            'tint' => (x + (255 - x) * (1 - f)).round(),
            _ => x,
          }.clamp(0, 255);
          base =
              (ch((base! >> 16) & 0xFF) << 16) |
              (ch((base >> 8) & 0xFF) << 8) |
              ch(base & 0xFF);
        }
        return base;
      }
    }
    return null;
  }

  void _vml(
    XmlElement e,
    String part,
    RStyle st,
    List<RRun> runs,
    List<RFloat> floats,
  ) {
    final data =
        e.descendants
            .whereType<XmlElement>()
            .where((x) => x.localName == 'imagedata')
            .firstOrNull;
    if (data == null) return;
    final id = _a(data, 'id') ?? _a(data, 'pict');
    final target = id == null ? null : _rels(part)[id];
    if (target == null || target.$2) return;
    final b = _bytes(target.$1);
    if (b == null) return;
    final shape = data.parentElement;
    final style = shape?.getAttribute('style') ?? '';
    double dim(String k) {
      final m = RegExp('$k:\\s*([\\d.]+)(pt|in|px|cm|mm)?').firstMatch(style);
      if (m == null) return 0;
      final v = double.parse(m[1]!);
      return switch (m[2]) {
        'in' => v * 72,
        'px' => v * 0.75,
        'cm' => v * 72 / 2.54,
        'mm' => v * 72 / 25.4,
        _ => v,
      };
    }

    final w = dim('width'), h = dim('height');
    if (w <= 0 || h <= 0) return;
    runs.add(RRun('', st, image: RImage(b, w, h)));
  }

  // ------------------------------------------------------------- tables
  RTable? _table(XmlElement tbl, String part) {
    final tblPr = _c(tbl, 'tblPr');
    final styleId = _a(_c(tblPr, 'tblStyle'), 'val') ?? _defaultTable;
    final chain = _chain(styleId);
    // Table properties: style chain, then direct.
    XmlElement? pick(String local) {
      XmlElement? out;
      for (final s in chain) {
        out = _c(_c(s, 'tblPr'), local) ?? out;
      }
      return _c(tblPr, local) ?? out;
    }

    final look = _c(tblPr, 'tblLook');
    final lookVal = int.tryParse(_a(look, 'val') ?? '', radix: 16) ?? 0x04A0;
    bool lk(String a, int bit) {
      final v = _a(look, a);
      if (v != null) return v == '1' || v == 'true';
      return lookVal & bit != 0;
    }

    final firstRow = lk('firstRow', 0x0020);
    final lastRow = lk('lastRow', 0x0040);
    final firstCol = lk('firstColumn', 0x0080);
    final lastCol = lk('lastColumn', 0x0100);
    final noHBand = lk('noHBand', 0x0200);
    final noVBand = lk('noVBand', 0x0400);

    // Conditional formats of the style.
    final cond = <String, List<XmlElement>>{};
    for (final s in chain) {
      for (final c in _cs(s, 'tblStylePr')) {
        final t = _a(c, 'type');
        if (t != null) (cond[t] ??= []).add(c);
      }
    }
    final tableBorders = _borders(pick('tblBorders'));
    final mar = pick('tblCellMar');
    double cm(String a, String b, double d) {
      final e = _c(mar, a) ?? _c(mar, b);
      final w = _num(e, 'w');
      return w == null ? d : w / 20;
    }

    final padL = cm('left', 'start', 5.4), padR = cm('right', 'end', 5.4);
    final padT = cm('top', 'top', 0), padB = cm('bottom', 'bottom', 0);
    final grid = [
      for (final g in _cs(_c(tbl, 'tblGrid'), 'gridCol'))
        (_num(g, 'w') ?? 0) / 20,
    ];
    final tblW = pick('tblW');
    double? widthPct, width;
    final wType = _a(tblW, 'type');
    final wv = _num(tblW, 'w');
    if (wType == 'pct' && wv != null) {
      final raw = _a(tblW, 'w') ?? '';
      widthPct =
          raw.endsWith('%')
              ? (double.tryParse(raw.replaceAll('%', '')) ?? 100) / 100
              : wv / 5000;
    } else if (wType == 'dxa' && wv != null && wv > 0) {
      width = wv / 20;
    }
    final jc = _a(pick('jc'), 'val');
    final ind = (_num(pick('tblInd'), 'w') ?? 0) / 20;

    final rowsX = _cs(tbl, 'tr').toList();
    final rows = <RRow>[];
    // Base text formatting of the style.
    final stylePPr = [for (final s in chain) _c(s, 'pPr')].nonNulls.toList();
    final styleRPr = [for (final s in chain) _c(s, 'rPr')].nonNulls.toList();
    for (var ri = 0; ri < rowsX.length; ri++) {
      final tr = rowsX[ri];
      final trPr = _c(tr, 'trPr');
      final hEl = _c(trPr, 'trHeight');
      final hv = (_num(hEl, 'val') ?? 0) / 20;
      final rule = _a(hEl, 'hRule') ?? 'atLeast';
      final isHeader = _on(trPr, 'tblHeader') ?? false;
      final cells = <RCell>[];
      final before = int.tryParse(_a(_c(trPr, 'gridBefore'), 'val') ?? '') ?? 0;
      for (var k = 0; k < before; k++) {
        cells.add(const RCell([]));
      }
      final tcs = <XmlElement>[];
      void collect(XmlElement parent) {
        for (final c in parent.childElements) {
          if (c.localName == 'tc') tcs.add(c);
          if (c.localName == 'sdt') {
            final sc = _c(c, 'sdtContent');
            if (sc != null) collect(sc);
          }
          if (c.localName == 'customXml') collect(c);
        }
      }

      collect(tr);
      var col = before;
      final bodyIndex = ri - (firstRow ? 1 : 0);
      for (var ci = 0; ci < tcs.length; ci++) {
        final tc = tcs[ci];
        final tcPr = _c(tc, 'tcPr');
        final span = int.tryParse(_a(_c(tcPr, 'gridSpan'), 'val') ?? '') ?? 1;
        final vm = _c(tcPr, 'vMerge');
        String? vMerge;
        if (vm != null) {
          vMerge = _a(vm, 'val') == 'restart' ? 'restart' : 'continue';
        }
        // Which conditional formats apply (later ones win).
        final kinds = <String>[
          if (!noHBand &&
              bodyIndex >= 0 &&
              !(lastRow && ri == rowsX.length - 1))
            bodyIndex.isEven ? 'band1Horz' : 'band2Horz',
          if (!noVBand)
            (col - (firstCol ? 1 : 0)).isEven ? 'band1Vert' : 'band2Vert',
          if (firstCol && col == 0) 'firstCol',
          if (lastCol && ci == tcs.length - 1) 'lastCol',
          if (lastRow && ri == rowsX.length - 1) 'lastRow',
          if (firstRow && (ri == 0 || isHeader)) 'firstRow',
          if (firstRow && ri == 0 && firstCol && col == 0) 'nwCell',
          if (firstRow && ri == 0 && lastCol && ci == tcs.length - 1) 'neCell',
        ];
        final condEls = [for (final k in kinds) ...?cond[k]];
        int? fill;
        RBorders borders = RBorders.none;
        String vAlign = 'top';
        for (final c in condEls) {
          final tp = _c(c, 'tcPr');
          fill = _shd(_c(tp, 'shd')) ?? fill;
          final b = _borders(_c(tp, 'tcBorders'));
          if (!b.isEmpty) borders = _mergeBorders(borders, b);
        }
        fill = _shd(_c(tcPr, 'shd')) ?? fill;
        final own = _borders(_c(tcPr, 'tcBorders'));
        borders = _mergeBorders(borders, own);
        vAlign = switch (_a(_c(tcPr, 'vAlign'), 'val')) {
          'center' => 'center',
          'bottom' => 'bottom',
          _ => vAlign,
        };
        final tcMar = _c(tcPr, 'tcMar');
        double tm(String a, String b, double d) {
          final e = _c(tcMar, a) ?? _c(tcMar, b);
          final w = _num(e, 'w');
          return w == null ? d : w / 20;
        }

        final ctx = _TblCtx(
          [...stylePPr, ...condEls.map((c) => _c(c, 'pPr')).nonNulls],
          [...styleRPr, ...condEls.map((c) => _c(c, 'rPr')).nonNulls],
        );
        final blocks = <RBlock>[];
        for (final c in tc.childElements) {
          if (c.localName == 'tcPr') continue;
          _block(c, part, blocks, ctx);
        }
        cells.add(
          RCell(
            blocks,
            span: span,
            vMerge: vMerge,
            fill: fill,
            borders: borders,
            vAlign: vAlign,
            padLeft: tm('left', 'start', padL),
            padRight: tm('right', 'end', padR),
            padTop: tm('top', 'top', padT),
            padBottom: tm('bottom', 'bottom', padB),
          ),
        );
        col += span;
      }
      rows.add(
        RRow(
          cells,
          height: hv,
          heightRule: rule,
          header: isHeader,
          cantSplit: _on(trPr, 'cantSplit') ?? false,
        ),
      );
    }
    if (rows.isEmpty) return null;
    return RTable(
      grid,
      rows,
      align:
          jc == 'center'
              ? 'center'
              : (jc == 'right' || jc == 'end' ? 'right' : 'left'),
      indent: ind,
      borders: tableBorders,
      widthPct: widthPct,
      width: width,
    );
  }

  RBorders _mergeBorders(RBorders a, RBorders b) => RBorders(
    top: b.top ?? a.top,
    left: b.left ?? a.left,
    bottom: b.bottom ?? a.bottom,
    right: b.right ?? a.right,
    insideH: b.insideH ?? a.insideH,
    insideV: b.insideV ?? a.insideV,
  );

  int? _shd(XmlElement? shd) {
    if (shd == null) return null;
    final fill = _color(shd, val: 'fill', theme: 'themeFill');
    if (fill != null) return fill;
    final v = _a(shd, 'val');
    if (v == 'solid') return _color(shd, val: 'color') ?? 0x000000;
    return null;
  }

  /// Border set from tblBorders / tcBorders / pBdr. A "nil"/"none" side
  /// becomes a zero-width border so it overrides the table's.
  RBorders _borders(XmlElement? e) {
    if (e == null) return RBorders.none;
    RBorder? side(String a, [String? b]) {
      final s = _c(e, a) ?? (b == null ? null : _c(e, b));
      if (s == null) return null;
      final v = _a(s, 'val') ?? 'single';
      if (v == 'nil' || v == 'none') return const RBorder(width: 0);
      final sz = (_num(s, 'sz') ?? 4) / 8;
      return RBorder(
        width: sz.clamp(0.25, 6.0),
        color: _color(s, val: 'color') ?? 0x000000,
        style: switch (v) {
          'double' ||
          'triple' ||
          'thinThickSmallGap' ||
          'thickThinSmallGap' => 'double',
          'dashed' || 'dashSmallGap' || 'dotDash' || 'dotDotDash' => 'dashed',
          'dotted' => 'dotted',
          _ => 'single',
        },
        space: (_num(s, 'space') ?? 0),
      );
    }

    return RBorders(
      top: side('top'),
      left: side('left', 'start'),
      bottom: side('bottom'),
      right: side('right', 'end'),
      insideH: side('insideH'),
      insideV: side('insideV'),
    );
  }
}

/// Formatting a table style gives the text in its cells.
class _TblCtx {
  final List<XmlElement> pPrs, rPrs;
  const _TblCtx(this.pPrs, this.rPrs);
}

class _Field {
  bool inInstr = true;
  bool skipResult = false;
  final instr = StringBuffer();
  String? link;
}

/// Paragraph properties being resolved.
class _P {
  String? styleId;
  String? align;
  double? left, right, firstLine, before, after, line;
  String? lineRule;
  bool? keepNext, pageBreakBefore, bidi, contextual;
  int? outline;
  String? numId;
  int? ilvl;
  int? shading;
  RBorders borders = RBorders.none;
  List<RTab> tabs = const [];

  void apply(XmlElement? pPr, DocxRichReader r, {bool indentOnly = false}) {
    if (pPr == null) return;
    final ind = DocxRichReader._c(pPr, 'ind');
    if (ind != null) {
      double? tw(String a, [String? b]) {
        final v =
            DocxRichReader._num(ind, a) ??
            (b == null ? null : DocxRichReader._num(ind, b));
        return v == null ? null : v / 20;
      }

      left = tw('left', 'start') ?? left;
      right = tw('right', 'end') ?? right;
      final hanging = tw('hanging');
      final first = tw('firstLine');
      if (hanging != null) {
        firstLine = -hanging;
      } else if (first != null) {
        firstLine = first;
      }
    }
    final tabsEl = DocxRichReader._c(pPr, 'tabs');
    if (tabsEl != null) {
      final list = [...tabs];
      for (final t in DocxRichReader._cs(tabsEl, 'tab')) {
        final pos = (DocxRichReader._num(t, 'pos') ?? 0) / 20;
        final v = DocxRichReader._a(t, 'val') ?? 'left';
        list.removeWhere((x) => (x.pos - pos).abs() < 0.5);
        if (v == 'clear' || v == 'bar') continue;
        list.add(
          RTab(
            pos,
            align: switch (v) {
              'center' => 'center',
              'right' || 'end' => 'right',
              'decimal' => 'decimal',
              _ => 'left',
            },
            leader: switch (DocxRichReader._a(t, 'leader')) {
              'dot' || 'middleDot' => 'dot',
              'hyphen' => 'hyphen',
              'underscore' || 'heavy' => 'underscore',
              _ => 'none',
            },
          ),
        );
      }
      list.sort((a, b) => a.pos.compareTo(b.pos));
      tabs = list;
    }
    if (indentOnly) return;
    final jc = DocxRichReader._a(DocxRichReader._c(pPr, 'jc'), 'val');
    if (jc != null) {
      align = switch (jc) {
        'center' => 'center',
        'right' || 'end' => 'right',
        'both' ||
        'distribute' ||
        'lowKashida' ||
        'mediumKashida' ||
        'highKashida' ||
        'thaiDistribute' => 'both',
        _ => 'left',
      };
    }
    final sp = DocxRichReader._c(pPr, 'spacing');
    if (sp != null) {
      final b = DocxRichReader._num(sp, 'before');
      final a = DocxRichReader._num(sp, 'after');
      if (DocxRichReader._a(sp, 'beforeAutospacing') == '1') {
        before = 14;
      } else if (b != null) {
        before = b / 20;
      }
      if (DocxRichReader._a(sp, 'afterAutospacing') == '1') {
        after = 14;
      } else if (a != null) {
        after = a / 20;
      }
      final l = DocxRichReader._num(sp, 'line');
      if (l != null) {
        final rule = DocxRichReader._a(sp, 'lineRule') ?? 'auto';
        lineRule =
            rule == 'exact'
                ? 'exact'
                : (rule == 'atLeast' ? 'atLeast' : 'auto');
        line = lineRule == 'auto' ? l / 240 : l / 20;
      }
    }
    keepNext = DocxRichReader._on(pPr, 'keepNext') ?? keepNext;
    pageBreakBefore =
        DocxRichReader._on(pPr, 'pageBreakBefore') ?? pageBreakBefore;
    bidi = DocxRichReader._on(pPr, 'bidi') ?? bidi;
    contextual = DocxRichReader._on(pPr, 'contextualSpacing') ?? contextual;
    final ol = DocxRichReader._a(DocxRichReader._c(pPr, 'outlineLvl'), 'val');
    if (ol != null) outline = int.tryParse(ol);
    final numPr = DocxRichReader._c(pPr, 'numPr');
    if (numPr != null) {
      final id = DocxRichReader._a(DocxRichReader._c(numPr, 'numId'), 'val');
      if (id != null) numId = id;
      final l = DocxRichReader._a(DocxRichReader._c(numPr, 'ilvl'), 'val');
      if (l != null) ilvl = int.tryParse(l);
    }
    final shd = DocxRichReader._c(pPr, 'shd');
    if (shd != null) shading = r._shd(shd) ?? shading;
    final bdr = DocxRichReader._c(pPr, 'pBdr');
    if (bdr != null) {
      final b = r._borders(bdr);
      borders = RBorders(
        top: b.top ?? borders.top,
        left: b.left ?? borders.left,
        bottom: b.bottom ?? borders.bottom,
        right: b.right ?? borders.right,
      );
    }
  }
}

/// Run properties being resolved.
class _R {
  String? ascii, asciiTheme;
  double? size;
  bool? bold, italic, strike, dstrike, caps, smallCaps, hidden;
  String? underline;
  int? color, highlight;
  int vert = 0;
  double? spacing;

  _R copy() =>
      _R()
        ..ascii = ascii
        ..asciiTheme = asciiTheme
        ..size = size
        ..bold = bold
        ..italic = italic
        ..strike = strike
        ..dstrike = dstrike
        ..caps = caps
        ..smallCaps = smallCaps
        ..hidden = hidden
        ..underline = underline
        ..color = color
        ..highlight = highlight
        ..vert = vert
        ..spacing = spacing;

  static const _hl = {
    'yellow': 0xFFFF00,
    'green': 0x00FF00,
    'cyan': 0x00FFFF,
    'magenta': 0xFF00FF,
    'blue': 0x0000FF,
    'red': 0xFF0000,
    'darkBlue': 0x000080,
    'darkCyan': 0x008080,
    'darkGreen': 0x008000,
    'darkMagenta': 0x800080,
    'darkRed': 0x800000,
    'darkYellow': 0x808000,
    'darkGray': 0x808080,
    'lightGray': 0xC0C0C0,
    'black': 0x000000,
    'white': 0xFFFFFF,
  };

  void apply(XmlElement? rPr, DocxRichReader r) {
    if (rPr == null) return;
    final f = DocxRichReader._c(rPr, 'rFonts');
    if (f != null) {
      final a = DocxRichReader._a(f, 'ascii') ?? DocxRichReader._a(f, 'hAnsi');
      final at =
          DocxRichReader._a(f, 'asciiTheme') ??
          DocxRichReader._a(f, 'hAnsiTheme');
      if (a != null) {
        ascii = a;
        asciiTheme = at;
      } else if (at != null) {
        asciiTheme = at;
      }
    }
    final sz = DocxRichReader._num(DocxRichReader._c(rPr, 'sz'), 'val');
    if (sz != null) size = sz / 2;
    bold = DocxRichReader._on(rPr, 'b') ?? bold;
    italic = DocxRichReader._on(rPr, 'i') ?? italic;
    strike = DocxRichReader._on(rPr, 'strike') ?? strike;
    dstrike = DocxRichReader._on(rPr, 'dstrike') ?? dstrike;
    caps = DocxRichReader._on(rPr, 'caps') ?? caps;
    smallCaps = DocxRichReader._on(rPr, 'smallCaps') ?? smallCaps;
    hidden = DocxRichReader._on(rPr, 'vanish') ?? hidden;
    final u = DocxRichReader._c(rPr, 'u');
    if (u != null) underline = DocxRichReader._a(u, 'val') ?? 'single';
    final c = DocxRichReader._c(rPr, 'color');
    if (c != null) {
      final v = r._color(c);
      color = v;
    }
    final hl = DocxRichReader._a(DocxRichReader._c(rPr, 'highlight'), 'val');
    if (hl != null) highlight = hl == 'none' ? null : _hl[hl];
    final shd = DocxRichReader._c(rPr, 'shd');
    if (shd != null && hl == null) {
      final s = r._shd(shd);
      if (s != null) highlight = s;
    }
    final va = DocxRichReader._a(DocxRichReader._c(rPr, 'vertAlign'), 'val');
    if (va != null) {
      vert = va == 'superscript' ? 1 : (va == 'subscript' ? -1 : 0);
    }
    final sp = DocxRichReader._num(DocxRichReader._c(rPr, 'spacing'), 'val');
    if (sp != null) spacing = sp / 20;
  }
}
