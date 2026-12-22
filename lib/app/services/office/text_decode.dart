import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// Plain-text helpers shared by the text extractors (translation, AI,
/// conversions). Pure Dart, safe in background isolates.
class TextDecode {
  TextDecode._();

  /// Decodes a text file whatever its encoding: UTF-8 (with or without a
  /// byte order mark), UTF-16 LE/BE (with a BOM, or detected from the zero
  /// bytes Notepad-style files have), and Windows-1252 when the bytes are
  /// not valid UTF-8.
  static String decode(List<int> bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    if (bytes.length >= 2) {
      if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
        return _utf16(bytes.sublist(2), little: true);
      }
      if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
        return _utf16(bytes.sublist(2), little: false);
      }
      // UTF-16 without a BOM: every other byte is zero in Latin text.
      final n = bytes.length > 400 ? 400 : bytes.length;
      var evenZero = 0, oddZero = 0;
      for (var i = 0; i + 1 < n; i += 2) {
        if (bytes[i] == 0) evenZero++;
        if (bytes[i + 1] == 0) oddZero++;
      }
      final pairs = n ~/ 2;
      if (pairs > 4 && oddZero > pairs * 0.4 && evenZero < pairs * 0.05) {
        return _utf16(bytes, little: true);
      }
      if (pairs > 4 && evenZero > pairs * 0.4 && oddZero < pairs * 0.05) {
        return _utf16(bytes, little: false);
      }
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return cp1252(bytes);
    }
  }

  static String _utf16(List<int> b, {required bool little}) {
    final units = <int>[];
    for (var i = 0; i + 1 < b.length; i += 2) {
      units.add(little ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1]);
    }
    return String.fromCharCodes(units);
  }

  static const _cp1252High = [
    0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
    0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
  ];

  /// Windows-1252 (the usual encoding of old Western text and RTF).
  static String cp1252(List<int> bytes) => String.fromCharCodes(
    bytes.map((b) => b >= 0x80 && b < 0xA0 ? _cp1252High[b - 0x80] : b),
  );

  static int _cp1252Char(int b) =>
      b >= 0x80 && b < 0xA0 ? _cp1252High[b - 0x80] : b;

  // ------------------------------------------------------------------ RTF
  /// Groups whose text is never shown.
  static const _skipDest = {
    'fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'object', //
    'header', 'footer', 'headerl', 'headerr', 'headerf', 'footerl',
    'footerr', 'footerf', 'listtable', 'listoverridetable', 'rsidtbl',
    'generator', 'xmlnstbl', 'themedata', 'colorschememapping',
    'datastore', 'latentstyles', 'mmathPr', 'fldinst', 'filetbl',
    'revtbl', 'pgdsctbl', 'bkmkstart', 'bkmkend', 'nonshppict',
  };

  /// RTF to plain text: a small tokenizer that keeps paragraphs, line
  /// breaks and tabs, decodes `\'hh` (Windows-1252) and `\uN` (Unicode, so
  /// Urdu, Arabic, Chinese… RTF files read correctly), and drops font
  /// tables, pictures, headers and other hidden groups.
  static String rtfToText(String rtf) {
    final out = StringBuffer();
    // Per group: (skipping, unicode fallback count).
    final stack = <(bool, int)>[];
    var skip = false;
    var uc = 1;
    var pendingSkip = 0; // fallback chars to drop after \uN
    var i = 0;
    final n = rtf.length;
    void emit(String s) {
      if (!skip) out.write(s);
    }

    while (i < n) {
      final c = rtf[i];
      if (c == '{') {
        stack.add((skip, uc));
        i++;
        continue;
      }
      if (c == '}') {
        if (stack.isNotEmpty) {
          final (s, u) = stack.removeLast();
          skip = s;
          uc = u;
        }
        pendingSkip = 0;
        i++;
        continue;
      }
      if (c == '\\') {
        if (i + 1 >= n) break;
        final d = rtf[i + 1];
        // Control symbols.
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
          final hex = i + 4 <= n ? rtf.substring(i + 2, i + 4) : '';
          final v = int.tryParse(hex, radix: 16);
          i += 4;
          if (pendingSkip > 0) {
            pendingSkip--;
            continue;
          }
          if (v != null) emit(String.fromCharCode(_cp1252Char(v)));
          continue;
        }
        if (d == '*') {
          // \* marks an optional destination nobody needs to show.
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
          emit('\n');
          i += 2;
          continue;
        }
        // Control word: letters, optional signed number, optional space.
        var j = i + 1;
        while (j < n && _isLetter(rtf.codeUnitAt(j))) {
          j++;
        }
        final word = rtf.substring(i + 1, j);
        var k = j;
        if (k < n && (rtf[k] == '-' || _isDigit(rtf.codeUnitAt(k)))) {
          k++;
          while (k < n && _isDigit(rtf.codeUnitAt(k))) {
            k++;
          }
        }
        final param = int.tryParse(rtf.substring(j, k));
        if (k < n && rtf[k] == ' ') k++;
        i = k;
        if (word.isEmpty) continue;
        if (_skipDest.contains(word)) {
          skip = true;
          continue;
        }
        switch (word) {
          case 'par':
          case 'line':
          case 'sect':
          case 'page':
          case 'row':
            emit('\n');
          case 'tab':
          case 'cell':
            emit('\t');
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
        }
        continue;
      }
      if (c == '\r' || c == '\n') {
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
    return out
        .toString()
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static bool _isLetter(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  // ----------------------------------------------------------------- HTML
  static const _blockTags = {
    'address', 'article', 'aside', 'blockquote', 'dd', 'div', 'dl', 'dt', //
    'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5',
    'h6', 'header', 'hr', 'li', 'main', 'nav', 'ol', 'p', 'pre', 'section',
    'table', 'tr', 'ul', 'body', 'caption', 'tbody', 'thead', 'tfoot',
  };

  /// HTML (and EPUB chapters) to text: every visible text node once, in
  /// document order, with blank lines between blocks and tabs between
  /// table cells. Earlier builds only kept p/li/h*/td… elements, so text
  /// directly inside a div or span was lost and nested blocks repeated.
  static String htmlToText(String src) {
    final doc = html.parse(src);
    doc
        .querySelectorAll('script,style,noscript,template,head')
        .forEach((e) => e.remove());
    final root = doc.body ?? doc.documentElement;
    if (root == null) return '';
    final out = _Out();
    void walk(dom.Node node) {
      for (final ch in node.nodes) {
        if (ch is dom.Text) {
          final t = ch.text.replaceAll(RegExp(r'\s+'), ' ');
          if (t.trim().isEmpty) {
            out.space();
          } else {
            out.write(t);
          }
        } else if (ch is dom.Element) {
          final tag = ch.localName ?? '';
          if (tag == 'br') {
            out.write('\n');
            continue;
          }
          if (tag == 'pre') {
            out.block();
            out.write(ch.text);
            out.block();
            continue;
          }
          if (tag == 'tr') {
            out.line();
            walk(ch);
            out.line();
            continue;
          }
          if (tag == 'td' || tag == 'th') {
            out.cell();
            walk(ch);
            continue;
          }
          final block = _blockTags.contains(tag);
          if (block) out.block();
          if (tag == 'li') out.write('• ');
          walk(ch);
          if (block) out.block();
        }
      }
    }

    walk(root);
    return out
        .toString()
        .split('\n')
        .map((l) => l.trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}

/// A text buffer that knows its last characters (no O(n²) toString).
class _Out {
  final _b = StringBuffer();
  String _tail = '';

  void write(String s) {
    if (s.isEmpty) return;
    _b.write(s);
    _tail = s.length >= 2 ? s.substring(s.length - 2) : '$_tail$s';
    if (_tail.length > 2) _tail = _tail.substring(_tail.length - 2);
  }

  bool get _empty => _b.isEmpty;
  bool get _endsLine => _tail.endsWith('\n');

  void space() {
    if (!_empty &&
        !_tail.endsWith(' ') &&
        !_endsLine &&
        !_tail.endsWith('\t')) {
      write(' ');
    }
  }

  void line() {
    if (!_empty && !_endsLine) write('\n');
  }

  void block() {
    if (_empty || _tail == '\n\n') return;
    write(_endsLine ? '\n' : '\n\n');
  }

  void cell() {
    if (!_empty && !_endsLine) write('\t');
  }

  @override
  String toString() => _b.toString();
}
