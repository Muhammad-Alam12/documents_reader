import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Rebuilds the cross-reference data of a damaged PDF, in pure Dart.
///
/// Compressed PDFs (PDF 1.5+ "object streams" with a cross-reference
/// *stream*) are often written by online compressors and scanner apps with
/// offsets that don't match the file, or arrive with a wrong `startxref`
/// after a download. Desktop readers repair this silently; Syncfusion's
/// parser only repairs classic xref tables, so these files failed to open
/// with "Invalid cross reference table".
///
/// [rebuild] scans the file for every `N G obj`, reads the object numbers
/// stored inside each object stream, and appends a fresh, uncompressed
/// cross-reference stream (an incremental update: nothing already in the
/// file changes) whose `startxref` points at it. Returns null when the
/// file has no recognisable objects or catalog.
class PdfRepair {
  PdfRepair._();

  static final _objRe = RegExp(r'(\d{1,10})\s+(\d{1,5})\s+obj\b');

  static Uint8List? rebuild(Uint8List bytes) {
    // latin1 keeps one char per byte, so string offsets are byte offsets.
    final s = latin1.decode(bytes, allowInvalid: true);
    // Readers count offsets from "%PDF-" (junk before it is ignored).
    final head = s.indexOf('%PDF-');
    final base = head > 0 && head < 1024 ? head : 0;
    final direct = <int, int>{}; // obj -> byte offset (last one wins)
    final gens = <int, int>{};
    for (final m in _objRe.allMatches(s)) {
      // Only at a line start (or file start) to skip "1 0 obj" in text.
      final i = m.start;
      if (i > 0) {
        final prev = s.codeUnitAt(i - 1);
        if (prev != 0x0A && prev != 0x0D && prev != 0x20 && prev != 0x3E) {
          continue;
        }
      }
      final n = int.parse(m[1]!);
      direct[n] = i;
      gens[n] = int.parse(m[2]!);
    }
    if (direct.isEmpty) return null;

    // Objects stored inside object streams.
    final compressed = <int, (int, int)>{}; // obj -> (stream obj, index)
    String? rootRef, infoRef, idArr, encryptRef;
    for (final e in direct.entries) {
      final start = e.value;
      final dictEnd = _dictEnd(s, start);
      if (dictEnd == null) continue;
      final dict = s.substring(start, dictEnd);
      if (RegExp(r'/Type\s*/XRef\b').hasMatch(dict) || dict.contains('/Root')) {
        rootRef ??= _ref(dict, 'Root');
        infoRef ??= _ref(dict, 'Info');
        encryptRef ??= _ref(dict, 'Encrypt');
        idArr ??= RegExp(r'/ID\s*(\[[^\]]*\])').firstMatch(dict)?.group(1);
      }
      if (!RegExp(r'/Type\s*/ObjStm\b').hasMatch(dict)) continue;
      final data = _streamData(bytes, s, dictEnd, dict);
      if (data == null) continue;
      final n = int.tryParse(
        RegExp(r'/N\s+(\d+)').firstMatch(dict)?.group(1) ?? '',
      );
      if (n == null) continue;
      final header = latin1.decode(
        data.sublist(0, data.length.clamp(0, 20 * n + 64)),
        allowInvalid: true,
      );
      final nums =
          RegExp(
            r'\d+',
          ).allMatches(header).map((m) => int.parse(m[0]!)).toList();
      for (var k = 0; k < n && 2 * k + 1 < nums.length; k++) {
        compressed.putIfAbsent(nums[2 * k], () => (e.key, k));
      }
    }

    // A trailer dictionary of a classic table, if the file has one.
    final trailer =
        RegExp(
          r'trailer\s*<<([\s\S]*?)>>\s*startxref',
        ).allMatches(s).lastOrNull;
    if (trailer != null) {
      final t = trailer[1]!;
      rootRef ??= _ref(t, 'Root');
      infoRef ??= _ref(t, 'Info');
      encryptRef ??= _ref(t, 'Encrypt');
      idArr ??= RegExp(r'/ID\s*(\[[^\]]*\])').firstMatch(t)?.group(1);
    }
    if (rootRef == null) {
      // Find the catalog among the direct objects.
      for (final e in direct.entries) {
        final end = _dictEnd(s, e.value);
        if (end == null) continue;
        if (RegExp(r'/Type\s*/Catalog\b').hasMatch(s.substring(e.value, end))) {
          rootRef = '${e.key} ${gens[e.key] ?? 0} R';
          break;
        }
      }
    }
    if (rootRef == null) return null;

    final all = {...direct.keys, ...compressed.keys};
    final maxObj = all.reduce((a, b) => a > b ? a : b);
    final xrefNum = maxObj + 1;
    final size = xrefNum + 1;

    final body = BytesBuilder();
    body.add(bytes);
    if (bytes.isNotEmpty && bytes.last != 0x0A) body.addByte(0x0A);
    final xrefOffset = body.length;

    // Entries: type(1) field2(4) field3(2), for objects 0..xrefNum.
    final table = ByteData(size * 7);
    void entry(int i, int type, int f2, int f3) {
      table.setUint8(i * 7, type);
      table.setUint32(i * 7 + 1, f2);
      table.setUint16(i * 7 + 5, f3);
    }

    entry(0, 0, 0, 0xFFFF);
    for (var i = 1; i < xrefNum; i++) {
      if (direct.containsKey(i)) {
        entry(i, 1, direct[i]! - base, (gens[i] ?? 0) & 0xFFFF);
      } else if (compressed.containsKey(i)) {
        final (stm, idx) = compressed[i]!;
        entry(i, 2, stm, idx);
      } else {
        entry(i, 0, 0, 0xFFFF);
      }
    }
    entry(xrefNum, 1, xrefOffset - base, 0);
    final data = table.buffer.asUint8List();
    final dict =
        StringBuffer()
          ..write('$xrefNum 0 obj\n<< /Type /XRef /Size $size /W [1 4 2] ')
          ..write('/Root $rootRef ')
          ..write(infoRef == null ? '' : '/Info $infoRef ')
          ..write(encryptRef == null ? '' : '/Encrypt $encryptRef ')
          ..write(idArr == null ? '' : '/ID $idArr ')
          ..write('/Length ${data.length} >>\nstream\n');
    body.add(latin1.encode(dict.toString()));
    body.add(data);
    body.add(
      latin1.encode(
        '\nendstream\nendobj\nstartxref\n${xrefOffset - base}\n%%EOF\n',
      ),
    );
    return body.takeBytes();
  }

  static String? _ref(String dict, String key) =>
      RegExp('/$key\\s+(\\d+\\s+\\d+\\s+R)').firstMatch(dict)?.group(1);

  /// Index just after the object's top-level dictionary (">>"), or null.
  static int? _dictEnd(String s, int objStart) {
    final open = s.indexOf('<<', objStart);
    if (open < 0 || open - objStart > 40) return null;
    var depth = 0;
    for (var i = open; i < s.length - 1 && i < open + 200000; i++) {
      final c = s.codeUnitAt(i);
      if (c == 0x3C && s.codeUnitAt(i + 1) == 0x3C) {
        depth++;
        i++;
      } else if (c == 0x3E && s.codeUnitAt(i + 1) == 0x3E) {
        depth--;
        i++;
        if (depth == 0) return i + 1;
      } else if (c == 0x28) {
        // Skip a literal string (may contain brackets).
        var esc = false, nest = 0;
        for (i++; i < s.length; i++) {
          final d = s.codeUnitAt(i);
          if (esc) {
            esc = false;
          } else if (d == 0x5C) {
            esc = true;
          } else if (d == 0x28) {
            nest++;
          } else if (d == 0x29) {
            if (nest == 0) break;
            nest--;
          }
        }
      }
    }
    return null;
  }

  /// Decoded data of the stream that follows a dictionary (Flate only).
  static Uint8List? _streamData(
    Uint8List b,
    String s,
    int dictEnd,
    String dict,
  ) {
    final k = s.indexOf('stream', dictEnd);
    if (k < 0 || k - dictEnd > 20) return null;
    var start = k + 6;
    if (start < s.length && s.codeUnitAt(start) == 0x0D) start++;
    if (start < s.length && s.codeUnitAt(start) == 0x0A) start++;
    final len = int.tryParse(
      RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R)').firstMatch(dict)?.group(1) ?? '',
    );
    var end = len != null && start + len <= b.length ? start + len : -1;
    if (end < 0) {
      final e = s.indexOf('endstream', start);
      if (e < 0) return null;
      end = e;
    }
    final raw = Uint8List.sublistView(b, start, end);
    if (!dict.contains('/FlateDecode') && !dict.contains('/Fl ')) {
      return dict.contains('/Filter') ? null : raw;
    }
    try {
      return Uint8List.fromList(const ZLibDecoder().decodeBytes(raw));
    } catch (_) {
      try {
        // Some writers drop the zlib header.
        return Uint8List.fromList(Inflate(raw.sublist(2)).getBytes());
      } catch (_) {
        return null;
      }
    }
  }
}
