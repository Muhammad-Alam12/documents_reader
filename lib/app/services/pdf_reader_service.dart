import 'dart:io';
import 'dart:math' as math;
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'ads_service.dart';
import 'pdf_repair.dart';
import 'storage_service.dart';

/// One entry of a PDF's outline (table of contents). [page] is 1-based, or
/// null when the entry has no resolvable destination.
class OutlineEntry {
  final String title;
  final int depth;
  final int? page;
  const OutlineEntry(this.title, this.depth, this.page);
}

class PdfInfo {
  final int pageCount;
  final String title, author, subject, creator, producer, keywords;
  final DateTime? created, modified;
  final bool encrypted;
  PdfInfo({
    required this.pageCount,
    this.title = '',
    this.author = '',
    this.subject = '',
    this.creator = '',
    this.producer = '',
    this.keywords = '',
    this.created,
    this.modified,
    this.encrypted = false,
  });
}

/// Opens a PDF, rebuilding a damaged cross-reference (common in
/// compressed PDFs) when the plain parse fails. Runs inside isolates.
PdfDocument openPdfDocument(List<int> bytes, {String? password}) {
  try {
    return PdfDocument(inputBytes: bytes, password: password);
  } catch (e) {
    if ('$e'.toLowerCase().contains('password')) rethrow;
    final fixed = PdfRepair.rebuild(Uint8List.fromList(bytes));
    if (fixed == null) rethrow;
    return PdfDocument(inputBytes: fixed, password: password);
  }
}

/// Read-side PDF work: text extraction, metadata, rasterisation, thumbnails.
/// Heavy parsing runs in a background isolate so the UI never blocks.
class PdfReaderService extends GetxService {
  final _s = Get.find<StorageService>();

  /// True when [bytes] hold a PDF ("%PDF-" within the first KB). Used to
  /// make sure a save never overwrites a document with an empty result.
  static bool looksLikePdf(List<int> bytes) {
    if (bytes.length < 16) return false;
    const sig = [0x25, 0x50, 0x44, 0x46, 0x2D]; // %PDF-
    final end = math.min(1024, bytes.length - sig.length);
    for (var i = 0; i <= end; i++) {
      var hit = true;
      for (var k = 0; k < sig.length; k++) {
        if (bytes[i + k] != sig[k]) {
          hit = false;
          break;
        }
      }
      if (hit) return true;
    }
    return false;
  }

  Future<List<String>> extractPages(String path, {String? password}) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      final doc = openPdfDocument(bytes, password: password);
      try {
        final ex = PdfTextExtractor(doc);
        return [
          for (var i = 0; i < doc.pages.count; i++)
            ex.extractText(startPageIndex: i, endPageIndex: i),
        ];
      } finally {
        doc.dispose();
      }
    });
  }

  Future<PdfInfo> info(String path, {String? password}) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      final doc = openPdfDocument(bytes, password: password);
      try {
        final i = doc.documentInformation;
        DateTime? safe(DateTime Function() f) {
          try {
            return f();
          } catch (_) {
            return null;
          }
        }

        return PdfInfo(
          pageCount: doc.pages.count,
          title: i.title,
          author: i.author,
          subject: i.subject,
          creator: i.creator,
          producer: i.producer,
          keywords: i.keywords,
          created: safe(() => i.creationDate),
          modified: safe(() => i.modificationDate),
          encrypted: password != null && password.isNotEmpty,
        );
      } finally {
        doc.dispose();
      }
    });
  }

  /// The document outline, flattened depth-first. Parsed off the UI thread.
  Future<List<OutlineEntry>> outline(String path, {String? password}) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      final doc = openPdfDocument(bytes, password: password);
      try {
        final out = <OutlineEntry>[];
        int? pageOf(PdfBookmark b) {
          final dest = b.destination ?? b.namedDestination?.destination;
          final pg = dest?.page;
          if (pg == null) return null;
          final i = doc.pages.indexOf(pg);
          return i < 0 ? null : i + 1;
        }

        void walk(PdfBookmarkBase base, int depth) {
          for (var i = 0; i < base.count && out.length < 2000; i++) {
            final b = base[i];
            out.add(OutlineEntry(b.title.trim(), depth, pageOf(b)));
            if (depth < 6) walk(b, depth + 1);
          }
        }

        walk(doc.bookmarks, 0);
        return out;
      } finally {
        doc.dispose();
      }
    });
  }

  /// Checks that the PDF parses; when it doesn't (and isn't simply
  /// password protected) returns repaired bytes that do, or null.
  /// Result: (opens as is, repaired bytes or null, needs password).
  Future<(bool, Uint8List?, bool)> diagnose(Uint8List bytes) => Isolate.run(() {
    try {
      PdfDocument(inputBytes: bytes).dispose();
      return (true, null, false);
    } catch (e) {
      if ('$e'.toLowerCase().contains('password')) {
        return (false, null, true);
      }
    }
    final fixed = PdfRepair.rebuild(bytes);
    if (fixed == null) return (false, null, false);
    try {
      PdfDocument(inputBytes: fixed).dispose();
      return (false, fixed, false);
    } catch (_) {
      return (false, null, false);
    }
  });

  /// True when the PDF needs a password to open.
  Future<bool> needsPassword(String path) async {
    final bytes = await File(path).readAsBytes();
    return Isolate.run(() {
      try {
        PdfDocument(inputBytes: bytes).dispose();
        return false;
      } catch (e) {
        return e.toString().toLowerCase().contains('password');
      }
    });
  }

  /// Renders pages to PNG bytes. [pages] are 0-based.
  Stream<Uint8List> rasterPng(
    Uint8List bytes, {
    List<int>? pages,
    double dpi = 150,
  }) async* {
    // A page that never arrives (renderer crash, missing plugin) must not
    // leave a spinner or a "Rendering…" dialog up forever.
    final stream = Printing.raster(
      bytes,
      pages: pages,
      dpi: dpi,
    ).timeout(const Duration(seconds: 60));
    await for (final r in stream) {
      yield await r.toPng();
    }
  }

  /// Cached low-res thumbnail for a page (0-based).
  Future<File?> thumbnail(String docId, String path, int page) async {
    final f = File(p.join(_s.thumbCache.path, '${docId}_$page.png'));
    if (await f.exists()) return f;
    try {
      final bytes = await File(path).readAsBytes();
      await for (final png in rasterPng(
        bytes,
        pages: [page],
        dpi: 40,
      ).timeout(const Duration(seconds: 20))) {
        await f.writeAsBytes(png);
        return f;
      }
    } on Exception catch (e) {
      // No thumbnail is shown for this page; the reader still works.
      debugPrint('Thumbnail $page of $docId failed: $e');
    }
    return null;
  }

  Future<void> clearThumbs(String docId) async {
    await for (final e in _s.thumbCache.list()) {
      if (p.basename(e.path).startsWith('${docId}_')) await e.delete();
    }
  }

  Future<void> printPdf(String path, String name) async {
    final bytes = await File(path).readAsBytes();
    // The print dialog leaves the app: no app-open ad on return.
    await AdsService.external(
      () => Printing.layoutPdf(onLayout: (_) async => bytes, name: name),
    );
  }
}
