// Crop for scanned pages (the camera fallback has no ML Kit crop UI).
import 'dart:io';
import 'dart:typed_data';

import 'package:docu_ai/app/modules/scanner/crop_view.dart';
import 'package:docu_ai/app/modules/scanner/scan_editor_controller.dart';
import 'package:docu_ai/app/services/document_scanner_service.dart';
import 'package:docu_ai/app/services/permission_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('docuai_crop');
    Get.put(PermissionService());
  });

  tearDown(() {
    Get.reset();
    dir.deleteSync(recursive: true);
  });

  /// A 200×100 JPEG: left half black, right half white.
  String twoTone() {
    final im = img.Image(width: 200, height: 100);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(
      im,
      x1: 0,
      y1: 0,
      x2: 99,
      y2: 99,
      color: img.ColorRgb8(0, 0, 0),
    );
    return (File('${dir.path}/page.jpg')
      ..writeAsBytesSync(img.encodeJpg(im, quality: 95))).path;
  }

  test('process crops in rotated image coordinates', () async {
    final scanner = DocumentScannerService();
    final path = twoTone();

    final left =
        img.decodeJpg(
          await scanner.process(path, crop: const Rect.fromLTRB(0, 0, 0.5, 1)),
        )!;
    expect([left.width, left.height], [100, 100]);
    expect(left.getPixel(50, 50).r, lessThan(40)); // black half kept

    // A quarter turn makes the image 100×200; its top half is the old
    // left (black) half.
    final turned =
        img.decodeJpg(
          await scanner.process(
            path,
            rotateQuarterTurns: 1,
            crop: const Rect.fromLTRB(0, 0.5, 1, 1),
          ),
        )!;
    expect([turned.width, turned.height], [100, 100]);
    expect(turned.getPixel(50, 50).r, greaterThan(215)); // white half kept

    final whole = img.decodeJpg(await scanner.process(path))!;
    expect([whole.width, whole.height], [200, 100]);
  });

  test('rotating keeps the same area selected', () {
    const r = Rect.fromLTRB(0.1, 0.2, 0.5, 0.6);
    final once = ScanEditorController.rotateCropClockwise(r);
    expect(once, const Rect.fromLTRB(0.4, 0.1, 0.8, 0.5));
    var full = r;
    for (var i = 0; i < 4; i++) {
      full = ScanEditorController.rotateCropClockwise(full);
    }
    expect(full.left, closeTo(r.left, 1e-9));
    expect(full.top, closeTo(r.top, 1e-9));
    expect(full.right, closeTo(r.right, 1e-9));
    expect(full.bottom, closeTo(r.bottom, 1e-9));
  });

  testWidgets('dragging a corner and Apply returns the kept area', (t) async {
    t.view.physicalSize = const Size(400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final png = img.encodePng(img.Image(width: 200, height: 200));
    Rect? result;
    await t.pumpWidget(
      GetMaterialApp(
        home: Builder(
          builder:
              (c) => TextButton(
                onPressed: () async {
                  result = await Get.to<Rect>(
                    () => CropView(
                      image: Uint8List.fromList(png),
                      initial: DocumentScannerService.fullCrop,
                    ),
                  );
                },
                child: const Text('crop'),
              ),
        ),
      ),
    );
    await t.tap(find.text('crop'));
    // Decoding the preview needs real async time; the spinner animates
    // until then, so pump in steps instead of pumpAndSettle.
    for (var i = 0; i < 50 && find.byType(RawImage).evaluate().isEmpty; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
    expect(find.byType(RawImage), findsOneWidget);
    final image = t.getRect(find.byType(RawImage));
    expect(
      t.widget<TextButton>(find.widgetWithText(TextButton, 'Reset')).onPressed,
      isNull,
    );

    // Bottom-right corner to the middle of the image.
    final gesture = await t.startGesture(
      image.bottomRight - const Offset(2, 2),
    );
    await gesture.moveBy(const Offset(-20, -20));
    await gesture.moveBy(Offset(-image.width / 2 + 20, -image.height / 2 + 20));
    await gesture.up();
    await t.pump();
    expect(
      t.widget<TextButton>(find.widgetWithText(TextButton, 'Reset')).onPressed,
      isNotNull,
    );

    await t.tap(find.text('Apply'));
    await t.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.left, 0);
    expect(result!.top, 0);
    expect(result!.right, closeTo(0.5, 0.03));
    expect(result!.bottom, closeTo(0.5, 0.03));
  });
}
