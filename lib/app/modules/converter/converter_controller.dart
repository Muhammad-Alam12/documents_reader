import 'package:get/get.dart';

import '../../core/config/ads_config.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/error_reporter.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../data/repositories/document_repository.dart';
import '../../services/ads_service.dart';
import '../../services/convert/pdf_layout.dart';
import '../../services/convert/pdf_to_pptx.dart';
import '../../services/converter_service.dart';
import '../../services/file_manager_service.dart';

/// Which family of files a converter card starts from (Tools presets).
enum ConvFrom {
  any('any', 'Any file'),
  pdf('pdf', 'PDF'),
  word('word', 'Word'),
  sheet('sheet', 'Excel / CSV'),
  slide('slide', 'PowerPoint'),
  image('image', 'Image'),
  text('text', 'Text');

  const ConvFrom(this.key, this.label);

  /// Stable id for route arguments (enum names may be obfuscated in
  /// release builds).
  final String key;
  final String label;

  bool accepts(DocumentModel d) {
    final e = d.ext.toLowerCase();
    return switch (this) {
      ConvFrom.any => ConverterService.canConvert(d),
      ConvFrom.pdf => e == 'pdf',
      ConvFrom.word => ConverterService.wordExt.contains(e),
      ConvFrom.sheet => ConverterService.sheetExt.contains(e),
      ConvFrom.slide => ConverterService.slideExt.contains(e),
      ConvFrom.image => d.kind == DocKind.image,
      ConvFrom.text => ConverterService.textExt.contains(e),
    };
  }
}

/// File converter: Select file -> Select format -> Convert -> Save / Share.
/// Arguments (optional): {'from': ConvFrom.key, 'to': ConvTarget.ext,
/// 'id': document id}.
class ConverterController extends GetxController {
  final _repo = Get.find<DocumentRepository>();
  final _files = Get.find<FileManagerService>();
  final _conv = Get.find<ConverterService>();

  ConvFrom from = ConvFrom.any;
  ConvTarget? presetTarget;

  final source = Rxn<DocumentModel>();
  final target = Rxn<ConvTarget>();
  final result = Rxn<ConvResult>();
  final working = false.obs;
  final status = ''.obs;

  /// 0..1 while the conversion can say how far it is.
  final fraction = RxnDouble();

  /// The last conversion failed: shown with Retry.
  final error = RxnString();

  /// PDF -> Word: every page as a picture that looks identical.
  final exactLook = false.obs;

  bool get showsPdfWordModes =>
      source.value?.ext.toLowerCase() == 'pdf' &&
      target.value == ConvTarget.docx;

  /// PDF -> PowerPoint: picture + editable text, editable only, or
  /// picture only.
  final slideMode = PdfSlideMode.layered.obs;

  bool get showsPdfSlideModes =>
      source.value?.ext.toLowerCase() == 'pdf' &&
      target.value == ConvTarget.pptx;

  @override
  void onInit() {
    final a = Get.arguments;
    if (a is Map) {
      from =
          ConvFrom.values.firstWhereOrNull((f) => f.key == a['from']) ??
          ConvFrom.any;
      presetTarget = ConvTarget.values.firstWhereOrNull(
        (t) => t.ext == a['to'],
      );
      final id = a['id'];
      if (id is String) {
        final d = _repo.byId(id);
        if (d != null && ConverterService.canConvert(d)) _setSource(d);
      }
    }
    super.onInit();
  }

  String get title {
    final t = presetTarget;
    if (from != ConvFrom.any && t != null) return '${from.label} to ${t.label}';
    return 'Convert files';
  }

  /// Library files this converter can start from, newest first.
  List<DocumentModel> get candidates =>
      _repo.docs
          .where(from.accepts)
          .where(
            (d) =>
                presetTarget == null ||
                ConverterService.targetsFor(d.ext).contains(presetTarget),
          )
          .where((d) => !_repo.isMissing(d))
          .toList();

  List<ConvTarget> get targets =>
      source.value == null
          ? const []
          : ConverterService.targetsFor(source.value!.ext);

  String? get limits =>
      source.value == null || target.value == null
          ? null
          : ConverterService.limitsOf(source.value!.ext, target.value!);

  void _setSource(DocumentModel d) {
    source.value = d;
    result.value = null;
    error.value = null;
    final ts = ConverterService.targetsFor(d.ext);
    target.value =
        presetTarget != null && ts.contains(presetTarget)
            ? presetTarget
            : (ts.length == 1 ? ts.first : null);
  }

  void pick(DocumentModel d) => _setSource(d);

  void choose(ConvTarget t) {
    target.value = t;
    result.value = null;
    error.value = null;
  }

  bool _importing = false;

  /// Brings a file in from the phone (the system picker); it is added to
  /// Documents like any import.
  Future<void> importFromDevice() async {
    if (_importing) return;
    _importing = true;
    try {
      final added = await _files.importFiles();
      final ok = added.where(from.accepts).toList();
      if (added.isNotEmpty && ok.isEmpty) {
        Ui.toast(
          '${added.first.name} was added to Documents, but it can\'t be '
          'converted here.',
          error: true,
        );
      } else if (ok.isNotEmpty) {
        _setSource(ok.first);
      }
      final msg = _files.importSummary(added.length);
      if (msg != null && added.length > 1) Ui.toast(msg);
    } catch (e) {
      Ui.toast('Import failed: $e', error: true);
    } finally {
      _importing = false;
    }
  }

  Future<void> convert() async {
    final src = source.value, to = target.value;
    if (src == null || to == null || working.value) return;
    working.value = true;
    status.value = 'Converting…';
    fraction.value = null;
    error.value = null;
    try {
      final r = await AdsService.to.maybeShowInterstitial(
        AdPlacement.interstitialTools,
        then:
            () => _conv.convert(
              src,
              to,
              onProgress: (s) => status.value = s,
              onFraction: (f) => fraction.value = f,
              pdfWordMode:
                  exactLook.value ? PdfWordMode.exact : PdfWordMode.layout,
              pdfSlideMode: slideMode.value,
            ),
      );
      if (isClosed) return;
      result.value = r;
      Ui.toast(
        r.docs.length == 1
            ? 'Created ${r.docs.first.name}'
            : 'Created ${r.docs.length} files in Documents',
        success: true,
      );
    } catch (e, st) {
      ErrorReporter.report(e, st, silent: true);
      if (!isClosed) {
        error.value = _message(e);
        Ui.toast(_message(e), error: true);
      }
    } finally {
      if (!isClosed) {
        working.value = false;
        fraction.value = null;
      }
    }
  }

  static String _message(Object e) {
    final s = (e is Error && e is! UnsupportedError
            ? ErrorReporter.friendly(e)
            : '$e')
        .replaceFirst(RegExp(r'^(FormatException|Exception): '), '');
    if (s.toLowerCase().contains('password')) {
      return 'This file is password protected. Remove the password first.';
    }
    return 'Conversion failed: $s';
  }

  Future<void> open() async {
    final d = result.value?.docs.firstOrNull;
    if (d != null) await DocOpener.open(d);
  }

  Future<void> saveToDevice() async {
    final r = result.value;
    if (r == null || r.docs.isEmpty) return;
    try {
      if (r.docs.length == 1) {
        if (await _files.saveToDevice(r.docs.first.path)) {
          Ui.toast('Saved ${r.docs.first.name}', success: true);
        }
        return;
      }
      final base =
          source.value?.name.replaceAll(RegExp(r'\.[^.]+$'), '') ?? 'Converted';
      final zip = await Ui.busy(
        () => _conv.zipOf(r.docs, '$base - ${r.docs.length} files.zip'),
        label: 'Preparing…',
      );
      if (zip != null && await _files.saveToDevice(zip)) {
        Ui.toast('Saved ${r.docs.length} files as a zip', success: true);
      }
    } catch (e) {
      Ui.toast('Could not save: $e', error: true);
    }
  }

  Future<void> share() async {
    final r = result.value;
    if (r == null || r.docs.isEmpty) return;
    try {
      await _files.share(r.docs);
    } catch (e) {
      Ui.toast('Could not share: $e', error: true);
    }
  }

  /// Back to step 1 for another file.
  void again() {
    source.value = null;
    target.value = null;
    result.value = null;
    error.value = null;
  }
}
