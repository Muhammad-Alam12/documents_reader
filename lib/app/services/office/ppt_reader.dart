import 'dart:convert';
import 'dart:typed_data';

import 'cfb.dart';
import 'slide_model.dart';

/// Best-effort reader for legacy binary PowerPoint 97-2003 (.ppt) files.
///
/// Reads the slide size, the text of each slide (titles and bodies, in
/// order) and the JPEG/PNG pictures stored in the file. Layout, fonts and
/// picture placement are not recovered, so the viewer shows each slide as
/// its text on a blank slide and the pictures after the slides.
/// Throws [FormatException] when the file can't be read.
class PptReader {
  PptReader._();

  // Record types (MS-PPT).
  static const _documentAtom = 0x03E9;
  static const _slide = 0x03EE;
  static const _slideListWithText = 0x0FF0;
  static const _slidePersistAtom = 0x03F3;
  static const _textHeaderAtom = 0x0F9F;
  static const _textCharsAtom = 0x0FA0;
  static const _textBytesAtom = 0x0FA8;
  static const _cString = 0x0FBA;
  static const _userEditAtom = 0x0FF5;

  static SlideDeck read(List<int> bytes) {
    final cfb = CfbFile.parse(bytes);
    final doc = cfb.stream('PowerPoint Document');
    if (doc == null) {
      throw const FormatException('No PowerPoint data in this file');
    }
    if (cfb.stream('EncryptedSummary') != null) {
      throw const FormatException('This presentation is password protected');
    }

    var width = 720.0, height = 540.0; // 10 x 7.5 in, in points
    final groups = <List<_Text>>[]; // SlideListWithText (slides), per slide
    final slideContainers = <List<_Text>>[];

    void walk(
      int start,
      int end, {
      required int depth,
      List<_Text>? sink,
      int? slwtInstance,
    }) {
      var off = start;
      final bd = ByteData.sublistView(doc);
      var textType = 0;
      while (off + 8 <= end) {
        final verInst = bd.getUint16(off, Endian.little);
        final type = bd.getUint16(off + 2, Endian.little);
        final len = bd.getUint32(off + 4, Endian.little);
        final body = off + 8;
        final next = body + len;
        if (next > end || next < body) break; // corrupt length
        final isContainer = (verInst & 0x0F) == 0x0F;
        final instance = verInst >> 4;
        switch (type) {
          case _documentAtom:
            if (len >= 8) {
              // Slide size in master units (576 per inch) -> points.
              final w = bd.getInt32(body, Endian.little);
              final h = bd.getInt32(body + 4, Endian.little);
              if (w > 0 && h > 0) {
                width = w / 8;
                height = h / 8;
              }
            }
          case _slidePersistAtom:
            if (slwtInstance == 0) groups.add(<_Text>[]);
          case _textHeaderAtom:
            if (len >= 4) textType = bd.getUint32(body, Endian.little);
          case _textCharsAtom:
          case _textBytesAtom:
          case _cString:
            final text =
                type == _textBytesAtom
                    ? latin1.decode(Uint8List.sublistView(doc, body, next))
                    : _utf16(doc, body, len);
            final t = _Text(text, type == _cString ? -1 : textType);
            if (slwtInstance == 0 && groups.isNotEmpty && type != _cString) {
              groups.last.add(t);
            } else if (sink != null && type != _cString) {
              sink.add(t);
            }
          case _userEditAtom:
            break;
        }
        if (isContainer && depth < 12) {
          if (type == _slide) {
            final texts = <_Text>[];
            slideContainers.add(texts);
            walk(body, next, depth: depth + 1, sink: texts);
          } else if (type == _slideListWithText) {
            walk(body, next, depth: depth + 1, slwtInstance: instance);
          } else {
            walk(
              body,
              next,
              depth: depth + 1,
              sink: sink,
              slwtInstance: slwtInstance,
            );
          }
        }
        off = next;
      }
    }

    walk(0, doc.length, depth: 0);

    // Prefer the slide list (presentation order); fall back to the text
    // found inside the slide containers (newer writers keep it there).
    var perSlide = groups;
    final groupChars = groups.fold<int>(
      0,
      (n, g) => n + g.fold<int>(0, (m, t) => m + t.text.trim().length),
    );
    final containerChars = slideContainers.fold<int>(
      0,
      (n, g) => n + g.fold<int>(0, (m, t) => m + t.text.trim().length),
    );
    if (groupChars == 0 && containerChars > 0) perSlide = slideContainers;
    if (perSlide.isEmpty && slideContainers.isNotEmpty) {
      perSlide = slideContainers;
    }

    final slides = <SlideData>[
      for (final texts in perSlide) _layout(texts, width, height),
    ];
    if (slides.isEmpty) {
      throw const FormatException('No slides found in this presentation');
    }
    return SlideDeck(
      width: width,
      height: height,
      slides: slides,
      looseImages: _pictures(cfb.stream('Pictures')),
      textOnly: true,
    );
  }

  static String _utf16(Uint8List b, int off, int len) {
    final bd = ByteData.sublistView(b);
    final codes = <int>[];
    for (var i = 0; i + 1 < len; i += 2) {
      codes.add(bd.getUint16(off + i, Endian.little));
    }
    return String.fromCharCodes(codes);
  }

  /// Title at the top, everything else below it, like a default layout.
  static SlideData _layout(List<_Text> texts, double w, double h) {
    // Text types: 0 title, 6 center title, 1 body, 5 center body, 2 notes,
    // 4 other, 7 half body, 8 quarter body.
    final cleaned = [
      for (final t in texts)
        if (t.text.trim().isNotEmpty && t.type != 2)
          _Text(
            t.text
                .replaceAll('\r', '\n')
                .replaceAll('\u000B', '\n')
                .replaceAll(RegExp(r'[\u0000-\u0008\u000E-\u001F]'), ''),
            t.type,
          ),
    ];
    final title = cleaned.where((t) => t.type == 0 || t.type == 6).firstOrNull;
    final rest = cleaned.where((t) => !identical(t, title)).toList();
    final shapes = <SlideShape>[];
    if (title != null) {
      shapes.add(
        SlideShape(
          kind: SlideShapeKind.text,
          x: w * 0.07,
          y: rest.isEmpty ? h * 0.3 : h * 0.06,
          w: w * 0.86,
          h: rest.isEmpty ? h * 0.3 : h * 0.18,
          anchor: 'ctr',
          paragraphs: [
            for (final line in title.text.split('\n'))
              SlideParagraph([
                SlideRun(line, size: title.type == 6 ? 40 : 34, bold: true),
              ], align: title.type == 6 || rest.isEmpty ? 'ctr' : 'l'),
          ],
        ),
      );
    }
    if (rest.isNotEmpty) {
      final lines = <SlideParagraph>[];
      for (final t in rest) {
        final centered = t.type == 5;
        for (final line in t.text.split('\n')) {
          if (line.trim().isEmpty) continue;
          final indent = RegExp(r'^\t*').firstMatch(line)!.group(0)!.length;
          lines.add(
            SlideParagraph(
              [SlideRun(line.trim(), size: indent > 0 ? 20 : 24)],
              align: centered ? 'ctr' : 'l',
              bullet: (t.type == 1 || t.type == 7 || t.type == 8) && !centered,
              level: indent,
            ),
          );
        }
      }
      // Shrink long slides so the text fits the box.
      final scale =
          lines.length > 10 ? (10 / lines.length).clamp(0.45, 1.0) : 1.0;
      shapes.add(
        SlideShape(
          kind: SlideShapeKind.text,
          x: w * 0.07,
          y: title == null ? h * 0.08 : h * 0.27,
          w: w * 0.86,
          h: title == null ? h * 0.84 : h * 0.66,
          paragraphs: [
            for (final p in lines)
              SlideParagraph(
                [
                  for (final r in p.runs)
                    SlideRun(r.text, size: r.size * scale),
                ],
                align: p.align,
                bullet: p.bullet,
                level: p.level,
              ),
          ],
        ),
      );
    }
    return SlideData(shapes: shapes);
  }

  /// JPEG and PNG pictures from the Pictures stream (OfficeArt BLIPs).
  static List<Uint8List> _pictures(Uint8List? s) {
    if (s == null) return const [];
    final out = <Uint8List>[];
    final bd = ByteData.sublistView(s);
    var off = 0;
    while (off + 8 <= s.length && out.length < 200) {
      final verInst = bd.getUint16(off, Endian.little);
      final type = bd.getUint16(off + 2, Endian.little);
      final len = bd.getUint32(off + 4, Endian.little);
      final body = off + 8;
      final end = body + len;
      if (end > s.length || len == 0) break;
      final inst = verInst >> 4;
      int? header;
      switch (type) {
        case 0xF01D: // JPEG (RGB)
        case 0xF02A: // JPEG (CMYK)
          header = (inst == 0x46B || inst == 0x6E3) ? 33 : 17;
        case 0xF01E: // PNG
          header = inst == 0x6E1 ? 33 : 17;
      }
      if (header != null && body + header < end) {
        out.add(Uint8List.sublistView(s, body + header, end));
      }
      off = end;
    }
    return out;
  }
}

class _Text {
  final String text;
  final int type;
  const _Text(this.text, this.type);
}
