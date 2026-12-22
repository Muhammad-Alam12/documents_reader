import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

import '../../core/config/ads_config.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../services/ads_service.dart';
import '../../services/bill/bill_model.dart';
import '../../services/bill_scan_service.dart';
import '../../services/convert/convert_core.dart' show runInBackground;
import '../../services/document_scanner_service.dart';
import '../../services/file_manager_service.dart';
import '../../services/office/sheet_model.dart';
import '../../services/office/spreadsheet_reader.dart';

enum BillStage { start, working, edit, done }

/// Text fields of one bill line.
class BillItemFields {
  final description = TextEditingController();
  final qty = TextEditingController();
  final unitPrice = TextEditingController();
  final amount = TextEditingController();

  BillItemFields([BillItem? i]) {
    if (i == null) return;
    description.text = i.description;
    qty.text = _n(i.qty);
    unitPrice.text = _n(i.unitPrice);
    amount.text = _n(i.amount ?? i.effectiveAmount);
  }

  BillItem toItem() => BillItem(
    description: description.text.trim(),
    qty: BillData.num_(qty.text),
    unitPrice: BillData.num_(unitPrice.text),
    amount: BillData.num_(amount.text),
  );

  void dispose() {
    description.dispose();
    qty.dispose();
    unitPrice.dispose();
    amount.dispose();
  }
}

String _n(double? v) {
  if (v == null) return '';
  return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

/// Scan bill to Excel: photo -> text (OCR) -> bill fields (AI, or the raw
/// lines) -> editable table -> .xlsx in the library -> preview, save to
/// device, share.
class BillController extends GetxController {
  final _svc = Get.find<BillScanService>();
  final _scanner = Get.find<DocumentScannerService>();
  final _files = Get.find<FileManagerService>();

  final stage = BillStage.start.obs;
  final status = ''.obs;
  final note = RxnString();
  final byAi = false.obs;

  final shop = TextEditingController();
  final date = TextEditingController();
  final billNo = TextEditingController();
  final currency = TextEditingController();
  final subtotal = TextEditingController();
  final tax = TextEditingController();
  final discount = TextEditingController();
  final total = TextEditingController();
  final items = <BillItemFields>[].obs;

  /// The saved workbook and its preview.
  final saved = Rxn<DocumentModel>();
  final preview = Rxn<Workbook>();
  bool _rawLines = false;

  bool _busy = false;

  @override
  void onClose() {
    for (final c in [
      shop,
      date,
      billNo,
      currency,
      subtotal,
      tax,
      discount,
      total,
    ]) {
      c.dispose();
    }
    for (final i in items) {
      i.dispose();
    }
    super.onClose();
  }

  Future<void> fromCamera() async {
    if (_busy) return;
    _busy = true;
    try {
      final paths = await _scanner.scan(pageLimit: 5);
      await _process(paths);
    } catch (e) {
      Ui.toast('Could not open the camera: $e', error: true);
    } finally {
      _busy = false;
    }
  }

  Future<void> fromGallery() async {
    if (_busy) return;
    _busy = true;
    try {
      final paths = await _scanner.pickFromGallery();
      await _process(paths);
    } catch (e) {
      Ui.toast('Could not open photos: $e', error: true);
    } finally {
      _busy = false;
    }
  }

  /// Starts with empty fields (no photo): type the bill in by hand.
  void enterManually() {
    _fill(BillData(items: [BillItem()]));
    note.value = null;
    byAi.value = false;
    stage.value = BillStage.edit;
  }

  Future<void> _process(List<String> paths) async {
    if (paths.isEmpty) return;
    if (!await _svc.readyToRead()) return;
    stage.value = BillStage.working;
    status.value = _svc.readingLabel;
    try {
      final text = await _svc.recognize(paths);
      if (isClosed) return;
      if (text.trim().isEmpty) {
        stage.value = BillStage.start;
        Ui.toast(
          'No text found in the photo. Try a sharper, well-lit photo.',
          error: true,
        );
        return;
      }
      status.value = 'Organising the bill into columns…';
      final r = await _svc.structure(text);
      if (isClosed) return;
      _fill(r.bill);
      byAi.value = r.byAi;
      note.value = r.note;
      stage.value = BillStage.edit;
    } catch (e) {
      if (isClosed) return;
      stage.value = BillStage.start;
      Ui.toast('Could not read the bill: $e', error: true);
    }
  }

  void _fill(BillData b) {
    shop.text = b.shop;
    date.text = b.date;
    billNo.text = b.billNo;
    currency.text = b.currency;
    subtotal.text = _n(b.subtotal);
    tax.text = _n(b.tax);
    discount.text = _n(b.discount);
    total.text = _n(b.total);
    for (final i in items) {
      i.dispose();
    }
    items.assignAll(b.items.map(BillItemFields.new));
    if (items.isEmpty) items.add(BillItemFields());
    _rawLines = b.rawLines;
  }

  void addItem() => items.add(BillItemFields());

  void removeItem(int i) {
    if (i < 0 || i >= items.length) return;
    final f = items.removeAt(i);
    // Dispose after the row has left the tree.
    WidgetsBinding.instance.addPostFrameCallback((_) => f.dispose());
  }

  BillData collect() => BillData(
    shop: shop.text.trim(),
    date: date.text.trim(),
    billNo: billNo.text.trim(),
    currency: currency.text.trim(),
    items: items.map((f) => f.toItem()).where((i) => !i.isEmpty).toList(),
    subtotal: BillData.num_(subtotal.text),
    tax: BillData.num_(tax.text),
    discount: BillData.num_(discount.text),
    total: BillData.num_(total.text),
    rawLines: _rawLines && !byAi.value,
  );

  Future<void> createExcel() async {
    final bill = collect();
    if (bill.items.isEmpty && bill.total == null) {
      Ui.toast('Add at least one item or a total', error: true);
      return;
    }
    final doc = await Ui.busy(
      () => _svc.save(bill, existing: saved.value),
      label: 'Creating Excel file…',
    );
    if (doc == null || isClosed) return;
    saved.value = doc;
    preview.value = await runInBackground(_readXlsx, doc.path);
    stage.value = BillStage.done;
    Ui.toast('Saved ${doc.name} to Documents', success: true);
    AdsService.maybe?.interstitialAfter(AdPlacement.interstitialExport);
  }

  void editAgain() => stage.value = BillStage.edit;

  void startOver() {
    saved.value = null;
    preview.value = null;
    note.value = null;
    stage.value = BillStage.start;
  }

  Future<void> open() async {
    final d = saved.value;
    if (d != null) await DocOpener.open(d);
  }

  Future<void> saveToDevice() async {
    final d = saved.value;
    if (d == null) return;
    try {
      if (await _files.saveToDevice(d.path)) {
        Ui.toast('Saved ${d.name}', success: true);
      }
    } catch (e) {
      Ui.toast('Could not save: $e', error: true);
    }
  }

  Future<void> share() async {
    final d = saved.value;
    if (d == null) return;
    try {
      await _files.share([d]);
    } catch (e) {
      Ui.toast('Could not share: $e', error: true);
    }
  }
}

Workbook _readXlsx(String path) =>
    SpreadsheetReader.read(File(path).readAsBytesSync(), 'xlsx');
