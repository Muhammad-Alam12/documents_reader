import 'dart:convert';

import '../office/xlsx_writer.dart';

/// One line of a bill.
class BillItem {
  String description;
  double? qty;
  double? unitPrice;
  double? amount;
  BillItem({this.description = '', this.qty, this.unitPrice, this.amount});

  /// The amount, or qty x unit price when the bill leaves it out.
  double? get effectiveAmount =>
      amount ??
      (qty != null && unitPrice != null
          ? double.parse((qty! * unitPrice!).toStringAsFixed(2))
          : null);

  bool get isEmpty =>
      description.trim().isEmpty &&
      qty == null &&
      unitPrice == null &&
      amount == null;

  Map<String, dynamic> toJson() => {
    'description': description,
    'qty': qty,
    'unit_price': unitPrice,
    'amount': amount,
  };
}

/// A bill / receipt / invoice as read from a photo. Every field is
/// optional: what the AI (or the OCR fallback) could not read stays empty.
class BillData {
  String shop;
  String date;
  String billNo;
  String currency;
  List<BillItem> items;
  double? subtotal;
  double? tax;
  double? discount;
  double? total;

  /// True when the AI did not structure the bill and the rows are the raw
  /// recognised lines.
  bool rawLines;

  BillData({
    this.shop = '',
    this.date = '',
    this.billNo = '',
    this.currency = '',
    List<BillItem>? items,
    this.subtotal,
    this.tax,
    this.discount,
    this.total,
    this.rawLines = false,
  }) : items = items ?? [];

  double get itemsTotal =>
      items.fold(0.0, (a, i) => a + (i.effectiveAmount ?? 0));

  Map<String, dynamic> toJson() => {
    'shop_name': shop,
    'date': date,
    'bill_no': billNo,
    'currency': currency,
    'items': items.map((i) => i.toJson()).toList(),
    'subtotal': subtotal,
    'tax': tax,
    'discount': discount,
    'total': total,
  };

  // ------------------------------------------------------------ parsing
  /// The JSON shape the AI is asked for (also used by tests).
  static const jsonShape = '''
{
  "shop_name": "string",
  "date": "string as printed, or YYYY-MM-DD",
  "bill_no": "string",
  "currency": "ISO code or symbol, e.g. PKR, USD, Rs",
  "items": [
    {"description": "string", "qty": number|null, "unit_price": number|null, "amount": number|null}
  ],
  "subtotal": number|null,
  "tax": number|null,
  "discount": number|null,
  "total": number|null
}''';

  /// Builds a bill from the AI's answer. Tolerates code fences, text around
  /// the JSON, numbers written as strings ("1,250.00", "Rs 500"), other key
  /// spellings and missing fields. Throws [FormatException] only when no
  /// JSON object can be found at all.
  factory BillData.fromAiText(String raw) {
    var s = raw.trim();
    s = s.replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceAll('```', '');
    final start = s.indexOf('{');
    final end = s.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw const FormatException('No JSON object in the answer');
    }
    final Object? j;
    try {
      j = jsonDecode(s.substring(start, end + 1));
    } on FormatException {
      throw const FormatException('The answer is not valid JSON');
    }
    if (j is! Map) throw const FormatException('The answer is not an object');
    return BillData.fromJson(Map<String, dynamic>.from(j));
  }

  factory BillData.fromJson(Map<String, dynamic> j) {
    Object? pick(List<String> keys) {
      for (final k in keys) {
        for (final e in j.entries) {
          if (_norm(e.key) == _norm(k) && e.value != null) return e.value;
        }
      }
      return null;
    }

    final rawItems = pick(['items', 'line_items', 'lines', 'products']);
    final items = <BillItem>[];
    if (rawItems is List) {
      for (final it in rawItems) {
        if (it is Map) {
          final m = Map<String, dynamic>.from(it);
          Object? f(List<String> keys) {
            for (final k in keys) {
              for (final e in m.entries) {
                if (_norm(e.key) == _norm(k) && e.value != null) return e.value;
              }
            }
            return null;
          }

          final item = BillItem(
            description: _str(f(['description', 'name', 'item', 'product'])),
            qty: num_(f(['qty', 'quantity', 'count'])),
            unitPrice: num_(f(['unit_price', 'price', 'rate', 'unit'])),
            amount: num_(f(['amount', 'total', 'line_total', 'value'])),
          );
          if (!item.isEmpty) items.add(item);
        } else if (it is String && it.trim().isNotEmpty) {
          items.add(BillItem(description: it.trim()));
        }
      }
    }
    return BillData(
      shop: _str(pick(['shop_name', 'shop', 'store', 'merchant', 'vendor'])),
      date: _str(pick(['date', 'bill_date', 'invoice_date'])),
      billNo: _str(
        pick([
          'bill_no',
          'invoice_no',
          'bill_number',
          'invoice_number',
          'receipt_no',
        ]),
      ),
      currency: _str(pick(['currency', 'currency_code'])),
      items: items,
      subtotal: num_(pick(['subtotal', 'sub_total'])),
      tax: num_(pick(['tax', 'tax_total', 'gst', 'vat', 'sales_tax'])),
      discount: num_(pick(['discount', 'discount_total'])),
      total: num_(pick(['total', 'grand_total', 'total_amount', 'amount_due'])),
    );
  }

  static String _norm(String k) =>
      k.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String _str(Object? v) {
    if (v == null) return '';
    final s = '$v'.trim();
    return s == 'null' ? '' : s;
  }

  /// A number from a number or from text like "1,250.00", "Rs. 500", "-20".
  static double? num_(Object? v) {
    if (v == null) return null;
    if (v is num) return v.isFinite ? v.toDouble() : null;
    var s = '$v'.trim();
    if (s.isEmpty || s == 'null') return null;
    final neg = s.startsWith('-') || (s.startsWith('(') && s.endsWith(')'));
    final m = RegExp(r'\d[\d,]*(\.\d+)?|\.\d+').firstMatch(s);
    if (m == null) return null;
    s = m.group(0)!.replaceAll(',', '');
    final n = double.tryParse(s);
    if (n == null) return null;
    return neg ? -n : n;
  }

  /// Fallback when the AI is not available or its answer is unusable: each
  /// recognised line becomes a row; a number at the end of a line becomes
  /// its amount.
  factory BillData.fromOcrLines(String text) {
    final items = <BillItem>[];
    final amountAtEnd = RegExp(r'^(.*?)[\s:]*(-?\d[\d,]*(?:\.\d{1,2})?)\s*$');
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final m = amountAtEnd.firstMatch(line);
      if (m != null && m.group(1)!.trim().isNotEmpty) {
        items.add(
          BillItem(description: m.group(1)!.trim(), amount: num_(m.group(2))),
        );
      } else {
        items.add(BillItem(description: line));
      }
    }
    return BillData(items: items, rawLines: true);
  }

  // ------------------------------------------------------------ export
  /// The bill as one worksheet: details on top, a bold header row, one row
  /// per item (numbers as numbers) and the totals, with a SUM formula over
  /// the item amounts.
  XSheet toSheet({String name = 'Bill'}) {
    final rows = <List<XCell?>>[];
    void info(String label, String value) {
      if (value.trim().isEmpty) return;
      rows.add([XCell.text(label, bold: true), XCell.text(value)]);
    }

    info('Shop', shop);
    info('Date', date);
    info('Bill / Invoice no.', billNo);
    info('Currency', currency);
    if (rawLines) {
      rows.add([
        const XCell.text('Note', bold: true),
        const XCell.text(
          'AI could not read the bill layout; these are the recognised lines. Edit as needed.',
        ),
      ]);
    }
    if (rows.isNotEmpty) rows.add([]);
    final headerRow = rows.length; // 0-based
    rows.add(const [
      XCell.text('Description', bold: true),
      XCell.text('Qty', bold: true),
      XCell.text('Unit price', bold: true),
      XCell.text('Amount', bold: true),
    ]);
    for (final it in items) {
      final amt = it.effectiveAmount;
      rows.add([
        it.description.isEmpty ? null : XCell.text(it.description),
        it.qty == null ? null : XCell.number(it.qty!),
        it.unitPrice == null ? null : XCell.number(it.unitPrice!, money: true),
        amt == null ? null : XCell.number(amt, money: true),
      ]);
    }
    final firstItem = headerRow + 2; // 1-based Excel row of the first item
    final lastItem = headerRow + 1 + items.length;
    rows.add([]);
    final sumRow = rows.length + 1; // 1-based row of "Items total"
    rows.add([
      null,
      null,
      const XCell.text('Items total', bold: true),
      items.isEmpty
          ? const XCell.number(0, money: true)
          : XCell.formula(
            'SUM(D$firstItem:D$lastItem)',
            number: _round(itemsTotal),
            money: true,
          ),
    ]);
    void total(String label, double? v, {bool bold = false}) {
      if (v == null) return;
      rows.add([
        null,
        null,
        XCell.text(label, bold: true),
        XCell.number(v, money: true, bold: bold),
      ]);
    }

    total('Subtotal', subtotal);
    total('Tax', tax);
    total('Discount', discount);
    if (total_ != null) {
      total('Total', total_, bold: true);
    } else {
      // No printed total: items total + tax - discount, as a formula.
      final t = _round(itemsTotal + (tax ?? 0) - (discount ?? 0));
      final parts = ['D$sumRow'];
      var r = sumRow + (subtotal != null ? 1 : 0);
      if (tax != null) {
        r++;
        parts.add('+D$r');
      }
      if (discount != null) {
        r++;
        parts.add('-D$r');
      }
      rows.add([
        null,
        null,
        const XCell.text('Total', bold: true),
        XCell.formula(parts.join(), number: t, money: true, bold: true),
      ]);
    }
    return XSheet(name, rows, colWidths: const {0: 40, 1: 8, 2: 14, 3: 14});
  }

  double? get total_ => total;

  static double _round(double v) => double.parse(v.toStringAsFixed(2));

  /// A short file name: "Bill - Shop - 2026-11-27".
  String fileBaseName() {
    final parts = ['Bill'];
    if (shop.trim().isNotEmpty) parts.add(shop.trim());
    if (date.trim().isNotEmpty) parts.add(date.trim());
    var n = parts.join(' - ').replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ');
    n = n.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (n.length > 60) n = n.substring(0, 60).trim();
    return n;
  }
}
