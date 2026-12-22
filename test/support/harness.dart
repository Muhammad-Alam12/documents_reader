// Shared test harness: platform fakes, a mock AI backend, real-file
// seeding, error collection and screenshots. Used by journeys_test.dart.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:docu_ai/app/core/initial_binding.dart';
import 'package:docu_ai/app/core/utils/ui_helpers.dart';
import 'package:docu_ai/app/services/ai_service.dart';
import 'package:docu_ai/app/services/translation_service.dart';
import 'package:docu_ai/main.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

// ---------------------------------------------------------------- fakes
class FakePP extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final String base;
  FakePP(this.base);
  @override
  Future<String?> getApplicationDocumentsPath() async => '$base/docs';
  @override
  Future<String?> getApplicationSupportPath() async => '$base/support';
  @override
  Future<String?> getTemporaryPath() async => '$base/tmp';
  @override
  Future<String?> getApplicationCachePath() async => '$base/cache';
}

/// Android-style picked file: no path, bytes via content:// stream.
final class ContentFile extends PlatformFile {
  final Uint8List bytes;
  @override
  final String name;
  ContentFile(this.name, this.bytes);
  @override
  Uri get uri => Uri.parse('content://com.android.providers/doc/$name');
  @override
  XFile get xFile => XFile.fromData(bytes, name: name);
  @override
  int? lengthSync() => bytes.length;
  @override
  Future<int?> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

/// A picked file the platform exposes as a real path (file_picker's cache
/// copy on most Android devices).
final class PathFile extends PlatformFile {
  final File file;
  PathFile(this.file);
  @override
  String get name => p.basename(file.path);
  @override
  Uri get uri => Uri.file(file.path);
  @override
  XFile get xFile => XFile(file.path);
  @override
  int? lengthSync() => file.lengthSync();
  @override
  Future<int?> length() => file.length();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() =>
      file.openRead().map(Uint8List.fromList);
}

class FakeFilePicker extends FilePickerPlatform
    with MockPlatformInterfaceMixin {
  List<PlatformFile> Function() next = () => [];
  int opened = 0;

  /// When set, the picker stays "open" until this completes.
  Future<void>? hold;
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    opened++;
    if (hold != null) await hold;
    return next();
  }
}

class FakeImagePicker extends ImagePickerPlatform
    with MockPlatformInterfaceMixin {
  List<String> images = [];
  int calls = 0;
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    calls++;
    return images.map(XFile.new).toList();
  }

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    calls++;
    return images.isEmpty ? null : XFile(images.first);
  }
}

class FakeShare extends SharePlatform with MockPlatformInterfaceMixin {
  final shared = <ShareParams>[];
  @override
  Future<ShareResult> share(ShareParams params) async {
    shared.add(params);
    return const ShareResult('ok', ShareResultStatus.success);
  }
}

// -------------------------------------------------------------- mock AI
/// 'ok' | 'socket' | '500' | '429' | 'garbage'
String aiMode = 'ok';
int aiCalls = 0;
final aiModels = <String>[];

const summaryJson = {
  'overview':
      'A short report about foxes and dogs, written to test DocuAI end to end.',
  'keyTakeaways': ['Foxes are quick (p. 1)', 'Dogs are lazy (p. 2)'],
  'importantPoints': ['The report has three pages'],
  'chapters': [
    {'title': 'Foxes', 'body': 'Quick and brown.'},
  ],
  'terms': [
    {'title': 'Fox', 'body': 'A small wild canine.'},
  ],
  'dates': ['1 March 2026'],
  'names': ['Ada Lovelace'],
  'actionItems': ['Feed the dog'],
  'conclusion': 'Foxes outrun dogs.',
};

/// Google's free translate endpoint in tests: 'down' (default: the app
/// falls back to the AI, as when Google is unreachable) or 'ok'.
String googleMode = 'down';
int googleCalls = 0;

http.Client mockAi() => MockClient((req) async {
  if (req.url.host == 'translate.googleapis.com') {
    googleCalls++;
    if (googleMode == 'ok') {
      final q = Uri.splitQueryString(req.body)['q'] ?? '';
      return http.Response(
        jsonEncode([
          [
            ['Bonjour le monde. Ceci est un test.', q, null, null, 10],
          ],
          null,
          'en',
        ]),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return http.Response('<html>Sorry...</html>', 503);
  }
  aiCalls++;
  final body =
      req.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(req.body) as Map<String, dynamic>;
  aiModels.add('${body['model']}');
  switch (aiMode) {
    case 'socket':
      throw const SocketException('Network is unreachable');
    case '500':
      return http.Response(
        '{"error":{"message":"Internal error","type":"internal_server_error"}}',
        500,
      );
    case '503':
      return http.Response(
        '{"error":{"message":"over capacity","type":"service_unavailable"}}',
        503,
      );
    case '429':
      return http.Response(
        '{"error":{"message":"Rate limit reached","type":"tokens","code":"rate_limit_exceeded"}}',
        429,
        headers: {'retry-after': '7'},
      );
    case 'garbage':
      return http.Response('<html>proxy error</html>', 200);
  }
  final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
  final system = messages
      .where((m) => m['role'] == 'system')
      .map((m) => m['content']);
  final String text;
  final prompt = '${messages.last['content']}';
  if (prompt.contains('Target language:')) {
    text =
        '${prompt.contains('detect automatically') ? 'Language: English\n' : ''}'
        'Bonjour le monde. Ceci est un test.';
  } else if (body['response_format'] != null &&
      '$system'.contains('"overview"')) {
    text = jsonEncode(summaryJson);
  } else if ('$system'.contains('shop bill')) {
    // v1.0.12 "Scan bill to Excel".
    text = jsonEncode({
      'shop_name': 'City Mart',
      'date': '2026-11-27',
      'bill_no': 'INV-42',
      'currency': 'PKR',
      'items': [
        {'description': 'Milk 1L', 'qty': 2, 'unit_price': 250, 'amount': 500},
        {'description': 'Bread', 'qty': 1, 'unit_price': 180, 'amount': null},
      ],
      'subtotal': 680,
      'tax': null,
      'discount': null,
      'total': 680,
    });
  } else if (prompt.contains('Transcribe all text')) {
    text = 'سلام دنیا';
  } else {
    text =
        'The document is about **foxes** (p. 1) and dogs (pp. 2–3). Ask me more.';
  }
  // Two server-sent events, like the real streaming endpoint.
  final cut = text.length ~/ 2;
  return sseResponse([text.substring(0, cut), text.substring(cut)]);
});

/// A 200 streaming chat-completions reply carrying [pieces] as consecutive
/// chunks (the last one with [finish]), then `data: [DONE]`.
http.Response sseResponse(List<String> pieces, {String finish = 'stop'}) {
  final events = [
    for (var i = 0; i < pieces.length; i++)
      sseEvent({
        'object': 'chat.completion.chunk',
        'choices': [
          {
            'index': 0,
            'delta': {'content': pieces[i]},
            'finish_reason': i == pieces.length - 1 ? finish : null,
          },
        ],
      }),
    'data: [DONE]\n\n',
  ];
  return http.Response.bytes(
    utf8.encode(events.join()),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

String sseEvent(Map<String, dynamic> json) =>
    'data: ${jsonEncode(json)}\r\n\r\n';

// ------------------------------------------------------- method channels
final openedExternally = <String>[];
final permissionRequests = <String>[];
int ocrCalls = 0;

final Uint8List _pagePng = makePng();

/// Stands in for Syncfusion's native page renderer (Android PdfRenderer) so
/// the reader can load; text, search, annotations stay Syncfusion's real Dart
/// code.
int _pdfPages(Uint8List bytes, String? password) {
  final d = sf.PdfDocument(inputBytes: bytes, password: password);
  final n = d.pages.count;
  d.dispose();
  return n;
}

final _pdfDocs = <String, int>{};
int rasterJobs = 0;
int printJobs = 0;

/// Answers Printing.raster like the native plugin: one RGBA page per request,
/// delivered through the plugin's own callback channel.
Future<void> _rasterReply(Map a) async {
  rasterJobs++;
  final job = a['job'];
  final doc = a['doc'] as Uint8List;
  final pages =
      (a['pages'] as List?)?.cast<int>() ??
      List.generate(_pdfPages(doc, null), (i) => i);
  const codec = StandardMethodCodec();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  Future<void> send(String method, Map<String, dynamic> args) =>
      m.handlePlatformMessage(
        'net.nfet.printing',
        codec.encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
  for (final _ in pages) {
    const w = 40, h = 56;
    await send('onPageRasterized', {
      'job': job,
      'width': w,
      'height': h,
      'image': Uint8List.fromList(List.filled(w * h * 4, 255)),
    });
  }
  await send('onPageRasterEnd', {'job': job});
}

void installChannelMocks() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(const MethodChannel('net.nfet.printing'), (
    c,
  ) async {
    switch (c.method) {
      case 'rasterPdf':
        Future(() => _rasterReply(c.arguments as Map));
        return null;
      case 'printPdf':
        printJobs++;
        // Simulate the system print dialog being cancelled.
        Future(
          () => m.handlePlatformMessage(
            'net.nfet.printing',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onCompleted', {
                'job': c.arguments['job'],
                'completed': false,
              }),
            ),
            (_) {},
          ),
        );
        return 1;
      case 'printingInfo':
        return {'canPrint': true, 'canShare': true, 'canRaster': true};
    }
    return null;
  });
  m.setMockMethodCallHandler(
    const MethodChannel('syncfusion_flutter_pdfviewer'),
    (c) async {
      final a = c.arguments;
      switch (c.method) {
        case 'initializePdfRenderer':
          final n = _pdfPages(a['documentBytes'], a['password']);
          _pdfDocs[a['documentID']] = n;
          return '$n';
        case 'loadPdfFromFile':
          final n = _pdfPages(File(a['path']).readAsBytesSync(), a['password']);
          _pdfDocs[a['documentID']] = n;
          return '$n';
        case 'getPagesHeight':
          return List<double>.filled(_pdfDocs[a] ?? 1, 842.0);
        case 'getPagesWidth':
          return List<double>.filled(_pdfDocs[a] ?? 1, 595.0);
        case 'getPage':
        case 'getTileImage':
          return _pagePng;
        case 'closeDocument':
          _pdfDocs.remove(a);
          return null;
      }
      return null;
    },
  );
  m.setMockMethodCallHandler(const MethodChannel('open_file'), (c) async {
    openedExternally.add('${c.arguments['file_path']}');
    return '{"type":0,"message":"done"}';
  });
  m.setMockMethodCallHandler(
    const MethodChannel('flutter.baseflow.com/permissions/methods'),
    (c) async {
      permissionRequests.add(c.method);
      if (c.method == 'checkPermissionStatus') return 1; // granted
      if (c.method == 'requestPermissions') {
        return {for (final p in (c.arguments as List)) p: 1};
      }
      return null;
    },
  );
  m.setMockMethodCallHandler(
    const MethodChannel('google_mlkit_text_recognizer'),
    (c) async {
      if (c.method == 'vision#startTextRecognizer') {
        ocrCalls++;
        Map<String, dynamic> rect(double t) => {
          'left': 10,
          'top': t,
          'right': 200,
          'bottom': t + 20,
        };
        Map<String, dynamic> line(String s, double t) => {
          'text': s,
          'rect': rect(t),
          'recognizedLanguages': <String>[],
          'points': <Map>[],
          'confidence': 0.9,
          'angle': 0.0,
          'elements': <Map>[],
        };
        return {
          'text': 'Invoice 42\nTotal 19.99',
          'blocks': [
            {
              'text': 'Invoice 42',
              'rect': rect(10),
              'recognizedLanguages': <String>[],
              'points': <Map>[],
              'lines': [line('Invoice 42', 10)],
            },
            {
              'text': 'Total 19.99',
              'rect': rect(60),
              'recognizedLanguages': <String>[],
              'points': <Map>[],
              'lines': [line('Total 19.99', 60)],
            },
          ],
        };
      }
      return null;
    },
  );
}

// ------------------------------------------------------------ seed data
Uint8List makePdf({int pages = 3}) {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
  for (var i = 1; i <= pages; i++) {
    doc.pages.add().graphics.drawString(
      'Page $i. The quick brown fox jumps over the lazy dog number $i.',
      font,
      bounds: const Rect.fromLTWH(20, 20, 500, 40),
    );
  }
  final bytes = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return bytes;
}

Uint8List makePng() {
  final im = img.Image(width: 120, height: 80);
  img.fill(im, color: img.ColorRgb8(240, 240, 255));
  img.fillRect(
    im,
    x1: 10,
    y1: 30,
    x2: 110,
    y2: 50,
    color: img.ColorRgb8(20, 20, 20),
  );
  return Uint8List.fromList(img.encodePng(im));
}

// ---------------------------------------------------------------- fonts
/// Material icon font (and Roboto) from the Flutter SDK running the tests.
String get fontDir =>
    '${Platform.environment['FLUTTER_ROOT'] ?? '/workspace/.buildtools/flutter'}'
    '/bin/cache/artifacts/material_fonts';
bool _fontsLoaded = false;
Future<void> loadFonts() async {
  if (_fontsLoaded) return;
  ByteData read(String path) =>
      ByteData.view(File(path).readAsBytesSync().buffer);
  // The app's interface font, bundled in assets (see pubspec.yaml).
  final jakarta = FontLoader('PlusJakartaSans');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    jakarta.addFont(
      Future.value(
        read('assets/fonts/plus_jakarta_sans/PlusJakartaSans-$w.ttf'),
      ),
    );
  }
  await jakarta.load();
  if (File('$fontDir/Roboto-Regular.ttf').existsSync()) {
    final roboto = FontLoader('Roboto');
    for (final w in ['Regular', 'Medium', 'Bold', 'Black', 'Light']) {
      roboto.addFont(Future.value(read('$fontDir/Roboto-$w.ttf')));
    }
    await roboto.load();
  }
  if (File('$fontDir/MaterialIcons-Regular.otf').existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(read('$fontDir/MaterialIcons-Regular.otf')));
    await icons.load();
  }
  _fontsLoaded = true;
}

// --------------------------------------------------------------- harness
class Harness {
  final WidgetTester t;
  final String label;
  final errors = <String>[];
  final log = <String>[];
  final String dir;
  final fp = FakeFilePicker();
  final ip = FakeImagePicker();
  final share = FakeShare();
  String? shotsDir;

  void Function(FlutterErrorDetails)? _prevOnError;
  final toasts = <String>[];

  /// Start on the splash/onboarding instead of Home.
  bool intro = false;

  Harness(this.t, this.label, {String? dir})
    : dir = dir ?? Directory.systemTemp.createTempSync('docuai_j').path,
      storageBox = 'docu_ai_${_runs++}';

  static int _runs = 0;

  /// This run's own GetStorage container. GetStorage keeps one in-memory box
  /// per container name for the whole process, so every harness gets a new
  /// name (and its own temp folder): tests in one file never share state.
  final String storageBox;

  Future<void> _initApp() =>
      InitialBinding.init(httpClient: mockAi(), storageBox: storageBox);

  /// Size in logical px; [scale] = text scale. Simulates a status bar (24dp)
  /// and gesture/nav bar (24dp) because Android 15+ enforces edge-to-edge.
  Future<void> boot({
    required Size size,
    double scale = 1.0,
    bool dark = false,
    bool fonts = false,
  }) async {
    const dpr = 2.0;
    t.view.physicalSize = size * dpr;
    t.view.devicePixelRatio = dpr;
    t.view.padding = const FakeViewPadding(top: 48, bottom: 48);
    t.view.viewPadding = const FakeViewPadding(top: 48, bottom: 48);
    t.platformDispatcher.textScaleFactorTestValue = scale;
    t.platformDispatcher.platformBrightnessTestValue =
        dark ? Brightness.dark : Brightness.light;
    _resetMocks();
    _prevOnError = FlutterError.onError;
    FlutterError.onError = (d) {
      // Keep the full report (which widget overflowed, where) for the log,
      // then hand it to the test framework as usual.
      print(
        'FLUTTER ERROR DETAIL @ ${Get.currentRoute}:\n${d.toString().split('\n').take(40).join('\n')}',
      );
      _prevOnError?.call(d);
    };
    Ui.onError = (e, s) {
      log.add('Ui.onError: $e');
      Ui.toast('Something went wrong: $e', error: true);
    };
    PathProviderPlatform.instance = FakePP(dir);
    FilePickerPlatform.instance = fp;
    ImagePickerPlatform.instance = ip;
    SharePlatform.instance = share;
    installChannelMocks();
    if (fonts) {
      await t.runAsync(loadFonts);
      // flutter_test draws elevation as a solid black outline by default;
      // screenshots should show real shadows.
      debugDisableShadows = false;
    }
    await t.runAsync(() => _initApp());
    Get.find<AiService>().sleep = (_) async {};
    Get.find<TranslationService>().google.sleep = (_) async {};
    await t.pumpWidget(RepaintBoundary(child: DocuAiApp(showIntro: intro)));
    await settle();
  }

  /// Module-level mock state starts clean for every run in the process.
  static void _resetMocks() {
    aiMode = 'ok';
    aiCalls = 0;
    googleMode = 'down';
    googleCalls = 0;
    aiModels.clear();
    openedExternally.clear();
    permissionRequests.clear();
    ocrCalls = 0;
    rasterJobs = 0;
    printJobs = 0;
    _pdfDocs.clear();
  }

  /// Restart: drop every controller/service and re-init from the same
  /// storage directory (GetStorage keeps its in-memory copy per process; the
  /// on-disk file is checked separately).
  Future<void> restart() async {
    await closeOverlays();
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(const SizedBox());
    await settle();
    Get.reset();
    await t.runAsync(() => _initApp());
    Get.find<AiService>().sleep = (_) async {};
    Get.find<TranslationService>().google.sleep = (_) async {};
    await t.pumpWidget(RepaintBoundary(child: DocuAiApp(showIntro: intro)));
    await settle();
  }

  Future<void> tearDown() async {
    await closeOverlays();
    await t.pump(const Duration(seconds: 4)); // let snackbars animate out
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(const SizedBox());
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    Get.reset();
    FlutterError.onError = _prevOnError;
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
    debugDisableShadows = true;
  }

  Future<void> closeOverlays() async {
    Get.closeAllSnackbars();
    await t.pump(const Duration(milliseconds: 300));
    // Pop dialogs, sheets and menus (anything that is not a page).
    for (var i = 0; i < 6; i++) {
      final nav = Get.key.currentState;
      Route? top;
      nav?.popUntil((r) {
        top = r;
        return true;
      });
      if (top is PopupRoute) {
        nav!.pop();
        await settle(3);
      } else {
        break;
      }
    }
    await t.pump(const Duration(milliseconds: 400));
  }

  /// Lets real I/O, isolates and timers make progress.
  Future<void> settle([int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 120));
    }
    for (final el in find.byType(GetSnackBar).evaluate()) {
      final m = (el.widget as GetSnackBar).message ?? '';
      if (toasts.isEmpty || toasts.last != m) {
        toasts.add(m);
        print('  toast: $m');
      }
    }
    final e = t.takeException();
    if (e != null) {
      final m = '$e'.split('\n').take(3).join(' | ');
      errors.add('[$label @ ${Get.currentRoute}] EXC $m');
      print('FRAMEWORK EXCEPTION @ ${Get.currentRoute}: $e');
    }
  }

  /// Finds [f]; when it is not built yet, scrolls the main vertical list of
  /// the top screen/sheet down (then back up) until it appears.
  Future<bool> reveal(Finder f) async {
    if (has(f)) return true;
    Finder scrollables() =>
        find
            .byWidgetPredicate(
              (w) => w is Scrollable && (w.axisDirection == AxisDirection.down),
            )
            .hitTestable();
    for (final dy in [-300.0, 300.0]) {
      for (var i = 0; i < 14; i++) {
        final sc = scrollables();
        if (!has(sc)) break; // still try horizontal strips below
        await t.dragFrom(t.getCenter(sc.last), Offset(0, dy));
        await t.pump(const Duration(milliseconds: 250));
        if (has(f)) return true;
      }
    }
    // Horizontal strips (filter chips, folders).
    final hs =
        find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
            )
            .hitTestable();
    for (final el in hs.evaluate().toList()) {
      final one = find.byElementPredicate((e) => e == el);
      for (final dx in [-250.0, 250.0]) {
        for (var i = 0; i < 6; i++) {
          await t.dragFrom(t.getCenter(one), Offset(dx, 0));
          await t.pump(const Duration(milliseconds: 250));
          if (has(f)) return true;
        }
      }
    }
    return has(f);
  }

  /// Pumps (with real time for I/O and isolates) until [cond] holds.
  Future<bool> waitFor(
    bool Function() cond, {
    String? what,
    int seconds = 15,
  }) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (DateTime.now().isBefore(end)) {
      if (cond()) {
        await settle(2);
        return true;
      }
      await settle(1);
    }
    if (what != null) fail('timed out waiting for $what');
    return false;
  }

  bool get idle => !Ui.isBusy;

  void fail(String msg) {
    errors.add('[$label @ ${Get.currentRoute}] $msg');
    print('STEP FAIL: $msg');
  }

  bool has(Finder f) => f.evaluate().isNotEmpty;
  bool hasText(String s) => has(find.text(s));
  Future<bool> seeText(String s) => reveal(find.text(s));
  Future<bool> seeTextContaining(String s) => reveal(find.textContaining(s));
  bool hasTextContaining(String s) => has(find.textContaining(s));

  Future<bool> tap(
    Finder f, {
    String? what,
    int rounds = 6,
    bool warnIfMissing = true,
  }) async {
    if (!has(f) && warnIfMissing) await reveal(f);
    if (!has(f)) {
      if (warnIfMissing) {
        fail('not found: ${what ?? f}');
        dumpTexts();
      }
      return false;
    }
    // A toast at the bottom would swallow taps on bottom buttons.
    if (has(find.byType(GetSnackBar))) {
      Get.closeAllSnackbars();
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }
    final target = f.first;
    if (!await bringIntoView(target)) {
      fail('not tappable (off-screen or covered): ${what ?? f}');
      dumpTexts();
      return false;
    }
    // reachable() has checked that this point lands on the target.
    await t.tapAt(t.getCenter(target));
    await settle(rounds);
    // Work behind a progress dialog finishes before the next step.
    await waitFor(
      () => idle,
      what: 'busy dialog after ${what ?? f}',
      seconds: 30,
    );
    return true;
  }

  /// Scrolls every enclosing [Scrollable] so [f] is on screen, then checks
  /// that a tap at its centre would reach it (not a toolbar, toast, sheet
  /// edge or another route on top). Returns false when it cannot.
  Future<bool> bringIntoView(Finder f) async {
    if (!has(f)) return false;
    if (reachable(f)) return true;
    // Top of the viewport first (what ensureVisible does), then centred,
    // then the bottom: pinned bars or a toast can cover either edge.
    for (final alignment in [0.0, 0.5, 1.0]) {
      final el = f.evaluate().first;
      if (Scrollable.maybeOf(el) == null) break;
      // Duration.zero jumps; an animated scroll would need pumping while
      // awaiting it.
      await Scrollable.ensureVisible(el, alignment: alignment);
      await t.pump(const Duration(milliseconds: 150));
      if (!has(f)) return false;
      if (reachable(f)) return true;
    }
    return reachable(f);
  }

  /// Whether a tap at the centre of [f] reaches it: the hit lands on its
  /// render object, inside it, or (for labels that don't hit-test
  /// themselves, such as a ListTile title) on the control that contains it.
  /// False when it is off-screen or something else is on top.
  bool reachable(Finder f) {
    final el = f.evaluate().first;
    final box = el.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final c = box.localToGlobal(box.size.center(Offset.zero));
    final viewSize = t.view.physicalSize / t.view.devicePixelRatio;
    if (!(Offset.zero & viewSize).contains(c)) return false;
    // A point scrolled outside a viewport is clipped away even when it is
    // inside the screen.
    for (RenderObject? p = box.parent; p != null; p = p.parent) {
      if (p is RenderAbstractViewport && p is RenderBox) {
        final v = p as RenderBox;
        final o = v.localToGlobal(Offset.zero);
        if (!(o & v.size).contains(c)) return false;
      }
    }
    final r = HitTestResult();
    t.binding.hitTestInView(r, c, t.view.viewId);
    bool isAncestorOf(RenderObject a, RenderObject b) {
      for (RenderObject? p = b; p != null; p = p.parent) {
        if (identical(p, a)) return true;
      }
      return false;
    }

    final hits = r.path.map((e) => e.target).whereType<RenderObject>();
    if (hits.isEmpty) return false;
    // Inside the target (or the target itself).
    if (hits.any((h) => isAncestorOf(box, h))) return true;
    // The innermost hit is the control wrapping the target.
    return isAncestorOf(hits.first, box);
  }

  void dumpTexts() {
    final txt =
        find
            .byType(Text)
            .hitTestable()
            .evaluate()
            .map(
              (e) =>
                  (e.widget as Text).data ??
                  (e.widget as Text).textSpan?.toPlainText(),
            )
            .whereType<String>()
            .take(40)
            .toList();
    print(
      '   visible @ ${Get.currentRoute} dialog=${Get.isDialogOpen} sheet=${Get.isBottomSheetOpen}: $txt',
    );
  }

  Future<void> longPress(Finder f, {String? what}) async {
    await reveal(f);
    if (!has(f)) {
      fail('not found for long-press: ${what ?? f}');
      return;
    }
    // Like tap(): a toast over the item would swallow the gesture.
    if (has(find.byType(GetSnackBar))) {
      Get.closeAllSnackbars();
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }
    if (!await bringIntoView(f.first)) {
      fail('not long-pressable (off-screen or covered): ${what ?? f}');
      return;
    }
    await t.longPressAt(t.getCenter(f.first));
    await settle(4);
  }

  Rect? rect(Finder f) => has(f) ? t.getRect(f.first) : null;

  Future<bool> tapText(String s, {int rounds = 6, bool warnIfMissing = true}) =>
      tap(
        find.text(s),
        what: 'text "$s"',
        rounds: rounds,
        warnIfMissing: warnIfMissing,
      );
  Future<bool> tapTip(String s, {int rounds = 6}) =>
      tap(find.byTooltip(s), what: 'tooltip "$s"', rounds: rounds);
  Future<bool> tapIcon(IconData i, {int rounds = 6}) =>
      tap(find.byIcon(i), what: 'icon $i', rounds: rounds);

  Future<void> tab(String name) async {
    await tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(name),
      ),
      what: 'tab $name',
    );
  }

  /// Types into the [index]-th visible text field (fails the step, instead of
  /// throwing, when it is missing).
  Future<void> type(String text, {int index = 0, bool last = false}) async {
    var f = find.byType(TextField).hitTestable();
    // Scroll the screen back to the top if the field scrolled away.
    for (var i = 0; i < 8 && f.evaluate().length <= index; i++) {
      final sc =
          find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .hitTestable();
      if (!has(sc)) break;
      await t.dragFrom(t.getCenter(sc.first), const Offset(0, 400));
      await t.pump(const Duration(milliseconds: 250));
      f = find.byType(TextField).hitTestable();
    }
    if (f.evaluate().length <= index) {
      fail('text field #$index not found');
      return;
    }
    await t.enterText(last ? f.last : f.at(index), text);
    await settle(3);
  }

  /// Enters [text] into the dialog's text field and presses [ok].
  Future<void> answerPrompt(String text, {String? ok}) async {
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    if (!has(field)) {
      fail('prompt field not found');
      return;
    }
    await t.enterText(field.first, text);
    await t.pump(const Duration(milliseconds: 100));
    if (ok != null) {
      await tap(
        find.descendant(of: find.byType(AlertDialog), matching: find.text(ok)),
        what: 'dialog button $ok',
      );
    }
  }

  /// Like the app bar back arrow: pops the top route (not a snackbar).
  Future<void> back() async {
    await t.pump(const Duration(milliseconds: 50));
    final nav = Get.key.currentState;
    if (nav == null || !nav.canPop()) {
      fail('back: nothing to pop');
      return;
    }
    await nav.maybePop();
    await settle(5);
  }

  /// Uses the system back gesture (respects PopScope).
  Future<void> systemBack() async {
    await t.binding.handlePopRoute();
    await settle(5);
  }

  Future<void> home() async {
    await closeOverlays();
    var guard = 0;
    while (Get.currentRoute != '/' && guard++ < 8) {
      await Get.key.currentState?.maybePop();
      await settle(4);
      if (Get.isDialogOpen == true) {
        // "Save annotations?" etc.
        if (has(find.text('Discard changes'))) {
          await tap(find.text('Discard changes'), what: 'Discard');
        } else {
          Navigator.of(Get.overlayContext!).pop();
          await settle(3);
        }
      }
    }
    if (Get.currentRoute != '/') fail('could not return home');
  }

  /// Renders the whole app (logical pixels) for pixel checks.
  Future<ui.Image> capture() async {
    await t.pump(const Duration(milliseconds: 600));
    final boundary =
        find.byType(RepaintBoundary).evaluate().first.renderObject
            as RenderRepaintBoundary;
    return (await t.runAsync(() => boundary.toImage(pixelRatio: 1.0)))!;
  }

  /// Colour of the logical pixel [at] in [image].
  Future<Color> pixel(ui.Image image, Offset at) async {
    final bd =
        (await t.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
    final i = (at.dy.round() * image.width + at.dx.round()) * 4;
    return Color.fromARGB(
      bd.getUint8(i + 3),
      bd.getUint8(i),
      bd.getUint8(i + 1),
      bd.getUint8(i + 2),
    );
  }

  Future<void> shot(String name) async {
    if (shotsDir == null) return;
    await t.pump(const Duration(milliseconds: 600));
    final boundary =
        find.byType(RepaintBoundary).evaluate().first.renderObject
            as RenderRepaintBoundary;
    await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.0);
      final bd = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(shotsDir!).createSync(recursive: true);
      File('$shotsDir/$name.png').writeAsBytesSync(bd!.buffer.asUint8List());
    });
  }
}
