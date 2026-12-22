import 'dart:convert';
import 'dart:typed_data';

import 'cfb.dart';

/// Works out a file's real format from its bytes, for files that arrive
/// without a usable extension (Android "Open with" / share URIs, WhatsApp
/// and Drive downloads named "document" or "1234") or with the wrong one
/// (an ".xls" that is really HTML or an .xlsx, an ".xlsx" that is an old
/// binary workbook). Pure Dart.
class FormatSniffer {
  FormatSniffer._();

  /// MIME type -> extension, for when the bytes alone do not tell.
  static const mimeExt = <String, String>{
    'application/pdf': 'pdf',
    'application/x-pdf': 'pdf',
    'application/msword': 'doc',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
        'docx',
    'application/vnd.ms-word.document.macroenabled.12': 'docx',
    'application/rtf': 'rtf',
    'text/rtf': 'rtf',
    'application/vnd.oasis.opendocument.text': 'odt',
    'application/vnd.ms-excel': 'xls',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'xlsx',
    'application/vnd.ms-excel.sheet.macroenabled.12': 'xlsx',
    'text/csv': 'csv',
    'text/comma-separated-values': 'csv',
    'application/csv': 'csv',
    'text/tab-separated-values': 'csv',
    'application/vnd.oasis.opendocument.spreadsheet': 'ods',
    'application/vnd.ms-powerpoint': 'ppt',
    'application/mspowerpoint': 'ppt',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation':
        'pptx',
    'application/vnd.openxmlformats-officedocument.presentationml.slideshow':
        'pptx',
    'application/vnd.oasis.opendocument.presentation': 'odp',
    'application/epub+zip': 'epub',
    'text/html': 'html',
    'text/plain': 'txt',
    'text/markdown': 'md',
    'text/x-markdown': 'md',
    'application/json': 'json',
    'application/xml': 'xml',
    'text/xml': 'xml',
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
    'image/heic': 'heic',
    'image/heif': 'heif',
  };

  static String? extForMime(String? mime) {
    if (mime == null) return null;
    final m = mime.toLowerCase().split(';').first.trim();
    return mimeExt[m];
  }

  static bool _startsWith(List<int> b, List<int> sig, [int at = 0]) {
    if (b.length < at + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (b[at + i] != sig[i]) return false;
    }
    return true;
  }

  static bool isZip(List<int> b) =>
      _startsWith(b, const [0x50, 0x4B, 0x03, 0x04]);

  static bool isCfb(List<int> b) =>
      _startsWith(b, const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);

  /// The format of [bytes] as an extension DocuAI handles, or null when it
  /// can't tell. [hint] is the extension the file came with (or the one its
  /// MIME type suggests); it settles cases the bytes leave open (text vs
  /// CSV, which OOXML type an encrypted package holds).
  static String? detect(Uint8List bytes, {String? hint, String? mime}) {
    hint = hint?.toLowerCase();
    final fromMime = extForMime(mime);
    final h = hint ?? fromMime;
    final head = bytes.length > 2048 ? bytes.sublist(0, 2048) : bytes;
    final headText = latin1.decode(head, allowInvalid: true);

    if (headText.contains('%PDF-')) return 'pdf';
    if (_startsWith(bytes, const [0xFF, 0xD8, 0xFF])) return 'jpg';
    if (_startsWith(bytes, const [0x89, 0x50, 0x4E, 0x47])) return 'png';
    if (_startsWith(bytes, ascii.encode('RIFF')) &&
        _startsWith(bytes, ascii.encode('WEBP'), 8)) {
      return 'webp';
    }
    if (_startsWith(bytes, ascii.encode('ftyp'), 4)) {
      final brand = latin1.decode(bytes.sublist(8, 12), allowInvalid: true);
      if (const {
        'heic',
        'heix',
        'hevc',
        'hevx',
        'mif1',
        'msf1',
      }.contains(brand)) {
        return 'heic';
      }
    }
    if (isZip(bytes)) return _zipKind(bytes, h);
    if (isCfb(bytes)) return _cfbKind(bytes, h);
    if (headText.startsWith(r'{\rtf')) return 'rtf';

    // Text-like: decide by content, then by the hint.
    final t = headText.trimLeft().toLowerCase();
    if (t.startsWith('<!doctype html') ||
        t.startsWith('<html') ||
        (t.startsWith('<') && t.contains('<table'))) {
      // Excel's "web page" exports and bank statements saved as .xls.
      return h == 'xls' || h == 'xlsx' ? 'xls' : 'html';
    }
    if (t.startsWith('<?xml') &&
        t.contains('urn:schemas-microsoft-com:office:spreadsheet')) {
      return 'xls'; // Excel 2003 XML spreadsheet
    }
    if (h != null && h.isNotEmpty) return h;
    if (_looksLikeText(head)) return 'txt';
    return null;
  }

  static bool _looksLikeText(List<int> b) {
    if (b.isEmpty) return false;
    var bad = 0;
    for (final c in b) {
      if (c == 0) return false;
      if (c < 9 || (c > 13 && c < 32)) bad++;
    }
    return bad * 20 < b.length;
  }

  static String? _zipKind(Uint8List bytes, String? hint) {
    // OOXML / ODF / EPUB name their parts in the local file headers; the
    // first ones are enough (content types and the main part come first).
    final scan = bytes.length > (2 << 20) ? bytes.sublist(0, 2 << 20) : bytes;
    final s = latin1.decode(scan, allowInvalid: true);
    if (s.contains('mimetypeapplication/epub+zip')) return 'epub';
    if (s.contains('application/vnd.oasis.opendocument.spreadsheet')) {
      return 'ods';
    }
    if (s.contains('application/vnd.oasis.opendocument.presentation')) {
      return 'odp';
    }
    if (s.contains('application/vnd.oasis.opendocument.text')) return 'odt';
    final word = s.contains('word/'),
        xl = s.contains('xl/'),
        ppt = s.contains('ppt/');
    if (xl && !word && !ppt) return 'xlsx';
    if (ppt && !word && !xl) return 'pptx';
    if (word && !xl && !ppt) return 'docx';
    if (s.contains('spreadsheetml')) return 'xlsx';
    if (s.contains('presentationml')) return 'pptx';
    if (s.contains('wordprocessingml')) return 'docx';
    if (const {
      'xlsx',
      'pptx',
      'docx',
      'epub',
      'odt',
      'ods',
      'odp',
    }.contains(hint)) {
      return hint;
    }
    return null;
  }

  static String? _cfbKind(Uint8List bytes, String? hint) {
    try {
      final names =
          CfbFile.parse(bytes).streamNames.map((n) => n.toLowerCase()).toSet();
      if (names.contains('workbook') || names.contains('book')) return 'xls';
      if (names.contains('powerpoint document')) return 'ppt';
      if (names.contains('worddocument')) return 'doc';
      // Password-protected OOXML: an "EncryptedPackage" inside a CFB file.
      if (names.contains('encryptedpackage')) {
        return const {'xlsx', 'pptx', 'docx'}.contains(hint) ? hint : 'xlsx';
      }
    } catch (_) {}
    return const {'xls', 'ppt', 'doc'}.contains(hint) ? hint : null;
  }
}
