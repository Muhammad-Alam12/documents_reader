import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../widgets/common.dart';
import '../../services/pdf_reader_service.dart';
import 'reader_controller.dart';

/// Page thumbnails (rendered lazily, cached on disk) + bookmarked pages.
class ThumbnailsSheet {
  ThumbnailsSheet._();

  static void show(ReaderController c) {
    final showBookmarks = false.obs;
    Ui.sheet(
      SafeArea(
        child: SizedBox(
          height: Get.height * 0.8,
          child: Obx(() {
            final pages =
                showBookmarks.value
                    ? c.doc.bookmarks
                    : List.generate(c.pageCount.value, (i) => i + 1);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(
                  'Pages',
                  subtitle: '${c.pageCount.value} pages · tap one to open it',
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('All pages')),
                      ButtonSegment(value: true, label: Text('Bookmarks')),
                    ],
                    selected: {showBookmarks.value},
                    onSelectionChanged: (s) => showBookmarks.value = s.first,
                  ),
                ),
                const SizedBox(height: AppSpace.s),
                Expanded(
                  child:
                      pages.isEmpty
                          ? const StateView(
                            icon: AppIcons.bookmark,
                            title: 'No bookmarks yet',
                            message:
                                'Use the bookmark button at the top of the reader to save a page.',
                          )
                          : GridView.builder(
                            padding: const EdgeInsets.all(16),
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 120,
                                  childAspectRatio: 0.66,
                                  mainAxisSpacing: 14,
                                  crossAxisSpacing: 12,
                                ),
                            itemCount: pages.length,
                            itemBuilder: (_, i) {
                              final n = pages[i];
                              return _PageThumb(
                                key: ValueKey(n),
                                controller: c,
                                page: n,
                                current: n == c.page.value,
                              );
                            },
                          ),
                ),
              ],
            );
          }),
        ),
      ),
      isScrollControlled: true,
    );
  }
}

/// One page in the grid: a page-shaped frame that fills its cell (so it never
/// collapses while the image loads) with the cached thumbnail inside.
class _PageThumb extends StatefulWidget {
  const _PageThumb({
    super.key,
    required this.controller,
    required this.page,
    required this.current,
  });

  final ReaderController controller;

  /// 1-based page number.
  final int page;
  final bool current;

  @override
  State<_PageThumb> createState() => _PageThumbState();
}

class _PageThumbState extends State<_PageThumb> {
  Future<File?>? _thumb;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    if (c.password.value == null) {
      _thumb = Get.find<PdfReaderService>().thumbnail(
        c.doc.id,
        c.doc.path,
        widget.page - 1,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // Pages are paper-white in both themes.
    const paper = AppTokens.light;
    return Semantics(
      button: true,
      selected: widget.current,
      label: 'Page ${widget.page}${widget.current ? ', current page' : ''}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () {
          Ui.back();
          widget.controller.pdf.jumpToPage(widget.page);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: paper.surface,
                  borderRadius: AppRadius.smAll,
                  border: Border.all(
                    color: widget.current ? t.signal : t.border,
                    width: widget.current ? 3 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child:
                    _thumb == null
                        ? Icon(AppIcons.lock, color: paper.secondary)
                        : FutureBuilder<File?>(
                          future: _thumb,
                          builder: (_, s) {
                            if (s.connectionState != ConnectionState.done) {
                              return const Center(
                                child: SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              );
                            }
                            // Rendering failed: a plain page, not a spinner.
                            if (s.data == null) {
                              return Center(
                                child: Icon(
                                  Icons.description_outlined,
                                  color: paper.secondary,
                                ),
                              );
                            }
                            return Image.file(s.data!, fit: BoxFit.contain);
                          },
                        ),
              ),
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              '${widget.page}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium!.copyWith(
                color: widget.current ? t.signal : t.secondary,
                fontWeight: widget.current ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
