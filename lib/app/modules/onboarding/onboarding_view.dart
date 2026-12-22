import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../routes/app_routes.dart';
import '../../services/ads_service.dart';
import '../../services/first_open_ads.dart';
import '../../services/storage_service.dart';
import 'onboarding_art.dart';

class _Slide {
  final String title;
  final String body;
  final List<(IconData, String)> points;
  final OnboardingArt art;

  /// Background tint of this page (top of the gradient).
  final Color Function(AppTokens) tint;
  const _Slide(this.title, this.body, this.points, this.art, this.tint);
}

/// Three first-run screens (only on the first launch): what DocuAI does.
///
/// Each page has a large animated illustration that moves at a different
/// speed from its text while swiping (parallax), the background gradient
/// blends from one page's colour to the next, the page indicator stretches
/// like a worm between dots, and the Next button grows into "Get started"
/// on the last page. Skip (top right) or Get started finish it for good.
class OnboardingView extends StatefulWidget {
  const OnboardingView({super.key});

  /// Tests only: a fake ad service for the first-launch interstitial.
  @visibleForTesting
  static FirstOpenAds? adsOverride;

  static final slides = [
    _Slide(
      'Read every document',
      'PDFs, Word, Excel, PowerPoint, eBooks, text and images in one '
          'library. Highlight, add notes and sign your PDFs.',
      const [
        (Icons.grid_on_rounded, 'Real spreadsheet grids'),
        (Icons.slideshow_rounded, 'Slides'),
        (AppIcons.annotate, 'Notes & signatures'),
      ],
      OnboardingArt.formats,
      (t) => t.signal,
    ),
    _Slide(
      'Scan and extract text',
      'Turn paper into clean PDFs with automatic edge detection, then '
          'pull out the text with on-device OCR.',
      const [
        (AppIcons.crop, 'Auto crop'),
        (AppIcons.ocr, 'On-device OCR'),
        (AppIcons.pdf, 'Save as PDF'),
      ],
      OnboardingArt.scan,
      (t) => t.aiAccent,
    ),
    _Slide(
      'Understand it with AI',
      'Get a summary in seconds, translate into 40+ languages and chat '
          'with your document. Answers point to the page they come from.',
      const [
        (AppIcons.summary, 'Summaries'),
        (AppIcons.translate, 'Translate'),
        (AppIcons.chat, 'Chat'),
      ],
      OnboardingArt.ai,
      (t) => t.brandEnd,
    ),
  ];

  @override
  State<OnboardingView> createState() => _OnboardingViewState();
}

class _OnboardingViewState extends State<OnboardingView>
    with SingleTickerProviderStateMixin {
  final _pages = PageController();
  int _index = 0;
  bool _done = false;

  /// Loops forever (4 s) and drives the illustrations' idle motion.
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  int get _n => OnboardingView.slides.length;
  bool get _last => _index == _n - 1;

  /// The first-launch interstitial (v1.0.16). Null in tests and when ads
  /// are off; then onboarding runs exactly as before.
  FirstOpenAds? get _ads => OnboardingView.adsOverride ?? AdsService.maybe;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !MediaQuery.of(context).disableAnimations) {
        _loop.repeat();
      }
      // Load the onboarding interstitial while the user reads page 1.
      try {
        _ads?.preloadOnboardingInterstitial();
      } catch (_) {}
    });
  }

  bool _adWanted() {
    try {
      return _ads?.onboardingInterstitialWanted ?? false;
    } catch (_) {
      return false;
    }
  }

  void _finish() {
    if (_done) return;
    _done = true;
    HapticFeedback.mediumImpact();
    void leave() {
      Get.find<StorageService>().onboardingDone = true;
      AdsService.maybe?.introDone = true;
      Get.offAllNamed(Routes.shell);
    }

    // v1.0.16: the interstitial if it did not show between pages yet;
    // then Home whatever happens to the ad.
    if (_adWanted()) {
      unawaited(FirstOpenAdFlow.finish(_ads, leave));
    } else {
      leave();
    }
  }

  bool _stepping = false;

  void _next() {
    if (_last) {
      _finish();
      return;
    }
    HapticFeedback.lightImpact();
    void turn() {
      if (!mounted) return;
      _pages.nextPage(
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeOutCubic,
      );
    }

    // v1.0.16: on the first launch the interstitial shows at a page change
    // once it has loaded (never waits for it); then the page turns.
    if (_adWanted() && (_ads?.interstitialReady ?? false)) {
      if (_stepping) return;
      _stepping = true;
      unawaited(
        FirstOpenAdFlow.step(_ads).whenComplete(() {
          _stepping = false;
          turn();
        }),
      );
    } else {
      if (_adWanted()) {
        try {
          _ads?.preloadOnboardingInterstitial();
        } catch (_) {}
      }
      turn();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _pages.dispose();
    super.dispose();
  }

  double get _page =>
      _pages.hasClients && _pages.position.haveDimensions
          ? (_pages.page ?? _index.toDouble())
          : _index.toDouble();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final slides = OnboardingView.slides;
    return Scaffold(
      backgroundColor: t.paper,
      body: AnimatedBuilder(
        animation: _pages,
        builder: (context, _) {
          final page = _page.clamp(0.0, (_n - 1).toDouble());
          final i0 = page.floor();
          final i1 = math.min(i0 + 1, _n - 1);
          final f = page - i0;
          final tint = Color.lerp(slides[i0].tint(t), slides[i1].tint(t), f)!;
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.alphaBlend(
                    tint.withValues(alpha: dark ? 0.30 : 0.16),
                    t.paper,
                  ),
                  Color.alphaBlend(
                    tint.withValues(alpha: dark ? 0.10 : 0.05),
                    t.paper,
                  ),
                  t.paper,
                ],
                stops: const [0, 0.55, 1],
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  _TopBar(last: _last, onSkip: _finish),
                  Expanded(
                    child: PageView.builder(
                      controller: _pages,
                      itemCount: _n,
                      onPageChanged: (i) {
                        HapticFeedback.selectionClick();
                        setState(() => _index = i);
                      },
                      itemBuilder:
                          (_, i) => _SlidePage(
                            slide: slides[i],
                            // -1 .. 1: how far this page is from the centre.
                            offset: (i - page).clamp(-1.0, 1.0),
                            loop: _loop,
                            accent: slides[i].tint(t),
                          ),
                    ),
                  ),
                  Semantics(
                    label: 'Page ${_index + 1} of $_n',
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        size: const Size(96, 10),
                        painter: _WormIndicator(
                          page: page,
                          count: _n,
                          active: tint,
                          inactive: t.border,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.xxl),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.page,
                      0,
                      AppSpace.page,
                      AppSpace.xl,
                    ),
                    child: _MorphButton(
                      last: _last,
                      color: _deep(tint),
                      onColor: t.onHero,
                      onPressed: _next,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// [c] darkened until white text on it reaches 4.5:1 contrast (WCAG AA),
/// in both themes and for every page colour.
Color _deep(Color c) {
  var h = HSLColor.fromColor(c);
  while (h.toColor().computeLuminance() > 0.18 && h.lightness > 0.05) {
    h = h.withLightness(h.lightness - 0.02);
  }
  return h.toColor();
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.last, required this.onSkip});
  final bool last;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      height: 52,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: AppSpace.s),
          child: AnimatedOpacity(
            opacity: last ? 0 : 1,
            duration: const Duration(milliseconds: 220),
            child: IgnorePointer(
              ignoring: last,
              child: TextButton(
                onPressed: onSkip,
                style: TextButton.styleFrom(
                  foregroundColor: t.secondary,
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                child: const Text('Skip'),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SlidePage extends StatelessWidget {
  const _SlidePage({
    required this.slide,
    required this.offset,
    required this.loop,
    required this.accent,
  });
  final _Slide slide;
  final double offset;
  final Animation<double> loop;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        // Small phones keep the text readable; tall ones get bigger art.
        final short = c.maxHeight < 520;
        final art = math.min(
          math.min(w - AppSpace.page * 2, 400.0),
          c.maxHeight * (short ? 0.48 : 0.52),
        );
        final fade = (1 - offset.abs() * 1.4).clamp(0.0, 1.0);
        return SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Parallax: the art drifts slower than the page and the
                // text faster, so they separate while swiping.
                Transform.translate(
                  offset: Offset(-offset * w * 0.45, 0),
                  child: Transform.scale(
                    scale: 1 - offset.abs() * 0.12,
                    child: ExcludeSemantics(
                      child: SizedBox.square(
                        dimension: art,
                        child: AnimatedBuilder(
                          animation: loop,
                          builder:
                              (_, _) => CustomPaint(
                                painter: OnboardingArtPainter(
                                  art: slide.art,
                                  tokens: t,
                                  dark:
                                      Theme.of(context).brightness ==
                                      Brightness.dark,
                                  t: loop.value,
                                ),
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.xl),
                Opacity(
                  opacity: fade,
                  child: Transform.translate(
                    offset: Offset(offset * w * 0.25, 0),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.page + AppSpace.s,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: Column(
                          children: [
                            Text(
                              slide.title,
                              textAlign: TextAlign.center,
                              style: tt.headlineMedium!.copyWith(
                                fontWeight: FontWeight.w800,
                                color: t.ink,
                                height: 1.15,
                              ),
                            ),
                            const SizedBox(height: AppSpace.m),
                            Text(
                              slide.body,
                              textAlign: TextAlign.center,
                              style: tt.bodyLarge!.copyWith(
                                color: t.secondary,
                                height: 1.45,
                              ),
                            ),
                            if (!short) const SizedBox(height: AppSpace.l),
                            if (!short)
                              Wrap(
                              alignment: WrapAlignment.center,
                              spacing: AppSpace.s,
                              runSpacing: AppSpace.s,
                              children: [
                                for (final (icon, label) in slide.points)
                                  _Chip(
                                    icon: icon,
                                    label: label,
                                    accent: accent,
                                  ),
                              ],
                            ),
                            const SizedBox(height: AppSpace.l),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label, required this.accent});
  final IconData icon;
  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: t.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: t.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge!.copyWith(
                color: t.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A round arrow button labelled "Next" that grows into a full-width
/// "Get started" pill on the last page.
class _MorphButton extends StatelessWidget {
  const _MorphButton({
    required this.last,
    required this.color,
    required this.onColor,
    required this.onPressed,
  });
  final bool last;
  final Color color;
  final Color onColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, c) {
        final full = math.min(c.maxWidth, AppSpace.maxContentWidth * 0.6);
        return Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutBack,
            width: last ? full : 148,
            height: 56,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(28),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.35),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(28),
                onTap: onPressed,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  transitionBuilder:
                      (child, a) => FadeTransition(
                        opacity: a,
                        child: ScaleTransition(
                          scale: Tween(begin: 0.85, end: 1.0).animate(a),
                          child: child,
                        ),
                      ),
                  child: Row(
                    key: ValueKey(last),
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        last ? 'Get started' : 'Next',
                        style: tt.titleMedium!.copyWith(
                          color: onColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: AppSpace.s),
                      Icon(
                        last ? AppIcons.check : Icons.arrow_forward_rounded,
                        color: onColor,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Dots with a "worm" that stretches from one dot to the next while
/// swiping.
class _WormIndicator extends CustomPainter {
  _WormIndicator({
    required this.page,
    required this.count,
    required this.active,
    required this.inactive,
  });
  final double page;
  final int count;
  final Color active;
  final Color inactive;

  @override
  void paint(Canvas canvas, Size size) {
    const dot = 8.0, gap = 14.0;
    final total = count * dot + (count - 1) * gap;
    final x0 = (size.width - total) / 2;
    final cy = size.height / 2;
    final p = Paint()..color = inactive;
    for (var i = 0; i < count; i++) {
      canvas.drawCircle(Offset(x0 + i * (dot + gap) + dot / 2, cy), dot / 2, p);
    }
    final i = page.floor().clamp(0, count - 1);
    final f = page - i;
    // Head runs ahead in the first half, tail catches up in the second.
    final head = i + (f * 2).clamp(0.0, 1.0);
    final tail = i + ((f - 0.5) * 2).clamp(0.0, 1.0);
    final left = x0 + tail * (dot + gap);
    final right = x0 + head * (dot + gap) + dot;
    canvas.drawRRect(
      RRect.fromLTRBR(
        left - 4,
        cy - dot / 2,
        right + 4,
        cy + dot / 2,
        const Radius.circular(dot / 2),
      ),
      Paint()..color = active,
    );
  }

  @override
  bool shouldRepaint(_WormIndicator o) =>
      o.page != page || o.active != active || o.inactive != inactive;
}
