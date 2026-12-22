import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/config/env.dart';

/// Result of a server conversion.
class RemoteDocx {
  final Uint8List bytes;
  final int pages;
  final int ocrPages;
  const RemoteDocx(this.bytes, {this.pages = 0, this.ocrPages = 0});
}

/// PDF -> Word on the DocuAI converter server (server/app.py):
/// pdf2docx for digital pages, PaddleOCR PP-StructureV3 for scanned pages.
/// Returns null when the server is not configured, unreachable, or fails,
/// so the caller falls back to the on-device converter.
class RemotePdfWord {
  RemotePdfWord._();

  static Future<RemoteDocx?> convert(
    Uint8List pdf,
    String fileName, {
    Duration timeout = const Duration(minutes: 4),
    http.Client? client,
  }) async {
    if (!Env.isConverterConfigured) return null;
    final base = Env.converterUrl.endsWith('/')
        ? Env.converterUrl.substring(0, Env.converterUrl.length - 1)
        : Env.converterUrl;
    final c = client ?? http.Client();
    try {
      final req = http.MultipartRequest(
        'POST',
        Uri.parse('$base/convert/pdf-to-docx'),
      );
      if (Env.converterKey.isNotEmpty) {
        req.headers['X-API-Key'] = Env.converterKey;
      }
      req.files.add(
        http.MultipartFile.fromBytes('file', pdf, filename: fileName),
      );
      final res = await http.Response.fromStream(
        await c.send(req).timeout(timeout),
      ).timeout(timeout);
      if (res.statusCode != 200) return null;
      final b = res.bodyBytes;
      // A .docx is a zip: starts with "PK".
      if (b.length < 4 || b[0] != 0x50 || b[1] != 0x4B) return null;
      return RemoteDocx(
        b,
        pages: int.tryParse(res.headers['x-pages'] ?? '') ?? 0,
        ocrPages: int.tryParse(res.headers['x-ocr-pages'] ?? '') ?? 0,
      );
    } catch (_) {
      return null;
    } finally {
      if (client == null) c.close();
    }
  }
}
