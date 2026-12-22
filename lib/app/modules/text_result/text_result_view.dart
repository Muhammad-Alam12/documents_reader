import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../routes/app_routes.dart';
import '../../services/export_service.dart';
import '../../services/file_manager_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';

/// Shows extracted text (OCR / selection) with copy, search, translate,
/// summarize and export actions.
class TextResultView extends StatefulWidget {
  const TextResultView({super.key});
  @override
  State<TextResultView> createState() => _TextResultViewState();
}

class _TextResultViewState extends State<TextResultView> {
  late final String title;
  late final String source;
  late final TextEditingController _text;
  final _search = TextEditingController();
  String _q = '';

  @override
  void initState() {
    super.initState();
    // Read the route arguments once, while this route is current.
    final a = Get.arguments is Map ? Get.arguments as Map : const {};
    title = '${a['title'] ?? 'Text'}';
    source = '${a['source'] ?? ''}';
    _text = TextEditingController(text: '${a['text'] ?? ''}');
  }

  @override
  void dispose() {
    _text.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Returns the text, or null (with a hint) when there is nothing to use.
  String? _nonEmpty() {
    final t = _text.text.trim();
    if (t.isEmpty) {
      Ui.toast('There is no text to use', error: true);
      return null;
    }
    return t;
  }

  int get _hits =>
      _q.isEmpty
          ? 0
          : RegExp(
            RegExp.escape(_q),
            caseSensitive: false,
          ).allMatches(_text.text).length;

  Future<void> _export(ExportFormat f) async {
    if (_nonEmpty() == null) return;
    try {
      final d = await Ui.busy(
        () => Get.find<ExportService>().exportText(
          _text.text,
          title,
          f,
          title: title,
        ),
        label: 'Exporting…',
      );
      if (d != null) {
        Ui.toast('Saved ${d.name}', success: true);
        if (f == ExportFormat.pdf) DocOpener.open(d);
      }
    } catch (e) {
      Ui.toast('Export failed: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          AppIconButton(
            tooltip: 'Copy all',
            onPressed: () {
              if (_nonEmpty() == null) return;
              Clipboard.setData(ClipboardData(text: _text.text));
              Ui.toast('Copied');
            },
            icon: AppIcons.copy,
          ),
          AppIconButton(
            tooltip: 'Share',
            onPressed: () async {
              final t = _nonEmpty();
              if (t == null) return;
              try {
                await Get.find<FileManagerService>().shareText(
                  t,
                  subject: title,
                );
              } catch (e) {
                Ui.toast('Could not share: $e', error: true);
              }
            },
            icon: AppIcons.share,
          ),
          PopupMenuButton<ExportFormat>(
            tooltip: 'Save as',
            icon: const Icon(AppIcons.export),
            onSelected: _export,
            itemBuilder:
                (_) => const [
                  PopupMenuItem(
                    value: ExportFormat.txt,
                    child: Text('Save as TXT'),
                  ),
                  PopupMenuItem(
                    value: ExportFormat.pdf,
                    child: Text('Save as PDF'),
                  ),
                  PopupMenuItem(
                    value: ExportFormat.docx,
                    child: Text('Save as DOCX'),
                  ),
                ],
          ),
        ],
      ),
      body: ContentWidth(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.l,
                AppSpace.xs,
                AppSpace.l,
                AppSpace.s,
              ),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(AppIcons.search),
                  hintText: 'Search text',
                  suffixText:
                      _q.isEmpty
                          ? (source.isNotEmpty ? source : null)
                          : '$_hits found',
                ),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
                child: TextField(
                  controller: _text,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: Theme.of(context).textTheme.bodyLarge,
                  decoration: const InputDecoration(
                    hintText: 'No text. Type or paste text here.',
                  ),
                ),
              ),
            ),
            // In the body so the actions stay above the keyboard.
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.l,
                  AppSpace.m,
                  AppSpace.l,
                  AppSpace.m,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: AppButton.secondary(
                        'Translate',
                        icon: AppIcons.translate,
                        expand: true,
                        onPressed: () {
                          final t = _nonEmpty();
                          if (t == null) return;
                          Get.toNamed(
                            Routes.translate,
                            arguments: {'text': t, 'title': title},
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: AppSpace.m),
                    Expanded(
                      child: AppButton.primary(
                        'Summarize',
                        icon: AppIcons.summary,
                        expand: true,
                        onPressed: () {
                          final t = _nonEmpty();
                          if (t == null) return;
                          Get.toNamed(
                            Routes.summary,
                            arguments: {'text': t, 'title': title},
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
