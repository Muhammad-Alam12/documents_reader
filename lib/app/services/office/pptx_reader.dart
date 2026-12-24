import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'office_zip.dart';
import 'slide_model.dart';

/// Reads a .pptx into a [SlideDeck]: slide size, slide order, text boxes
/// with their positions (own, or inherited from the layout / master
/// placeholder), font sizes, bold/italic/colour, shape fills, pictures,
/// simple tables, backgrounds, and the decorative shapes of the layout and
/// master. Pure Dart; call it inside `Isolate.run`.
class PptxReader {
  PptxReader._(this._arc);

  final Archive _arc;
  final _xmlCache = <String, XmlDocument?>{};
  final _relsCache = <String, Map<String, String>>{};
  final _theme = <String, int>{};
  String _majorFont = 'Calibri Light', _minorFont = 'Calibri';

  static const _emuPerPt = 12700.0;

  static SlideDeck read(List<int> bytes) =>
      PptxReader._(OfficeArchive.decode(bytes))._read();

  // ------------------------------------------------------------ helpers
  XmlDocument? _xml(String path) => _xmlCache.putIfAbsent(path, () {
    final f = _arc.findFile(path);
    if (f == null) return null;
    try {
      return XmlDocument.parse(
        utf8.decode(f.content as List<int>, allowMalformed: true),
      );
    } catch (_) {
      return null;
    }
  });

  Uint8List? _bytes(String path) {
    final f = _arc.findFile(path);
    return f == null ? null : Uint8List.fromList(f.content as List<int>);
  }

  static String _dir(String path) =>
      path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';

  static String _resolve(String base, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final parts = [..._dir(base).split('/'), ...target.split('/')];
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

  /// Relationship id -> resolved part path for [part].
  Map<String, String> _rels(String part) => _relsCache.putIfAbsent(part, () {
    final relsPath = '${_dir(part)}/_rels/${part.split('/').last}.rels';
    final doc = _xml(relsPath);
    final out = <String, String>{};
    if (doc == null) return out;
    for (final r in doc.findAllElements('Relationship', namespaceUri: '*')) {
      if (r.getAttribute('TargetMode') == 'External') continue;
      out[r.getAttribute('Id') ?? ''] = _resolve(
        part,
        r.getAttribute('Target') ?? '',
      );
    }
    return out;
  });

  String? _relOfType(String part, String typeSuffix) {
    final relsPath = '${_dir(part)}/_rels/${part.split('/').last}.rels';
    final doc = _xml(relsPath);
    if (doc == null) return null;
    for (final r in doc.findAllElements('Relationship', namespaceUri: '*')) {
      if ((r.getAttribute('Type') ?? '').endsWith(typeSuffix)) {
        return _resolve(part, r.getAttribute('Target') ?? '');
      }
    }
    return null;
  }

  static String? _attrLocal(XmlElement e, String local) =>
      e.attributes
          .where((a) => a.localName == local)
          .map((a) => a.value)
          .firstOrNull;

  static XmlElement? _child(XmlElement? e, String local) {
    if (e == null) return null;
    for (final c in e.childElements) {
      if (c.localName == local) return c;
    }
    return null;
  }

  static Iterable<XmlElement> _children(XmlElement? e, String local) =>
      e == null ? const [] : e.childElements.where((c) => c.localName == local);

  static XmlElement? _path(XmlElement? e, List<String> locals) {
    var cur = e;
    for (final l in locals) {
      cur = _child(cur, l);
      if (cur == null) return null;
    }
    return cur;
  }

  // --------------------------------------------------------------- colour
  void _loadTheme(String masterPath) {
    final themePath = _relOfType(masterPath, '/theme');
    final doc = themePath == null ? null : _xml(themePath);
    final scheme =
        doc?.findAllElements('clrScheme', namespaceUri: '*').firstOrNull;
    final fs =
        doc?.findAllElements('fontScheme', namespaceUri: '*').firstOrNull;
    final mj = _child(
      _child(fs, 'majorFont'),
      'latin',
    )?.getAttribute('typeface');
    final mn = _child(
      _child(fs, 'minorFont'),
      'latin',
    )?.getAttribute('typeface');
    if (mj != null && mj.isNotEmpty) _majorFont = mj;
    if (mn != null && mn.isNotEmpty) _minorFont = mn;
    if (scheme == null) return;
    for (final c in scheme.childElements) {
      final v = _colorOf(c);
      if (v != null) _theme[c.localName] = v;
    }
  }

  /// ARGB from an element holding srgbClr / schemeClr / sysClr / prstClr.
  int? _colorOf(XmlElement? holder) {
    if (holder == null) return null;
    for (final c in holder.childElements) {
      int? base;
      switch (c.localName) {
        case 'srgbClr':
          base = _hex(c.getAttribute('val'));
        case 'sysClr':
          base =
              _hex(c.getAttribute('lastClr')) ??
              (c.getAttribute('val') == 'window' ? 0xFFFFFFFF : 0xFF000000);
        case 'schemeClr':
          final name = switch (c.getAttribute('val')) {
            'tx1' => 'dk1',
            'bg1' => 'lt1',
            'tx2' => 'dk2',
            'bg2' => 'lt2',
            final v => v,
          };
          base = _theme[name];
        case 'prstClr':
          base = switch (c.getAttribute('val')) {
            'white' => 0xFFFFFFFF,
            'black' => 0xFF000000,
            'red' => 0xFFFF0000,
            'blue' => 0xFF0000FF,
            'green' => 0xFF008000,
            _ => null,
          };
        default:
          continue;
      }
      if (base == null) return null;
      return _modify(base, c);
    }
    return null;
  }

  static int? _hex(String? v) {
    if (v == null || v.length != 6) return null;
    final n = int.tryParse(v, radix: 16);
    return n == null ? null : 0xFF000000 | n;
  }

  /// lumMod / lumOff (HSL luminance), tint / shade (linear light, as
  /// PowerPoint applies them) and alpha.
  static int _modify(int argb, XmlElement c) {
    var r = ((argb >> 16) & 0xFF) / 255,
        g = ((argb >> 8) & 0xFF) / 255,
        b = (argb & 0xFF) / 255;
    var a = (argb >> 24) & 0xFF;
    double pct(XmlElement e) =>
        (int.tryParse(e.getAttribute('val') ?? '') ?? 100000) / 100000;
    double lin(double v) =>
        v <= 0.04045
            ? v / 12.92
            : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    double srgb(double v) =>
        v <= 0.0031308
            ? v * 12.92
            : 1.055 * math.pow(v, 1 / 2.4).toDouble() - 0.055;
    double? lumMod, lumOff;
    for (final m in c.childElements) {
      final v = pct(m);
      switch (m.localName) {
        case 'lumMod':
          lumMod = v;
        case 'lumOff':
          lumOff = v;
        case 'tint':
          r = srgb(lin(r) * v + (1 - v));
          g = srgb(lin(g) * v + (1 - v));
          b = srgb(lin(b) * v + (1 - v));
        case 'shade':
          r = srgb(lin(r) * v);
          g = srgb(lin(g) * v);
          b = srgb(lin(b) * v);
        case 'alpha':
          a = (255 * v).round();
      }
    }
    if (lumMod != null || lumOff != null) {
      // RGB -> HSL, scale luminance, back.
      final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
      var h = 0.0, s = 0.0;
      var l = (mx + mn) / 2;
      final d = mx - mn;
      if (d > 0) {
        s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
        if (mx == r) {
          h = (g - b) / d + (g < b ? 6 : 0);
        } else if (mx == g) {
          h = (b - r) / d + 2;
        } else {
          h = (r - g) / d + 4;
        }
        h /= 6;
      }
      l = (l * (lumMod ?? 1) + (lumOff ?? 0)).clamp(0.0, 1.0);
      double hue(double p, double q, double t) {
        if (t < 0) t += 1;
        if (t > 1) t -= 1;
        if (t < 1 / 6) return p + (q - p) * 6 * t;
        if (t < 1 / 2) return q;
        if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
        return p;
      }

      if (s == 0) {
        r = g = b = l;
      } else {
        final q = l < 0.5 ? l * (1 + s) : l + s - l * s;
        final p = 2 * l - q;
        r = hue(p, q, h + 1 / 3);
        g = hue(p, q, h);
        b = hue(p, q, h - 1 / 3);
      }
    }
    int cl(double x) => (x * 255).round().clamp(0, 255);
    return (a.clamp(0, 255) << 24) | (cl(r) << 16) | (cl(g) << 8) | cl(b);
  }

  // ----------------------------------------------------------- the deck
  SlideDeck _read() {
    final pres = _xml('ppt/presentation.xml');
    if (pres == null) {
      throw const FormatException('Not a PowerPoint presentation');
    }
    final sz = pres.findAllElements('sldSz', namespaceUri: '*').firstOrNull;
    final cx = double.tryParse(sz?.getAttribute('cx') ?? '') ?? 9144000;
    final cy = double.tryParse(sz?.getAttribute('cy') ?? '') ?? 6858000;
    final rels = _rels('ppt/presentation.xml');
    final slidePaths = <String>[];
    for (final id in pres.findAllElements('sldId', namespaceUri: '*')) {
      final rid = id.getAttribute('r:id');
      final path = rels[rid];
      if (path != null && _arc.findFile(path) != null) slidePaths.add(path);
    }
    if (slidePaths.isEmpty) {
      slidePaths.addAll(
        _arc.files
            .map((f) => f.name)
            .where((n) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(n))
            .toList()
          ..sort((a, b) => _num(a).compareTo(_num(b))),
      );
    }
    final slides = <SlideData>[];
    for (final p in slidePaths) {
      try {
        slides.add(_slide(p));
      } catch (_) {
        slides.add(const SlideData()); // keep numbering for a broken slide
      }
    }
    return SlideDeck(
      width: cx / _emuPerPt,
      height: cy / _emuPerPt,
      slides: slides,
    );
  }

  static int _num(String s) =>
      int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(s)?.group(1) ?? '') ?? 0;

  SlideData _slide(String path) {
    final doc = _xml(path)!;
    final layoutPath = _relOfType(path, '/slideLayout');
    final masterPath =
        layoutPath == null ? null : _relOfType(layoutPath, '/slideMaster');
    if (masterPath != null && _theme.isEmpty) _loadTheme(masterPath);

    final ctx = _Ctx(
      layout: layoutPath == null ? null : _placeholders(layoutPath),
      master: masterPath == null ? null : _placeholders(masterPath),
      masterStyles:
          masterPath == null
              ? null
              : _xml(
                masterPath,
              )?.findAllElements('txStyles', namespaceUri: '*').firstOrNull,
    );

    // Background: slide, then layout, then master.
    int? bg;
    Uint8List? bgImage;
    for (final part in [path, layoutPath, masterPath]) {
      if (part == null) continue;
      final cSld =
          _xml(part)?.rootElement.childElements
              .where((e) => e.localName == 'cSld')
              .firstOrNull;
      final bgEl = _child(cSld, 'bg');
      if (bgEl == null) continue;
      final bgPr = _child(bgEl, 'bgPr');
      if (bgPr != null) {
        bg = _colorOf(_child(bgPr, 'solidFill'));
        final blip = _path(bgPr, ['blipFill', 'blip']);
        if (blip != null) {
          final target = _rels(part)[_attrLocal(blip, 'embed')];
          if (target != null) bgImage = _bytes(target);
        }
        final grad = _child(bgPr, 'gradFill');
        if (bg == null && grad != null) {
          bg = _colorOf(
            grad.findAllElements('gs', namespaceUri: '*').firstOrNull,
          );
        }
      } else {
        bg = _colorOf(_child(bgEl, 'bgRef'));
      }
      if (bg != null || bgImage != null) break;
    }

    final shapes = <SlideShape>[];
    // Decorative (non-placeholder) shapes of the master and layout first.
    final root = doc.rootElement;
    final showMaster = root.getAttribute('showMasterSp') != '0';
    if (showMaster) {
      for (final part in [masterPath, layoutPath]) {
        if (part == null) continue;
        final r = _xml(part)?.rootElement;
        if (part == layoutPath && r?.getAttribute('showMasterSp') == '0') {
          shapes.clear();
        }
        final tree = _path(r, ['cSld', 'spTree']);
        if (tree != null) {
          _walk(tree, part, ctx, shapes, _Xf.identity, decorOnly: true);
        }
      }
    }
    final tree = _path(root, ['cSld', 'spTree']);
    if (tree != null) _walk(tree, path, ctx, shapes, _Xf.identity);
    return SlideData(background: bg, backgroundImage: bgImage, shapes: shapes);
  }

  /// Placeholder geometry and default text size from a layout or master.
  Map<String, _Ph> _placeholders(String part) {
    final out = <String, _Ph>{};
    final tree = _path(_xml(part)?.rootElement, ['cSld', 'spTree']);
    if (tree == null) return out;
    for (final sp in tree.findAllElements('sp', namespaceUri: '*')) {
      final ph = _path(sp, ['nvSpPr', 'nvPr', 'ph']);
      if (ph == null) continue;
      final xfrm = _path(sp, ['spPr', 'xfrm']);
      final box = xfrm == null ? null : _box(xfrm);
      final lvl1 = _path(sp, ['txBody', 'lstStyle', 'lvl1pPr', 'defRPr']);
      final size = double.tryParse(lvl1?.getAttribute('sz') ?? '');
      final anchor = _path(sp, ['txBody', 'bodyPr'])?.getAttribute('anchor');
      final info = _Ph(
        box,
        size == null ? null : size / 100,
        anchor,
        ph.getAttribute('type') ?? 'body',
        _path(sp, ['txBody', 'lstStyle']),
        _path(sp, ['txBody', 'bodyPr']),
      );
      final idx = ph.getAttribute('idx');
      if (idx != null) out['idx:$idx'] = info;
      out['type:${ph.getAttribute('type') ?? 'body'}'] ??= info;
    }
    return out;
  }

  static List<double>? _box(XmlElement xfrm) {
    final off = _child(xfrm, 'off'), ext = _child(xfrm, 'ext');
    if (off == null || ext == null) return null;
    double v(XmlElement e, String a) =>
        double.tryParse(e.getAttribute(a) ?? '') ?? 0;
    return [v(off, 'x'), v(off, 'y'), v(ext, 'cx'), v(ext, 'cy')];
  }

  void _walk(
    XmlElement tree,
    String part,
    _Ctx ctx,
    List<SlideShape> out,
    _Xf xf, {
    bool decorOnly = false,
  }) {
    for (final e in tree.childElements) {
      switch (e.localName) {
        case 'sp':
          final ph = _path(e, ['nvSpPr', 'nvPr', 'ph']);
          if (decorOnly && ph != null) continue;
          final s = _shape(e, part, ctx, xf, ph);
          if (s != null) out.add(s);
        case 'cxnSp':
          final s = _shape(e, part, ctx, xf, null, connector: true);
          if (s != null) out.add(s);
        case 'pic':
          if (decorOnly && _path(e, ['nvPicPr', 'nvPr', 'ph']) != null) {
            continue;
          }
          final s = _picture(e, part, xf);
          if (s != null) out.add(s);
        case 'grpSp':
          final gx = _path(e, ['grpSpPr', 'xfrm']);
          var inner = xf;
          if (gx != null) {
            final box = _box(gx);
            final chOff = _child(gx, 'chOff'), chExt = _child(gx, 'chExt');
            if (box != null && chOff != null && chExt != null) {
              double v(XmlElement el, String a) =>
                  double.tryParse(el.getAttribute(a) ?? '') ?? 0;
              final cw = v(chExt, 'cx'), ch = v(chExt, 'cy');
              inner = xf.then(
                _Xf(
                  box[0] - v(chOff, 'x') * (cw == 0 ? 1 : box[2] / cw),
                  box[1] - v(chOff, 'y') * (ch == 0 ? 1 : box[3] / ch),
                  cw == 0 ? 1 : box[2] / cw,
                  ch == 0 ? 1 : box[3] / ch,
                ),
              );
            }
          }
          _walk(e, part, ctx, out, inner, decorOnly: decorOnly);
        case 'graphicFrame':
          if (decorOnly) continue;
          final s = _table(e, xf, ctx);
          if (s != null) out.add(s);
        case 'AlternateContent':
          final fb = _child(e, 'Fallback') ?? _child(e, 'Choice');
          if (fb != null) _walk(fb, part, ctx, out, xf, decorOnly: decorOnly);
      }
    }
  }

  SlideShape? _shape(
    XmlElement sp,
    String part,
    _Ctx ctx,
    _Xf xf,
    XmlElement? ph, {
    bool connector = false,
  }) {
    final spPr = _child(sp, 'spPr');
    final xfrm = _child(spPr, 'xfrm');
    var box = xfrm == null ? null : _box(xfrm);
    _Ph? inherited;
    final phChain = <_Ph>[];
    if (ph != null) {
      final idx = ph.getAttribute('idx');
      final type = ph.getAttribute('type') ?? 'body';
      final alt = type == 'ctrTitle' ? 'title' : 'body';
      for (final m in [ctx.layout, ctx.master]) {
        for (final k in [
          if (idx != null) 'idx:$idx',
          'type:$type',
          'type:$alt',
        ]) {
          if (_lk(m, k) case final p?) {
            if (!phChain.contains(p)) phChain.add(p);
          }
        }
      }
      // Each property comes from the nearest level that sets it.
      final pBox = phChain.map((p) => p.box).nonNulls.firstOrNull;
      inherited = _Ph(
        pBox,
        phChain.map((p) => p.size).nonNulls.firstOrNull,
        phChain.map((p) => p.anchor).nonNulls.firstOrNull,
        type,
      );
      box ??= pBox;
    }
    if (box == null) return null;
    final r = xf.apply(box);

    // Fill and outline: explicit, else the shape style's references.
    int? fill, fill2;
    var gradAngle = 90.0;
    int? line;
    final noFill = _child(spPr, 'noFill') != null;
    if (!noFill) {
      final grad = _child(spPr, 'gradFill');
      final stops =
          grad?.findAllElements('gs', namespaceUri: '*').toList() ?? const [];
      fill =
          _colorOf(_child(spPr, 'solidFill')) ??
          (stops.isNotEmpty ? _colorOf(stops.first) : null);
      if (stops.length >= 2) {
        fill2 = _colorOf(stops.last);
        final lin = _child(grad, 'lin');
        gradAngle =
            (double.tryParse(lin?.getAttribute('ang') ?? '') ?? 5400000) /
            60000;
      }
      if (fill == null && _child(spPr, 'solidFill') == null && grad == null) {
        final ref = _path(sp, ['style', 'fillRef']);
        if (ref != null && ref.getAttribute('idx') != '0') fill = _colorOf(ref);
      }
    }
    final ln = _child(spPr, 'ln');
    var lineWidth = 0.75;
    String? dash;
    if (ln != null && _child(ln, 'noFill') == null) {
      line = _colorOf(_child(ln, 'solidFill'));
      if (line == null && _child(ln, 'solidFill') == null) {
        final ref = _path(sp, ['style', 'lnRef']);
        if (ref != null && ref.getAttribute('idx') != '0') line = _colorOf(ref);
      }
      final w = double.tryParse(ln.getAttribute('w') ?? '');
      if (w != null) lineWidth = w / _emuPerPt;
      final pd = _child(ln, 'prstDash')?.getAttribute('val');
      if (pd != null && pd != 'solid')
        dash = pd.contains('dot') && !pd.contains('ash') ? 'dot' : 'dash';
    } else if (ln == null) {
      final ref = _path(sp, ['style', 'lnRef']);
      if (ref != null && ref.getAttribute('idx') != '0') line = _colorOf(ref);
    }
    final geom =
        _child(spPr, 'prstGeom')?.getAttribute('prst') ??
        (_child(spPr, 'custGeom') != null ? 'rect' : null);
    final rot = (double.tryParse(xfrm?.getAttribute('rot') ?? '') ?? 0) / 60000;

    final type = ph?.getAttribute('type') ?? (ph != null ? 'body' : null);
    final bodyPr = _path(sp, ['txBody', 'bodyPr']);
    final bodies = [bodyPr, ...phChain.map((p) => p.bodyPr)].nonNulls.toList();
    String? bodyAttr(String a) {
      for (final b in bodies) {
        final v = b.getAttribute(a);
        if (v != null) return v;
      }
      return null;
    }

    double ins(String a, double d) {
      final v = double.tryParse(bodyAttr(a) ?? '');
      return v == null ? d : v / _emuPerPt;
    }

    final autofit =
        bodies.map((b) => _child(b, 'normAutofit')).nonNulls.firstOrNull;
    final reduction =
        (int.tryParse(autofit?.getAttribute('lnSpcReduction') ?? '') ?? 0) /
        100000;
    final paragraphs =
        connector
            ? const <SlideParagraph>[]
            : _paragraphs(
              _child(sp, 'txBody'),
              type: type,
              inheritedSize: inherited?.size,
              ctx: ctx,
              styleColor: _colorOf(_path(sp, ['style', 'fontRef'])),
              phLists: [for (final p in phChain) p.lst],
              autofit: autofit,
            );
    final anchor =
        bodyAttr('anchor') ??
        inherited?.anchor ??
        (type == 'ctrTitle' || type == 'title' ? 'ctr' : 't');
    if (paragraphs.every((p) => p.text.trim().isEmpty) &&
        fill == null &&
        line == null) {
      return null; // empty placeholder: PowerPoint hides its prompt text
    }
    return SlideShape(
      kind: paragraphs.isEmpty ? SlideShapeKind.shape : SlideShapeKind.text,
      x: r[0],
      y: r[1],
      w: r[2],
      h: r[3],
      fill: fill,
      line: line,
      ellipse: geom == 'ellipse',
      paragraphs: paragraphs,
      anchor: anchor,
      geom: connector ? 'line' : geom,
      lineWidth: lineWidth,
      lineDash: dash,
      rotation: rot,
      flipH: xfrm?.getAttribute('flipH') == '1',
      flipV: xfrm?.getAttribute('flipV') == '1',
      insets: [
        ins('lIns', 7.2),
        ins('tIns', 3.6),
        ins('rIns', 7.2),
        ins('bIns', 3.6),
      ],
      wrap: bodyAttr('wrap') != 'none',
      fill2: fill2,
      gradAngle: gradAngle,
      lineReduction: reduction,
    );
  }

  /// Per-level paragraph properties, nearest first: the shape's own list
  /// style, the layout / master placeholder's, then the master's text
  /// styles.
  List<XmlElement> _levels(
    XmlElement? body,
    List<XmlElement?> phLists,
    _Ctx ctx,
    String styleName,
    int lvl,
  ) {
    final name = 'lvl${lvl + 1}pPr';
    return [
      _path(body, ['lstStyle', name]),
      for (final l in phLists) _child(l, name),
      _child(_child(ctx.masterStyles, styleName), name),
    ].nonNulls.toList();
  }

  String _themeFont(String? face, bool title) {
    if (face == null || face.isEmpty) return title ? _majorFont : _minorFont;
    if (face.startsWith('+mj')) return _majorFont;
    if (face.startsWith('+mn')) return _minorFont;
    return face;
  }

  List<SlideParagraph> _paragraphs(
    XmlElement? body, {
    required String? type,
    required double? inheritedSize,
    required _Ctx ctx,
    int? styleColor,
    List<XmlElement?> phLists = const [],
    XmlElement? autofit,
  }) {
    if (body == null) return const [];
    final scale =
        (int.tryParse(autofit?.getAttribute('fontScale') ?? '') ?? 100000) /
        100000;
    final isTitle = type == 'title' || type == 'ctrTitle';
    final isBody = type == 'body' || type == 'obj';
    final styleName =
        isTitle ? 'titleStyle' : (type != null ? 'bodyStyle' : 'otherStyle');
    final placeholder = type != null;
    final out = <SlideParagraph>[];
    final autoCounters = <int, int>{};
    for (final p in _children(body, 'p')) {
      final pPr = _child(p, 'pPr');
      final lvl = int.tryParse(pPr?.getAttribute('lvl') ?? '') ?? 0;
      final levels = _levels(
        body,
        placeholder ? phLists : const [],
        ctx,
        placeholder ? styleName : 'otherStyle',
        lvl,
      );
      final props = [if (pPr != null) pPr, ...levels];
      String? pAttr(String a) {
        for (final e in props) {
          final v = e.getAttribute(a);
          if (v != null) return v;
        }
        return null;
      }

      XmlElement? defRPr(String attrOrChild, {bool child = false}) {
        for (final e in props) {
          final d = _child(e, 'defRPr');
          if (d == null) continue;
          if (child
              ? _child(d, attrOrChild) != null
              : d.getAttribute(attrOrChild) != null) {
            return d;
          }
        }
        return null;
      }

      final styleSize = double.tryParse(defRPr('sz')?.getAttribute('sz') ?? '');
      final defSize =
          inheritedSize ??
          (styleSize == null ? null : styleSize / 100) ??
          _masterSize(
            ctx,
            isTitle
                ? 'titleStyle'
                : (isBody || type == 'subTitle' ? 'bodyStyle' : 'otherStyle'),
            lvl,
          ) ??
          (type == 'ctrTitle' ? 44 : (isTitle ? 32 : 18));
      final defBold = defRPr('b')?.getAttribute('b') == '1';
      final defItalic = defRPr('i')?.getAttribute('i') == '1';
      final defFace = _child(
        defRPr('latin', child: true),
        'latin',
      )?.getAttribute('typeface');
      final defColor = _colorOf(
        _child(defRPr('solidFill', child: true), 'solidFill'),
      );
      // Shapes that are not placeholders take the style's font colour.
      final baseColor =
          placeholder ? (defColor ?? styleColor) : (styleColor ?? defColor);
      final runs = <SlideRun>[];
      for (final r in p.childElements) {
        switch (r.localName) {
          case 'r':
          case 'fld':
            final rPr = _child(r, 'rPr');
            final t = _child(r, 't')?.innerText ?? '';
            final sz = double.tryParse(rPr?.getAttribute('sz') ?? '');
            final face =
                _child(rPr, 'latin')?.getAttribute('typeface') ??
                _child(rPr, 'ea')?.getAttribute('typeface');
            final hl = _colorOf(_child(rPr, 'highlight'));
            final base = int.tryParse(rPr?.getAttribute('baseline') ?? '') ?? 0;
            final b = rPr?.getAttribute('b');
            final i = rPr?.getAttribute('i');
            runs.add(
              SlideRun(
                t,
                size: ((sz == null ? defSize : sz / 100) * scale).toDouble(),
                bold: b == null ? defBold : b == '1',
                italic: i == null ? defItalic : i == '1',
                underline: (rPr?.getAttribute('u') ?? 'none') != 'none',
                strike:
                    (rPr?.getAttribute('strike') ?? 'noStrike') != 'noStrike',
                color: _colorOf(_child(rPr, 'solidFill')) ?? baseColor,
                font: _themeFont(face ?? defFace, isTitle),
                highlight: hl,
                baseline: base > 0 ? 1 : (base < 0 ? -1 : 0),
              ),
            );
          case 'br':
            runs.add(
              SlideRun(
                '\n',
                size: defSize * scale,
                font: _themeFont(defFace, isTitle),
              ),
            );
        }
      }
      if (runs.isEmpty) {
        final end = _child(p, 'endParaRPr');
        final sz = double.tryParse(end?.getAttribute('sz') ?? '');
        runs.add(SlideRun('', size: (sz == null ? defSize : sz / 100) * scale));
      }
      // Bullets: the nearest level that says anything about them.
      XmlElement? bu;
      for (final e in props) {
        bu =
            _child(e, 'buNone') ??
            _child(e, 'buChar') ??
            _child(e, 'buAutoNum');
        if (bu != null) break;
      }
      final hasText = runs.any((r) => r.text.trim().isNotEmpty);
      var bullet = false;
      String? buChar, autoNum;
      var autoStart = 1;
      if (bu != null && bu.localName != 'buNone' && hasText) {
        bullet = true;
        if (bu.localName == 'buChar') {
          String? font;
          for (final e in props) {
            font = _child(e, 'buFont')?.getAttribute('typeface');
            if (font != null) break;
          }
          buChar = _bulletChar(bu.getAttribute('char') ?? '•', font ?? '');
        } else {
          autoNum = bu.getAttribute('type') ?? 'arabicPeriod';
          autoStart = int.tryParse(bu.getAttribute('startAt') ?? '') ?? 1;
        }
      } else if (bu == null && isBody && hasText && levels.isEmpty) {
        bullet = true;
      }
      if (autoNum != null) {
        autoCounters[lvl] = (autoCounters[lvl] ?? (autoStart - 1)) + 1;
        autoCounters.removeWhere((k, _) => k > lvl);
      } else if (hasText) {
        autoCounters.remove(lvl);
      }
      int? buColor;
      for (final e in props) {
        final c = _child(e, 'buClr');
        if (c != null) {
          buColor = _colorOf(c);
          break;
        }
      }
      var buSize = 1.0;
      for (final e in props) {
        final c = _child(e, 'buSzPct');
        if (c != null) {
          buSize =
              (int.tryParse(c.getAttribute('val') ?? '') ?? 100000) / 100000;
          break;
        }
      }
      double spc(String name) {
        for (final e in props) {
          final s = _child(e, name);
          if (s == null) continue;
          final pts = _child(s, 'spcPts')?.getAttribute('val');
          if (pts != null) return (int.tryParse(pts) ?? 0) / 100;
          final pct = _child(s, 'spcPct')?.getAttribute('val');
          if (pct != null)
            return (int.tryParse(pct) ?? 0) / 100000 * defSize * 1.2;
          return 0;
        }
        return 0;
      }

      var lineMul = 0.0, linePt = 0.0;
      for (final e in props) {
        final s = _child(e, 'lnSpc');
        if (s == null) continue;
        final pct = _child(s, 'spcPct')?.getAttribute('val');
        final pts = _child(s, 'spcPts')?.getAttribute('val');
        if (pct != null) lineMul = (int.tryParse(pct) ?? 100000) / 100000;
        if (pts != null) linePt = (int.tryParse(pts) ?? 0) / 100;
        break;
      }
      final marL = double.tryParse(pAttr('marL') ?? '');
      final indent = double.tryParse(pAttr('indent') ?? '');
      out.add(
        SlideParagraph(
          runs,
          align:
              pAttr('algn') ??
              (type == 'ctrTitle' || type == 'subTitle' ? 'ctr' : 'l'),
          bullet: bullet,
          level: lvl,
          bulletChar: buChar,
          autoNum: autoNum,
          autoNumStart: autoNum == null ? 1 : (autoCounters[lvl] ?? 1),
          bulletColor: buColor,
          bulletSize: buSize,
          spaceBefore: spc('spcBef'),
          spaceAfter: spc('spcAft'),
          lineSpacing: lineMul,
          lineSpacingPt: linePt,
          marginLeft: marL == null ? null : marL / _emuPerPt,
          indent: indent == null ? null : indent / _emuPerPt,
        ),
      );
    }
    return out;
  }

  static String _bulletChar(String c, String font) {
    if (c.isEmpty) return '•';
    final f = font.toLowerCase();
    final cp = c.runes.first;
    final code = cp >= 0xF000 && cp <= 0xF0FF ? cp - 0xF000 : cp;
    if (f.contains('wingdings')) {
      return switch (code) {
        0xA7 => '▪',
        0xA8 => '◆',
        0x6E => '■',
        0x6C => '●',
        0x71 => '❑',
        0x76 => '❖',
        0xD8 || 0xE0 => '➢',
        0xFC => '✓',
        _ => '•',
      };
    }
    if (f.contains('symbol')) return code == 0xB7 ? '•' : '•';
    if (cp >= 0xF000 && cp <= 0xF0FF) return '•';
    return c;
  }

  double? _masterSize(_Ctx ctx, String style, int lvl) {
    final s = _child(ctx.masterStyles, style);
    final l = _child(s, 'lvl${lvl + 1}pPr');
    final sz = double.tryParse(_child(l, 'defRPr')?.getAttribute('sz') ?? '');
    return sz == null ? null : sz / 100;
  }

  SlideShape? _picture(XmlElement pic, String part, _Xf xf) {
    final xfrm = _path(pic, ['spPr', 'xfrm']);
    final box = xfrm == null ? null : _box(xfrm);
    final blip = _path(pic, ['blipFill', 'blip']);
    if (box == null || blip == null) return null;
    final target = _rels(part)[_attrLocal(blip, 'embed')];
    if (target == null) return null;
    final lower = target.toLowerCase();
    // EMF/WMF/TIFF can't be decoded by Flutter's image codecs.
    if (lower.endsWith('.emf') ||
        lower.endsWith('.wmf') ||
        lower.endsWith('.tif') ||
        lower.endsWith('.tiff') ||
        lower.endsWith('.svg')) {
      return null;
    }
    final bytes = _bytes(target);
    if (bytes == null) return null;
    final r = xf.apply(box);
    final src = _path(pic, ['blipFill', 'srcRect']);
    List<double>? crop;
    if (src != null) {
      double f(String a) =>
          (int.tryParse(src.getAttribute(a) ?? '') ?? 0) / 100000;
      final c = [f('l'), f('t'), f('r'), f('b')];
      if (c.any((v) => v != 0)) crop = c;
    }
    final ln = _path(pic, ['spPr', 'ln']);
    final line =
        ln == null || _child(ln, 'noFill') != null
            ? null
            : _colorOf(_child(ln, 'solidFill'));
    return SlideShape(
      kind: SlideShapeKind.picture,
      x: r[0],
      y: r[1],
      w: r[2],
      h: r[3],
      image: bytes,
      line: line,
      lineWidth:
          (double.tryParse(ln?.getAttribute('w') ?? '') ?? 9525) / _emuPerPt,
      rotation: (double.tryParse(xfrm?.getAttribute('rot') ?? '') ?? 0) / 60000,
      geom: _path(pic, ['spPr', 'prstGeom'])?.getAttribute('prst'),
      crop: crop,
    );
  }

  SlideShape? _table(XmlElement frame, _Xf xf, _Ctx ctx) {
    final xfrm = _child(frame, 'xfrm');
    final box = xfrm == null ? null : _box(xfrm);
    final tbl = frame.findAllElements('tbl', namespaceUri: '*').firstOrNull;
    if (box == null || tbl == null) return null;
    final tblPr = _child(tbl, 'tblPr');
    final firstRow = tblPr?.getAttribute('firstRow') == '1';
    final bandRow = tblPr?.getAttribute('bandRow') == '1';
    final styleId = _child(tblPr, 'tableStyleId')?.innerText.trim();
    // Built-in "Medium Style 2" (PowerPoint's default) when the file uses
    // it without storing its definition.
    final accent = _theme['accent1'] ?? 0xFF4472C4;
    int tint(int argb, double t) {
      int ch(int v) => (v + (255 - v) * t).round().clamp(0, 255);
      return 0xFF000000 |
          (ch((argb >> 16) & 0xFF) << 16) |
          (ch((argb >> 8) & 0xFF) << 8) |
          ch(argb & 0xFF);
    }

    final styled =
        styleId == null ||
        styleId.toUpperCase() == '{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}';
    final rows = <List<String>>[];
    final cells = <List<SlideCell>>[];
    final heights = <double>[];
    final grid = [
      for (final g in _children(_child(tbl, 'tblGrid'), 'gridCol'))
        (double.tryParse(g.getAttribute('w') ?? '') ?? 0) / _emuPerPt,
    ];
    var ri = 0;
    for (final tr in _children(tbl, 'tr')) {
      heights.add(
        (double.tryParse(tr.getAttribute('h') ?? '') ?? 0) / _emuPerPt,
      );
      final texts = <String>[];
      final row = <SlideCell>[];
      final header = firstRow && ri == 0;
      for (final tc in _children(tr, 'tc')) {
        final tcPr = _child(tc, 'tcPr');
        int? fill = _colorOf(_child(tcPr, 'solidFill'));
        final noFill = _child(tcPr, 'noFill') != null;
        if (fill == null && !noFill && styled) {
          if (header) {
            fill = accent;
          } else if (bandRow) {
            final band = (ri - (firstRow ? 1 : 0)).isEven;
            fill = tint(accent, band ? 0.6 : 0.8);
          } else {
            fill = tint(accent, 0.8);
          }
        }
        final paras = _paragraphs(
          _child(tc, 'txBody'),
          type: null,
          inheritedSize: null,
          ctx: ctx,
          styleColor: header && styled ? 0xFFFFFFFF : null,
        );
        final fixed =
            header && styled
                ? [
                  for (final p in paras)
                    SlideParagraph([
                      for (final r in p.runs)
                        SlideRun(
                          r.text,
                          size: r.size,
                          bold: true,
                          italic: r.italic,
                          underline: r.underline,
                          color: r.color,
                          font: r.font,
                          strike: r.strike,
                        ),
                    ], align: p.align),
                ]
                : paras;
        final cellParas = fixed;
        final bc = <int?>[];
        final bw = <double>[];
        for (final side in ['lnL', 'lnT', 'lnR', 'lnB']) {
          final l = _child(tcPr, side);
          if (l == null || _child(l, 'noFill') != null) {
            bc.add(styled && l == null ? 0xFFFFFFFF : null);
            bw.add(styled && l == null ? 1 : 0);
            continue;
          }
          bc.add(_colorOf(_child(l, 'solidFill')) ?? 0xFF000000);
          bw.add(
            (double.tryParse(l.getAttribute('w') ?? '') ?? 12700) / _emuPerPt,
          );
        }
        double m(String a, double d) {
          final v = double.tryParse(tcPr?.getAttribute(a) ?? '');
          return v == null ? d : v / _emuPerPt;
        }

        row.add(
          SlideCell(
            cellParas,
            fill: fill,
            gridSpan: int.tryParse(tc.getAttribute('gridSpan') ?? '') ?? 1,
            rowSpan: int.tryParse(tc.getAttribute('rowSpan') ?? '') ?? 1,
            hMerge: tc.getAttribute('hMerge') == '1',
            vMerge: tc.getAttribute('vMerge') == '1',
            borderColors: bc,
            borderWidths: bw,
            anchor: tcPr?.getAttribute('anchor') ?? 't',
            margins: [
              m('marL', 7.2),
              m('marT', 3.6),
              m('marR', 7.2),
              m('marB', 3.6),
            ],
          ),
        );
        texts.add(
          tc
              .findAllElements('p', namespaceUri: '*')
              .map(
                (p) =>
                    p
                        .findAllElements('t', namespaceUri: '*')
                        .map((t) => t.innerText)
                        .join(),
              )
              .join('\n'),
        );
      }
      rows.add(texts);
      cells.add(row);
      ri++;
    }
    final r = xf.apply(box);
    final sx = xf.sx, sy = xf.sy;
    return SlideShape(
      kind: SlideShapeKind.table,
      x: r[0],
      y: r[1],
      w: r[2],
      h: r[3],
      table: rows,
      cells: cells,
      colWidths: [for (final g in grid) g * sx],
      rowHeights: [for (final h in heights) h * sy],
      paragraphs: [
        for (final row in rows) SlideParagraph([SlideRun(row.join('  '))]),
      ],
    );
  }
}

_Ph? _lk(Map<String, _Ph>? m, String k) => m == null ? null : m[k];

class _Ph {
  final List<double>? box; // EMU
  final double? size; // pt
  final String? anchor;
  final String type;

  /// The placeholder's list style (per-level text formatting).
  final XmlElement? lst;
  final XmlElement? bodyPr;
  const _Ph(
    this.box,
    this.size,
    this.anchor,
    this.type, [
    this.lst,
    this.bodyPr,
  ]);
}

class _Ctx {
  final Map<String, _Ph>? layout, master;
  final XmlElement? masterStyles;
  const _Ctx({this.layout, this.master, this.masterStyles});
}

/// Affine map (EMU -> EMU) for group shapes; [apply] returns points.
class _Xf {
  final double dx, dy, sx, sy;
  const _Xf(this.dx, this.dy, this.sx, this.sy);
  static const identity = _Xf(0, 0, 1, 1);

  /// This transform applied after [inner] (inner maps child -> group space).
  _Xf then(_Xf inner) =>
      _Xf(dx + inner.dx * sx, dy + inner.dy * sy, sx * inner.sx, sy * inner.sy);

  List<double> apply(List<double> b) => [
    (dx + b[0] * sx) / PptxReader._emuPerPt,
    (dy + b[1] * sy) / PptxReader._emuPerPt,
    (b[2] * sx) / PptxReader._emuPerPt,
    (b[3] * sy) / PptxReader._emuPerPt,
  ];
}
