import 'package:get/get.dart';

import '../data/models/document_model.dart';
import 'ai_consent_service.dart';
import 'ai_service.dart';
import 'bill/bill_model.dart';
import 'convert/convert_core.dart' show runInBackground;
import 'file_manager_service.dart';
import 'ocr_service.dart';
import 'office/xlsx_writer.dart';

/// What [BillScanService.structure] produced and how.
class BillResult {
  final BillData bill;

  /// True when the AI organised the bill; false = raw OCR lines.
  final bool byAi;

  /// Why the AI was not used or failed (shown to the user), or null.
  final String? note;
  const BillResult(this.bill, {required this.byAi, this.note});
}

/// "Scan bill to Excel": text recognition on the photo(s) (the existing
/// OcrService, on device or AI mode per Settings), then the Groq AI turns
/// the text into a structured bill (after the usual consent prompt), then
/// a real .xlsx saved into the library. When the AI is off, declined or
/// fails, the recognised lines become the rows instead.
class BillScanService extends GetxService {
  OcrService get _ocr => Get.find<OcrService>();
  AiService get _ai => Get.find<AiService>();
  FileManagerService get _files => Get.find<FileManagerService>();

  /// OCR consent (AI mode only). False when the user declines.
  Future<bool> readyToRead() => _ocr.ready();

  String get readingLabel => _ocr.busyLabel;

  /// Text of every photo, in order.
  Future<String> recognize(List<String> imagePaths) async {
    final parts = <String>[];
    for (final p in imagePaths) {
      final t = (await _ocr.recognizeFile(p)).trim();
      if (t.isNotEmpty) parts.add(t);
    }
    return parts.join('\n\n');
  }

  static const _system =
      'You turn the OCR text of a shop bill, receipt or invoice into JSON. '
      'Reply with one JSON object only, no other text. Use exactly the keys '
      'of the requested shape. Numbers are plain JSON numbers without '
      'currency symbols or thousands separators. Use null for anything not '
      'printed on the bill; never invent items or prices. Each purchased '
      'line is one item; do not list subtotal, tax, discount, total, '
      'payment or change lines as items. The OCR text may contain reading '
      'mistakes: fix obvious ones (O for 0, l for 1) in numbers.';

  /// Structures [ocrText] with the AI when it is set up and the user agrees;
  /// otherwise (or on any AI error) returns the raw lines as rows.
  Future<BillResult> structure(String ocrText, {bool askConsent = true}) async {
    if (ocrText.trim().isEmpty) {
      return BillResult(
        BillData(rawLines: true),
        byAi: false,
        note: 'No text was found in the photo.',
      );
    }
    if (!_ai.isConfigured) {
      return BillResult(
        BillData.fromOcrLines(ocrText),
        byAi: false,
        note: 'AI is not set up, so the recognised lines were used.',
      );
    }
    if (askConsent && !await Get.find<AiConsentService>().ensure()) {
      return BillResult(
        BillData.fromOcrLines(ocrText),
        byAi: false,
        note: 'Without AI, the recognised lines were used. Edit them below.',
      );
    }
    try {
      final text =
          ocrText.length > 12000 ? ocrText.substring(0, 12000) : ocrText;
      final out = await _ai.generate(
        system: _system,
        json: true,
        temperature: 0,
        maxOutputTokens: 4096,
        contents: [
          AiTurn(
            'user',
            'Bill text (from OCR):\n"""\n$text\n"""\n\n'
                'Return JSON with this shape:\n${BillData.jsonShape}',
          ),
        ],
      );
      final bill = BillData.fromAiText(out);
      if (bill.items.isEmpty && bill.total == null && bill.shop.isEmpty) {
        return BillResult(
          BillData.fromOcrLines(ocrText),
          byAi: false,
          note:
              'The AI found no bill items, so the recognised lines were used.',
        );
      }
      return BillResult(bill, byAi: true);
    } on AiException catch (e) {
      return BillResult(
        BillData.fromOcrLines(ocrText),
        byAi: false,
        note: '${e.message} The recognised lines were used instead.',
      );
    } catch (_) {
      return BillResult(
        BillData.fromOcrLines(ocrText),
        byAi: false,
        note:
            'The AI answer could not be read, so the recognised lines were used.',
      );
    }
  }

  /// Writes the bill as .xlsx bytes (off the UI thread).
  Future<List<int>> xlsxBytes(BillData bill) {
    return runInBackground(_buildXlsx, bill.toSheet());
  }

  /// Saves the bill as a new library document (appears in Documents and
  /// Home, survives restarts), or overwrites [existing] after an edit.
  Future<DocumentModel> save(BillData bill, {DocumentModel? existing}) async {
    final bytes = await xlsxBytes(bill);
    if (existing != null) {
      await _files.replaceBytes(existing, bytes);
      return existing;
    }
    return _files.addBytes(bytes, '${bill.fileBaseName()}.xlsx');
  }
}

List<int> _buildXlsx(XSheet sheet) => XlsxWriter.build([sheet]);
