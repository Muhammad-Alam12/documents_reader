import 'dart:typed_data';

import 'cfb.dart';

/// Text of a legacy Word 97-2003 (.doc) file, read through the document's
/// piece table (MS-DOC 2.4.1): the main text only (no headers, footnotes
/// or text boxes), field codes dropped and their results kept, table cells
/// as tabs, page breaks as section breaks. Pure Dart; call it inside
/// `Isolate.run`. Word 6/95 and encrypted files are refused.
class DocReader {
  DocReader._();

  static List<String> read(List<int> input) {
    final cfb = CfbFile.parse(input);
    final word = cfb.stream('WordDocument');
    if (word == null || word.length < 0x200) {
      throw const FormatException('No Word document in this file');
    }
    final wd = ByteData.sublistView(word);
    final ident = wd.getUint16(0, Endian.little);
    if (ident != 0xA5EC) {
      throw const FormatException('Not a Word 97-2003 document');
    }
    final flags = wd.getUint16(0x0A, Endian.little);
    if (flags & 0x0100 != 0) {
      throw const FormatException('This document is password protected');
    }
    final table = cfb.stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
    if (table == null) {
      throw const FormatException('This Word file has no text table');
    }

    // FIB: base (32 bytes), then the variable-length arrays.
    var o = 32;
    final csw = wd.getUint16(o, Endian.little);
    o += 2 + csw * 2;
    final cslw = wd.getUint16(o, Endian.little);
    final rgLw = o + 2;
    o += 2 + cslw * 4;
    o += 2; // cbRgFcLcb
    final ccpText = wd.getInt32(rgLw + 3 * 4, Endian.little);
    final fcClx = wd.getUint32(o + 33 * 8, Endian.little);
    final lcbClx = wd.getUint32(o + 33 * 8 + 4, Endian.little);
    if (lcbClx == 0 || fcClx + lcbClx > table.length) {
      throw const FormatException('This Word file has no readable text');
    }

    final td = ByteData.sublistView(table);
    var p = fcClx;
    final end = fcClx + lcbClx;
    int? plc, plcLen;
    while (p < end) {
      final type = table[p];
      if (type == 0x01) {
        p += 3 + td.getInt16(p + 1, Endian.little);
      } else if (type == 0x02) {
        plcLen = td.getUint32(p + 1, Endian.little);
        plc = p + 5;
        break;
      } else {
        break;
      }
    }
    if (plc == null || plcLen == null || plc + plcLen > table.length) {
      throw const FormatException('This Word file has no readable text');
    }
    final n = (plcLen - 4) ~/ 12;
    final text = StringBuffer();
    var budget = ccpText > 0 ? ccpText : 1 << 30;
    for (var i = 0; i < n && budget > 0; i++) {
      final cpStart = td.getUint32(plc + i * 4, Endian.little);
      final cpEnd = td.getUint32(plc + (i + 1) * 4, Endian.little);
      var count = cpEnd - cpStart;
      if (count <= 0) continue;
      if (count > budget) count = budget;
      budget -= count;
      final fcRaw = td.getUint32(plc + (n + 1) * 4 + i * 8 + 2, Endian.little);
      final compressed = fcRaw & 0x40000000 != 0;
      final fc = fcRaw & 0x3FFFFFFF;
      if (compressed) {
        final off = fc ~/ 2;
        if (off + count > word.length) continue;
        for (var k = 0; k < count; k++) {
          text.writeCharCode(_cp1252(word[off + k]));
        }
      } else {
        if (fc + count * 2 > word.length) continue;
        final units = Uint16List(count);
        for (var k = 0; k < count; k++) {
          units[k] = wd.getUint16(fc + k * 2, Endian.little);
        }
        text.write(String.fromCharCodes(units));
      }
    }
    return _clean(text.toString());
  }

  /// Drops field codes (keeps their results) and control characters;
  /// splits at page breaks.
  static List<String> _clean(String raw) {
    final out = StringBuffer();
    var depth = 0; // inside a field code (between 0x13 and 0x14)
    final codeStack = <bool>[];
    for (final r in raw.runes) {
      switch (r) {
        case 0x13: // field begin: code follows
          codeStack.add(true);
          depth++;
        case 0x14: // separator: result follows
          if (codeStack.isNotEmpty && codeStack.last) {
            codeStack[codeStack.length - 1] = false;
            depth--;
          }
        case 0x15: // field end
          if (codeStack.isNotEmpty) {
            if (codeStack.removeLast()) depth--;
          }
        default:
          if (depth > 0) continue;
          if (r == 0x0D || r == 0x0B) {
            out.write('\n');
          } else if (r == 0x07) {
            out.write('\t'); // table cell / row end
          } else if (r == 0x0C) {
            out.write('\u000C');
          } else if (r == 0x09) {
            out.write('\t');
          } else if (r == 0x1E) {
            out.write('-'); // non-breaking hyphen
          } else if (r >= 0x20 && r != 0xFFFF) {
            out.writeCharCode(r);
          }
      }
    }
    final pages =
        out
            .toString()
            .split('\u000C')
            .map((s) => s.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim())
            .where((s) => s.isNotEmpty)
            .toList();
    return pages.isEmpty ? [''] : pages;
  }

  static const _hi = <int>[
    0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
    0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
  ];
  static int _cp1252(int b) => b >= 0x80 && b < 0xA0 ? _hi[b - 0x80] : b;
}
