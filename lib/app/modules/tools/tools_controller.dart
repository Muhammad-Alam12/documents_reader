import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/utils/doc_opener.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../data/repositories/document_repository.dart';
import '../../services/file_manager_service.dart';
import '../../services/pdf_reader_service.dart';
import '../../services/pdf_tools_service.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/document_row.dart';
import '../../widgets/file_icon.dart';
import '../documents/doc_actions.dart';
import '../../services/ads_service.dart';
import '../../core/config/ads_config.dart';

/// All tools write NEW files; originals are never modified.
class ToolsController extends GetxController {
  final _repo = Get.find<DocumentRepository>();
  final _tools = Get.find<PdfToolsService>();
  final _reader = Get.find<PdfReaderService>();
  final _files = Get.find<FileManagerService>();

  DocumentModel? preset;

  @override
  void onInit() {
    final a = Get.arguments as Map?;
    if (a?['id'] != null) preset = _repo.byId(a!['id']);
    super.onInit();
  }

  List<DocumentModel> get pdfs =>
      _repo.docs.where((d) => d.kind == DocKind.pdf).toList();

  String _base(DocumentModel d) =>
      d.name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');

  Future<List<DocumentModel>> _pick({
    bool multi = false,
    DocKind kind = DocKind.pdf,
  }) async {
    final list = _repo.docs.where((d) => d.kind == kind).toList();
    if (list.isEmpty) {
      Ui.toast(
        'Import a ${kind == DocKind.pdf ? 'PDF' : 'file'} first',
        error: true,
      );
      return [];
    }
    if (!multi && preset != null && preset!.kind == kind) return [preset!];
    final chosen = <DocumentModel>[].obs;
    final ok = await Ui.sheet<bool>(
      SafeArea(
        child: SizedBox(
          height: Get.height * 0.7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                multi ? 'Select files to merge' : 'Select a file',
                subtitle:
                    multi ? 'Tap files in the order they should appear.' : null,
                trailing:
                    multi
                        ? Obx(
                          () => AppButton.primary(
                            'Merge ${chosen.length}',
                            onPressed:
                                chosen.length < 2 ? null : () => Ui.back(true),
                          ),
                        )
                        : null,
              ),
              Expanded(
                child: Obx(
                  () => ListView(
                    children:
                        list.map((d) {
                          final i = chosen.indexOf(d);
                          return Builder(
                            builder: (c) {
                              final t = c.tokens;
                              return ListTile(
                                leading: FileIcon(ext: d.ext),
                                title: Text(
                                  d.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(documentMeta(d)),
                                selected: multi && i >= 0,
                                selectedTileColor: t.signalTint,
                                selectedColor: t.ink,
                                trailing:
                                    multi
                                        ? (i >= 0
                                            ? CircleAvatar(
                                              radius: 14,
                                              backgroundColor: t.signal,
                                              foregroundColor: t.onSignal,
                                              child: Text(
                                                '${i + 1}',
                                                semanticsLabel:
                                                    'Selected, position ${i + 1}',
                                              ),
                                            )
                                            : Icon(
                                              AppIcons.checkboxOff,
                                              color: t.secondary,
                                            ))
                                        : null,
                                onTap: () {
                                  if (!multi) {
                                    chosen.assignAll([d]);
                                    Ui.back(true);
                                  } else {
                                    i >= 0 ? chosen.remove(d) : chosen.add(d);
                                  }
                                },
                              );
                            },
                          );
                        }).toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      isScrollControlled: true,
    );
    return ok == true ? chosen.toList() : [];
  }

  /// One tool at a time: repeated taps while a picker, prompt or job is
  /// open are ignored.
  bool _active = false;
  Future<void> guard(Future<void> Function() tool) async {
    if (_active) return;
    _active = true;
    try {
      await tool();
    } finally {
      _active = false;
    }
  }

  Future<void> _done(DocumentModel d) async {
    Ui.toast('Created ${d.name}', success: true);
    DocOpener.open(d);
  }

  Future<void> merge() async {
    final docs = await _pick(multi: true);
    if (docs.length < 2) return;
    final name = await Ui.prompt(
      'Merged file name',
      ok: 'Save PDF',
      initial: 'Merged ${_base(docs.first)}',
      validate: (v) => v.isEmpty ? 'Enter a name' : null,
    );
    if (name == null || name.isEmpty) return;
    final d = await _run(
      () async => _files.addBytes(
        await _tools.merge(docs.map((d) => d.path).toList()),
        '$name.pdf',
      ),
      'Merging…',
    );
    if (d != null) _done(d);
  }

  Future<void> split() async {
    final docs = await _pick();
    if (docs.isEmpty) return;
    final n = int.tryParse(
      await Ui.prompt(
            'Split every how many pages?',
            initial: '1',
            ok: 'Split PDF',
            keyboard: TextInputType.number,
            validate: (v) {
              final n = int.tryParse(v);
              return n == null || n < 1 ? 'Enter a number from 1' : null;
            },
          ) ??
          '',
    );
    if (n == null || n < 1) return;
    final count = await _run(() async {
      final parts = await _tools.split(docs.first.path, n);
      for (var i = 0; i < parts.length; i++) {
        await _files.addBytes(
          parts[i],
          '${_base(docs.first)} - part ${i + 1}.pdf',
        );
      }
      return parts.length;
    }, 'Splitting…');
    if (count != null) {
      Ui.toast('Created $count files in Documents', success: true);
    }
  }

  Future<void> extract() async {
    final docs = await _pick();
    if (docs.isEmpty) return;
    final total = await _pageCount(docs.first);
    if (total == null) return;
    final r = await Ui.prompt(
      'Pages to extract',
      hint: 'e.g. 1, 3, 5-8 (1–$total)',
      ok: 'Extract pages',
      validate: (v) {
        final p = parsePages(v);
        if (p == null || p.isEmpty) {
          return 'Use numbers and ranges like 1, 3, 5-8';
        }
        if (p.any((n) => n < 1 || n > total)) {
          return 'This PDF has $total page${total == 1 ? '' : 's'}';
        }
        return null;
      },
    );
    final pages = parsePages(r ?? '') ?? [];
    if (pages.isEmpty) return;
    final d = await _run(
      () async => _files.addBytes(
        await _tools.extractPages(docs.first.path, pages),
        '${_base(docs.first)} - pages ${r!.replaceAll(' ', '')}.pdf',
      ),
      'Extracting pages…',
    );
    if (d != null) _done(d);
  }

  Future<void> compress() async {
    final docs = await _pick();
    if (docs.isEmpty) return;
    final src = docs.first;
    final out = await _run(() => _tools.compress(src.path), 'Compressing…');
    if (out == null) return;
    if (out.length >= src.sizeBytes) {
      Ui.toast(
        'This PDF is already well compressed — no smaller version could be made.',
      );
      return;
    }
    final d = await _run(
      () => _files.addBytes(out, '${_base(src)} (compressed).pdf'),
      'Saving…',
    );
    if (d == null) return;
    Ui.toast('${Fmt.size(src.sizeBytes)} → ${Fmt.size(out.length)}');
    DocOpener.open(d);
  }

  Future<void> imagesToPdf() async {
    final List<XFile> imgs;
    try {
      imgs = await AdsService.external(
        () => ImagePicker().pickMultiImage(imageQuality: 92),
      );
    } catch (e) {
      Ui.toast('Could not open photos: $e', error: true);
      return;
    }
    if (imgs.isEmpty) return;
    final name = await Ui.prompt(
      'PDF name',
      ok: 'Save PDF',
      initial: 'Images ${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
      validate: (v) => v.isEmpty ? 'Enter a name' : null,
    );
    if (name == null || name.isEmpty) return;
    final d = await _run(() async {
      final bytes = <Uint8List>[
        for (final i in imgs) await File(i.path).readAsBytes(),
      ];
      return _files.addBytes(await _tools.imagesToPdf(bytes), '$name.pdf');
    }, 'Creating PDF…');
    if (d != null) _done(d);
  }

  Future<void> pdfToImages() async {
    final docs = await _pick();
    if (docs.isEmpty) return;
    final src = docs.first;
    final count = await _run(() async {
      final bytes = await File(src.path).readAsBytes();
      var i = 0;
      await for (final png in _reader.rasterPng(bytes, dpi: 150)) {
        i++;
        await _files.addBytes(png, '${_base(src)} - page $i.png');
      }
      return i;
    }, 'Rendering pages…');
    if (count == null) return;
    Ui.toast(
      count == 0
          ? 'No pages could be rendered'
          : 'Saved $count image${count == 1 ? '' : 's'} to Documents',
    );
  }

  Future<void> metadata() async {
    final docs = await _pick();
    if (docs.isNotEmpty) DocActions.details(docs.first);
  }

  Future<int?> _pageCount(DocumentModel d) async {
    if (d.pageCount != null && d.pageCount! > 0) return d.pageCount;
    return _run(
      () async => (await _reader.info(d.path)).pageCount,
      'Reading…',
      countsAsAction: false,
    );
  }

  /// Runs [job] behind the progress dialog. Errors become one clear message
  /// (the old catch here never ran because Ui.busy swallowed the error).
  Future<T?> _run<T>(
    Future<T> Function() job,
    String label, {
    bool countsAsAction = true,
  }) async {
    Object? failure;
    Future<T?> work() => Ui.busy<T?>(() async {
      try {
        return await job();
      } catch (e) {
        failure = e;
        return null;
      }
    }, label: label);
    final r =
        countsAsAction
            ? await AdsService.to.maybeShowInterstitial(
              AdPlacement.interstitialTools,
              then: work,
            )
            : await work();
    if (failure != null) {
      final msg =
          '$failure'.toLowerCase().contains('password')
              ? 'This PDF is password protected. Tools need an unprotected PDF.'
              : 'Failed: $failure';
      Ui.toast(msg, error: true);
    }
    return r;
  }

  /// "1, 3, 5-8" → [1, 3, 5, 6, 7, 8]. Returns null when any part is invalid
  /// (previously invalid parts were silently skipped).
  static List<int>? parsePages(String s) {
    final out = <int>[];
    for (final part in s.split(',')) {
      if (part.trim().isEmpty) continue;
      final m = RegExp(r'^\s*(\d+)\s*(?:[-–]\s*(\d+))?\s*$').firstMatch(part);
      if (m == null) return null;
      final a = int.parse(m[1]!);
      final b = m[2] == null ? a : int.parse(m[2]!);
      if (b < a || b - a > 5000) return null;
      for (var i = a; i <= b; i++) {
        out.add(i);
      }
    }
    return out;
  }
}

class ToolItem {
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback onTap;
  ToolItem(this.icon, this.title, this.sub, this.onTap);
}
