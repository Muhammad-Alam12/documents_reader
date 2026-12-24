import 'dart:typed_data';
import 'package:docu_ai/app/services/convert/layout_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('transparent page pixels are read as white paper', () {
    final im = img.Image(width: 20, height: 20, numChannels: 4); // all 0,0,0,0
    final (t, w, h) = LayoutModel.preprocess(Uint8List.fromList(img.encodePng(im)));
    expect((w, h), (20, 20));
    expect(t[0], closeTo((1 - 0.485) / 0.229, 1e-3)); // white, not black
  });
}
