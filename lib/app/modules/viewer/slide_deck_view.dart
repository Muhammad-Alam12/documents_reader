import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../services/office/slide_model.dart';
import '../../widgets/common.dart';

/// Slides one at a time (swipe or the arrows), each drawn at the deck's
/// own size with its text boxes, shapes and pictures where the file puts
/// them, scaled to the screen; pinch to zoom; a "3 / 12" counter.
class SlideDeckView extends StatefulWidget {
  const SlideDeckView({super.key, required this.deck, this.onOpenExternal});
  final SlideDeck deck;
  final VoidCallback? onOpenExternal;

  @override
  State<SlideDeckView> createState() => _SlideDeckViewState();
}

class _SlideDeckViewState extends State<SlideDeckView> {
  final _pages = PageController();
  int _index = 0;

  int get _count =>
      widget.deck.slides.length + (widget.deck.looseImages.isEmpty ? 0 : 1);

  void _go(int i) => _pages.animateToPage(
    i,
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
  );

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final deck = widget.deck;
    return Column(
      children: [
        if (deck.textOnly)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.l,
              AppSpace.s,
              AppSpace.l,
              0,
            ),
            child: StatusBanner(
              kind: StateKind.empty,
              icon: Icons.info_outline_rounded,
              message:
                  'Older PowerPoint file (.ppt): showing the text of each '
                  'slide${deck.looseImages.isEmpty ? '' : ' and its pictures at the end'}. '
                  'For the original design, open it in another app.',
              actionLabel:
                  widget.onOpenExternal == null ? null : 'Open in another app',
              onAction: widget.onOpenExternal,
            ),
          ),
        Expanded(
          child: PageView.builder(
            controller: _pages,
            itemCount: _count,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) {
              if (i >= deck.slides.length) {
                return _Pictures(images: deck.looseImages);
              }
              return InteractiveViewer(
                maxScale: 5,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.l),
                    child: Semantics(
                      label: 'Slide ${i + 1}',
                      child: SlideCanvas(deck: deck, slide: deck.slides[i]),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: t.surface,
            border: Border(top: BorderSide(color: t.border)),
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous slide',
                onPressed: _index == 0 ? null : () => _go(_index - 1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  _index >= deck.slides.length
                      ? 'Pictures'
                      : 'Slide ${_index + 1} / ${deck.slides.length}',
                  textAlign: TextAlign.center,
                  style: tt.labelLarge,
                ),
              ),
              IconButton(
                tooltip: 'Next slide',
                onPressed: _index >= _count - 1 ? null : () => _go(_index + 1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One slide drawn in points and scaled to fit.
class SlideCanvas extends StatelessWidget {
  const SlideCanvas({super.key, required this.deck, required this.slide});
  final SlideDeck deck;
  final SlideData slide;

  static Color _c(int argb) => Color(argb);

  @override
  Widget build(BuildContext context) {
    final w = deck.width, h = deck.height;
    return AspectRatio(
      aspectRatio: w / h,
      child: DecoratedBox(
        decoration: BoxDecoration(
          boxShadow: const [
            BoxShadow(
              color: Color(0x22000000),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
          color:
              slide.background == null
                  ? const Color(0xFFFFFFFF)
                  : _c(slide.background!),
        ),
        child: ClipRect(
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: w,
              height: h,
              // Slides are designed on white; keep the slide's own colours
              // in dark mode too.
              child: MediaQuery.withNoTextScaling(
                child: Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    if (slide.backgroundImage != null)
                      Positioned.fill(
                        child: Image.memory(
                          slide.backgroundImage!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    for (final s in slide.shapes)
                      Positioned(
                        left: s.x,
                        top: s.y,
                        width: s.w.clamp(1, w * 4),
                        height: s.h.clamp(1, h * 4),
                        child: _shape(s),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _shape(SlideShape s) {
    switch (s.kind) {
      case SlideShapeKind.picture:
        return Image.memory(
          s.image!,
          fit: BoxFit.fill,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      case SlideShapeKind.table:
        return _table(s);
      case SlideShapeKind.text:
      case SlideShapeKind.shape:
        return DecoratedBox(
          decoration: BoxDecoration(
            color: s.fill == null ? null : _c(s.fill!),
            border:
                s.line == null
                    ? null
                    : Border.all(color: _c(s.line!), width: 1),
            shape: s.ellipse ? BoxShape.circle : BoxShape.rectangle,
          ),
          child:
              s.paragraphs.isEmpty
                  ? const SizedBox.expand()
                  : Padding(
                    // PowerPoint's default text insets: 0.1in / 0.05in.
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7.2,
                      vertical: 3.6,
                    ),
                    child: Align(
                      alignment: switch (s.anchor) {
                        'ctr' => Alignment.centerLeft,
                        'b' => Alignment.bottomLeft,
                        _ => Alignment.topLeft,
                      },
                      // Text that is taller than its box is scaled down rather
                      // than cut off (PowerPoint's "shrink on overflow").
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: switch (s.anchor) {
                          'ctr' => Alignment.center,
                          'b' => Alignment.bottomCenter,
                          _ => Alignment.topCenter,
                        },
                        child: SizedBox(
                          width: (s.w - 14.4).clamp(1, double.infinity),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final p in s.paragraphs) _paragraph(p, s),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
        );
    }
  }

  Widget _paragraph(SlideParagraph p, SlideShape s) {
    final dark = s.fill != null && _luminance(s.fill!) < 0.45;
    final fallback = dark ? const Color(0xFFFFFFFF) : const Color(0xFF1F1F1F);
    final first = p.runs.isEmpty ? null : p.runs.first;
    final size = first?.size ?? 18;
    final spans = <InlineSpan>[
      if (p.bullet)
        TextSpan(
          text: '•  ',
          style: TextStyle(
            fontSize: size,
            color: first?.color == null ? fallback : _c(first!.color!),
          ),
        ),
      for (final r in p.runs)
        TextSpan(
          text: r.text,
          style: TextStyle(
            fontSize: r.size,
            height: 1.15,
            fontWeight: r.bold ? FontWeight.w700 : FontWeight.w400,
            fontStyle: r.italic ? FontStyle.italic : FontStyle.normal,
            decoration: r.underline ? TextDecoration.underline : null,
            color: r.color == null ? fallback : _c(r.color!),
          ),
        ),
    ];
    return Padding(
      padding: EdgeInsets.only(left: p.level * size * 1.2, bottom: size * 0.2),
      child: Text.rich(
        TextSpan(children: spans, style: TextStyle(fontSize: size)),
        textAlign: switch (p.align) {
          'ctr' => TextAlign.center,
          'r' => TextAlign.right,
          'just' => TextAlign.justify,
          _ => TextAlign.left,
        },
      ),
    );
  }

  static double _luminance(int argb) {
    final r = ((argb >> 16) & 0xFF) / 255,
        g = ((argb >> 8) & 0xFF) / 255,
        b = (argb & 0xFF) / 255;
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  Widget _table(SlideShape s) {
    final rows = s.table;
    if (rows.isEmpty) return const SizedBox.shrink();
    final cols = rows
        .map((r) => r.length)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final rowH = s.h / rows.length;
    final fontSize = (rowH * 0.42).clamp(8.0, 18.0);
    return Table(
      border: TableBorder.all(color: const Color(0xFF9CA3AF), width: 0.75),
      children: [
        for (var i = 0; i < rows.length; i++)
          TableRow(
            decoration: BoxDecoration(
              color:
                  i == 0
                      ? const Color(0xFF4F81BD)
                      : (i.isOdd
                          ? const Color(0xFFE9EDF4)
                          : const Color(0xFFFFFFFF)),
            ),
            children: [
              for (var c = 0; c < cols; c++)
                SizedBox(
                  height: rowH,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        c < rows[i].length ? rows[i][c] : '',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: fontSize,
                          color:
                              i == 0
                                  ? const Color(0xFFFFFFFF)
                                  : const Color(0xFF1F1F1F),
                          fontWeight:
                              i == 0 ? FontWeight.w700 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _Pictures extends StatelessWidget {
  const _Pictures({required this.images});
  final List<Uint8List> images;

  @override
  Widget build(BuildContext context) => GridView.builder(
    padding: const EdgeInsets.all(AppSpace.l),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 240,
      mainAxisSpacing: AppSpace.m,
      crossAxisSpacing: AppSpace.m,
    ),
    itemCount: images.length,
    itemBuilder:
        (_, i) => ClipRRect(
          borderRadius: AppRadius.mdAll,
          child: ColoredBox(
            color: context.tokens.subtle,
            child: Image.memory(
              images[i],
              fit: BoxFit.contain,
              errorBuilder:
                  (_, _, _) => const Icon(Icons.broken_image_outlined),
            ),
          ),
        ),
  );
}
