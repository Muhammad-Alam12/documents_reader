// v1.0.18: on-device AI layout model (PP-DocLayout-S via ONNX Runtime) for
// PDF -> Word. The model itself runs through a platform plugin, so these
// tests check the Dart side: the input tensor, decoding of the model's
// rows, and how the layout's zones drive reading order, tables and
// headings in PdfLayout.layoutPage.
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:docu_ai/app/services/convert/layout_model.dart';
import 'package:docu_ai/app/services/convert/pdf_layout.dart';
import 'package:docu_ai/app/services/office/docx_layout_writer.dart';
import 'package:flutter/painting.dart' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// One line of words starting at [x], baseline box at [y].
List<PWord> line(
  String text,
  double x,
  double y, {
  double size = 11,
  bool bold = false,
}) {
  final out = <PWord>[];
  var cx = x;
  for (final t in text.split(' ')) {
    final w = t.length * size * 0.5;
    out.add(
      PWord(t, Rect.fromLTWH(cx, y, w, size * 1.15), size: size, bold: bold),
    );
    cx += w + size * 0.28;
  }
  return out;
}

String textOf(LBlock b) => b is LPara
    ? b.runs.map((r) => r.text).join().replaceAll('\n', ' ')
    : b is LTable
    ? b.rows.map((r) => r.map((c) => c.map((x) => x.text).join()).join('|')).join('/')
    : '';

void main() {
  test('bundled model is the verified PP-DocLayout-S export', () {
    final f = File('assets/models/pp_doclayout_s.onnx');
    expect(f.lengthSync(), 4917852);
    expect(
      sha256.convert(f.readAsBytesSync()).toString(),
      '33688dbee1c23e34b81777e97cb428eb40f24b242c02b5f623484959e830aec8',
    );
  });

  test('preprocess: 480x480 CHW tensor, ImageNet normalised', () {
    final im = img.Image(width: 300, height: 400);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(im, x1: 0, y1: 0, x2: 149, y2: 399, color: img.ColorRgb8(0, 0, 0));
    final (t, w, h) = LayoutModel.preprocess(Uint8List.fromList(img.encodePng(im)));
    expect((w, h), (300, 400));
    expect(t.length, 3 * 480 * 480);
    // Left half black, right half white.
    expect(t[240 * 480 + 10], closeTo((0 - 0.485) / 0.229, 1e-4));
    expect(t[240 * 480 + 470], closeTo((1 - 0.485) / 0.229, 1e-4));
    expect(t[480 * 480 + 240 * 480 + 470], closeTo((1 - 0.456) / 0.224, 1e-4));
    expect(t[2 * 480 * 480 + 240 * 480 + 470], closeTo((1 - 0.406) / 0.225, 1e-4));
    final dump = Platform.environment['DOCUAI_DUMP_TENSOR'];
    if (dump != null) {
      File(dump).writeAsBytesSync(t.buffer.asUint8List());
    }
  });

  test('decode: pixels -> points, low scores and bad classes dropped', () {
    // Real rows the model gave for test/fixtures/v1014/styled.pdf at
    // 110 dpi (910x1287 px), checked with ONNX Runtime.
    final rows = <double>[
      8, 0.78, 107, 439, 718, 541, // table
      0, 0.64, 106, 171, 212, 190, // paragraph_title
      2, 0.35, 114, 322, 245, 386, // text below minScore
      99, 0.9, 0, 0, 10, 10, // unknown class
    ];
    final boxes = LayoutModel.decode(
      rows,
      4,
      imageWidth: 910,
      imageHeight: 1287,
      pageWidth: 595.44,
      pageHeight: 842.04,
    );
    expect(boxes.map((b) => b.label), ['table', 'paragraph_title']);
    expect(boxes.first.r.left, closeTo(107 * 595.44 / 910, 0.01));
    expect(boxes.first.r.bottom, closeTo(541 * 842.04 / 1287, 0.01));
    expect(boxes.first.isTable, isTrue);
    expect(boxes.last.isTitle, isTrue);
  });

  test('reading order: two columns read column by column', () {
    final order = PdfLayout.readingOrder(
      const [
        Rect.fromLTRB(72, 60, 520, 90), // 0 full-width title
        Rect.fromLTRB(310, 100, 520, 300), // 1 right column
        Rect.fromLTRB(72, 100, 290, 200), // 2 left column, top
        Rect.fromLTRB(72, 210, 290, 300), // 3 left column, bottom
        Rect.fromLTRB(72, 320, 520, 360), // 4 full-width footer text
      ],
      textLeft: 72,
      textRight: 520,
    );
    expect(order, [0, 2, 3, 1, 4]);
  });

  // A two-column page: without the model the line-by-line rows mix the
  // columns; with the model each column is its own run of paragraphs.
  final words = <PWord>[
    ...line('Two Column Report', 72, 60, size: 20, bold: true),
    ...line('Left column first line of text here.', 72, 110),
    ...line('Left column second line continues.', 72, 125),
    ...line('Right column first line of text.', 310, 110),
    ...line('Right column second line goes on.', 310, 125),
  ];
  final page = PPage(595, 842, words);
  const layout = [
    LBox('doc_title', 0.9, Rect.fromLTRB(70, 58, 300, 85)),
    LBox('text', 0.8, Rect.fromLTRB(70, 105, 295, 145)),
    LBox('text', 0.8, Rect.fromLTRB(305, 105, 530, 145)),
  ];

  test('with layout: columns are not mixed and no fake table', () {
    final out = PdfLayout.layoutPage(page, bodySize: 11, layout: layout);
    expect(out.flatBlocks.whereType<LTable>(), isEmpty);
    // v1.0.20: the two columns stay side by side as Word columns.
    final cols = out.blocks.whereType<LColumns>().toList();
    expect(cols, hasLength(1));
    expect(cols.single.cols, hasLength(2));
    expect(cols.single.cols[0].map(textOf).join(' '), contains('Left column first'));
    expect(cols.single.cols[0].map(textOf).join(' '), isNot(contains('Right')));
    expect(cols.single.cols[1].map(textOf).join(' '), contains('Right column first'));
    final texts = out.flatBlocks.map(textOf).toList();
    expect(texts.first, contains('Two Column Report'));
    final left = texts.indexWhere((t) => t.contains('Left column first'));
    final right = texts.indexWhere((t) => t.contains('Right column first'));
    expect(left, greaterThan(0));
    expect(right, greaterThan(left));
    expect(texts[left], contains('Left column second'));
    expect(texts[left], isNot(contains('Right')));
    expect((out.blocks.first as LPara).heading, greaterThan(0));
  });

  test('without layout the old rules still convert the page', () {
    final out = PdfLayout.layoutPage(page, bodySize: 11);
    expect(out.blocks, isNotEmpty);
  });

  test('table zone: rows become a Word table, header row included', () {
    final ws = <PWord>[
      ...line('Results', 72, 60, bold: true),
      ...line('Name', 72, 100), ...line('Score', 250, 100), ...line('Grade', 400, 100),
      ...line('Ali', 72, 118), ...line('91', 250, 118), ...line('A', 400, 118),
      ...line('Sara', 72, 136), ...line('84', 250, 136), ...line('B', 400, 136),
    ];
    final out = PdfLayout.layoutPage(
      PPage(595, 842, ws),
      bodySize: 11,
      layout: const [
        LBox('paragraph_title', 0.8, Rect.fromLTRB(70, 58, 140, 75)),
        LBox('table', 0.9, Rect.fromLTRB(70, 96, 460, 152)),
      ],
    );
    final tables = out.blocks.whereType<LTable>().toList();
    expect(tables, hasLength(1));
    expect(tables.single.rows, hasLength(3));
    expect(textOf(tables.single), 'Name|Score|Grade/Ali|91|A/Sara|84|B');
    // Body-size bold title marked by the model: a real heading.
    final title = out.blocks.first as LPara;
    expect(textOf(title), 'Results');
    expect(title.heading, greaterThan(0));
  });

  test('outside a table zone, two-cell rows stay text', () {
    final ws = <PWord>[
      ...line('Date:', 72, 100), ...line('12 May 2026', 300, 100),
      ...line('Ref:', 72, 118), ...line('A-120', 300, 118),
    ];
    final out = PdfLayout.layoutPage(
      PPage(595, 842, ws),
      bodySize: 11,
      layout: const [LBox('text', 0.8, Rect.fromLTRB(70, 96, 400, 135))],
    );
    expect(out.blocks.whereType<LTable>(), isEmpty);
  });

  test('model pictures replace the pixel guess in buildPage', () {
    final im = img.Image(width: 595, height: 842);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(im, x1: 100, y1: 300, x2: 300, y2: 450, color: img.ColorRgb8(30, 90, 200));
    final png = Uint8List.fromList(img.encodePng(im));
    final out = PdfLayout.buildPage(
      PageJob(
        PPage(595, 842, line('Caption under the chart.', 100, 470)),
        png,
        PdfWordMode.layout,
        bodySize: 11,
        layout: const [
          LBox('chart', 0.9, Rect.fromLTRB(100, 300, 300, 450)),
          LBox('figure_title', 0.8, Rect.fromLTRB(98, 466, 300, 486)),
        ],
      ),
    );
    expect(out.exact, isFalse);
    expect(out.images, hasLength(1));
    expect(out.images.single.x, closeTo(99, 1.5));
    expect(out.blocks.map(textOf).join(), contains('Caption under the chart.'));
  });
}
