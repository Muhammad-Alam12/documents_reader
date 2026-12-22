import 'package:flutter/material.dart';

import '../core/theme/app_tokens.dart';
import '../data/models/document_model.dart';

/// Rounded file badge: the family's glyph and extension in the family colour
/// on a soft wash of it (PDF red, Word blue, Sheets green, …).
class FileIcon extends StatelessWidget {
  final String ext;
  final double size;
  const FileIcon({super.key, required this.ext, this.size = 44});

  static Color colorFor(BuildContext context, DocKind k) =>
      context.tokens.fileColor(k.name);

  static IconData iconFor(DocKind k) => switch (k) {
    DocKind.pdf => Icons.picture_as_pdf_rounded,
    DocKind.word => Icons.description_rounded,
    DocKind.sheet => Icons.grid_on_rounded,
    DocKind.slide => Icons.slideshow_rounded,
    DocKind.image => Icons.image_rounded,
    DocKind.ebook => Icons.menu_book_rounded,
    DocKind.html => Icons.language_rounded,
    _ => Icons.article_rounded,
  };

  /// Plain-language name of a file family.
  static String kindLabel(DocKind k) => switch (k) {
    DocKind.pdf => 'PDF',
    DocKind.word => 'Document',
    DocKind.sheet => 'Spreadsheet',
    DocKind.slide => 'Slides',
    DocKind.image => 'Image',
    DocKind.ebook => 'eBook',
    DocKind.html => 'Web page',
    DocKind.text => 'Text',
    DocKind.other => 'File',
  };

  @override
  Widget build(BuildContext context) {
    final k = DocumentModel.kindFor(ext);
    final c = colorFor(context, k);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(iconFor(k), color: c, size: size * 0.5),
            Positioned(
              bottom: size * 0.06,
              child: Text(
                ext.toUpperCase(),
                maxLines: 1,
                // The badge is a fixed-size picture; its tag follows it
                // rather than the reading text size.
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: size * 0.16,
                  fontWeight: FontWeight.w800,
                  color: c,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
