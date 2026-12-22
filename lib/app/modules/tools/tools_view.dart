import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/cards.dart';
import '../../routes/app_routes.dart';
import 'tools_controller.dart';

class ToolsView extends GetView<ToolsController> {
  const ToolsView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          c.preset == null ? 'PDF tools' : 'PDF tools · ${c.preset!.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: ListView(
        padding: pageInsets(context, top: AppSpace.s),
        children: [
          ActionGrid(
            columns: MediaQuery.sizeOf(context).width >= 600 ? 3 : 2,
            subLines: 2,
            children: [
              ActionCard(
                icon: Icons.merge_type_rounded,
                label: 'Merge PDFs',
                sub: 'Combine files in the order you pick',
                subLines: 2,
                onTap: () => c.guard(c.merge),
              ),
              ActionCard(
                icon: Icons.call_split_rounded,
                label: 'Split PDF',
                sub: 'Into parts of a set number of pages',
                subLines: 2,
                onTap: () => c.guard(c.split),
              ),
              ActionCard(
                icon: Icons.content_cut_rounded,
                label: 'Extract pages',
                sub: 'Make a new PDF from chosen pages',
                subLines: 2,
                onTap: () => c.guard(c.extract),
              ),
              ActionCard(
                icon: Icons.compress_rounded,
                label: 'Compress PDF',
                sub: 'Re-save with maximum compression',
                subLines: 2,
                onTap: () => c.guard(c.compress),
              ),
              ActionCard(
                icon: AppIcons.image,
                label: 'Images to PDF',
                sub: 'Photos into one PDF',
                subLines: 2,
                onTap: () => c.guard(c.imagesToPdf),
              ),
              ActionCard(
                icon: Icons.photo_library_rounded,
                label: 'PDF to images',
                sub: 'Each page saved as a PNG',
                subLines: 2,
                onTap: () => c.guard(c.pdfToImages),
              ),
              ActionCard(
                icon: AppIcons.info,
                label: 'Document info',
                sub: 'Pages, author and dates',
                subLines: 2,
                onTap: () => c.guard(c.metadata),
              ),
            ],
          ),
          const SectionHeader('Convert & create'),
          ActionGrid(
            columns: MediaQuery.sizeOf(context).width >= 600 ? 3 : 2,
            subLines: 2,
            children: [
              ActionCard(
                icon: Icons.receipt_long_rounded,
                label: 'Scan bill to Excel',
                sub: 'Receipt or invoice into a spreadsheet',
                subLines: 2,
                color: context.tokens.fileSheet,
                onTap: () => Get.toNamed(Routes.billScan),
              ),
              ActionCard(
                icon: Icons.sync_alt_rounded,
                label: 'File converter',
                sub: 'Any supported file to another format',
                subLines: 2,
                onTap: () => Get.toNamed(Routes.converter),
              ),
              _conv(context, 'Word to PDF', 'DOCX, DOC to PDF', 'word', 'pdf'),
              _conv(
                context,
                'PDF to Word',
                'Text and paragraphs',
                'pdf',
                'docx',
              ),
              _conv(
                context,
                'Excel to PDF',
                'XLSX, XLS, CSV tables',
                'sheet',
                'pdf',
              ),
              _conv(
                context,
                'PDF to Excel',
                'Text lines into rows',
                'pdf',
                'xlsx',
              ),
              _conv(
                context,
                'PowerPoint to PDF',
                'PPTX, PPT slides',
                'slide',
                'pdf',
              ),
              _conv(
                context,
                'PDF to PowerPoint',
                'One slide per page',
                'pdf',
                'pptx',
              ),
              _conv(
                context,
                'CSV to Excel',
                'Real .xlsx with numbers',
                'sheet',
                'xlsx',
              ),
              _conv(context, 'Text to PDF', 'TXT and Markdown', 'text', 'pdf'),
            ],
          ),
          const SizedBox(height: AppSpace.l),
        ],
      ),
    );
  }

  /// A converter shortcut: opens the converter for one source family and
  /// target format.
  Widget _conv(
    BuildContext context,
    String label,
    String sub,
    String from,
    String to,
  ) {
    final t = context.tokens;
    final color = switch (from) {
      'pdf' => t.filePdf,
      'word' => t.fileWord,
      'sheet' => t.fileSheet,
      'slide' => t.fileSlide,
      _ => t.fileText,
    };
    return ActionCard(
      icon: Icons.sync_alt_rounded,
      label: label,
      sub: sub,
      subLines: 2,
      color: color,
      onTap:
          () => Get.toNamed(
            Routes.converter,
            arguments: {'from': from, 'to': to},
          ),
    );
  }
}
