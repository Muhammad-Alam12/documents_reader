import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../services/incoming_files_service.dart';

import '../../core/constants/app_images.dart';
import '../../core/constants/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../routes/app_routes.dart';
import '../../services/ads_service.dart';
import '../../services/first_open_ads.dart';
import '../../services/storage_service.dart';

/// First screen on every start: an animated DocuAI intro.
///
/// The first frame is exactly the native launch screen (the 144dp logo
/// centred on the `paper` colour), so there is no flash. Then a soft brand
/// glow blooms behind the logo, a light sweep crosses it, sparkles drift
/// out, and the app name types in letter by letter with the tagline under
/// it. Meanwhile ad consent is asked for where the law needs it (never more
/// than a few seconds). After ~2 s it fades to the onboarding (first
/// launch) or Home, with the app-open ad in between (on the first launch
/// too, since v1.0.16).
class SplashView extends StatefulWidget {
  const SplashView({super.key});

  /// Length of the intro animation; the shortest time the splash shows.
  static const minShow = Duration(milliseconds: 2000);

  /// Longest wait for ad consent before moving on anyway.
  static const consentWait = Duration(seconds: 4);

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: SplashView.minShow,
  );

  // Staggered intervals of the one controller (0..1 over 2 s).
  late final _glow = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.0, 0.55, curve: Curves.easeOutCubic),
  );
  late final _breath = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.05, 0.6, curve: Curves.easeInOutSine),
  );
  late final _sweep = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.18, 0.62, curve: Curves.easeInOutCubic),
  );
  late final _sparks = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.12, 1.0, curve: Curves.easeOutQuad),
  );
  late final _tagline = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.62, 0.9, curve: Curves.easeOutCubic),
  );

  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.of(context).disableAnimations) {
        _c.value = 1;
      } else {
        _c.forward();
      }
      unawaited(_start());
    });
  }

  Future<void> _start() async {
    try {
      final storage = Get.find<StorageService>();
      final ads = AdsService.maybe;
      await Future.wait([
        Future<void>.delayed(SplashView.minShow),
        if (ads != null)
          ads
              .prepare(timeout: SplashView.consentWait)
              .timeout(SplashView.consentWait + const Duration(seconds: 2))
              .catchError((Object _) {}),
      ]);
      if (!mounted) return;
      if (!storage.onboardingDone) {
        // v1.0.16: the first launch shows the app-open ad here too (waits
        // a few seconds at most for it to load), then the onboarding.
        await FirstOpenAdFlow.splash(ads, () => _go(Routes.onboarding));
        return;
      }
      // No app-open ad when the app was opened to show a file.
      final incoming = IncomingFilesService.maybe;
      await incoming?.refresh();
      if (ads != null && !(incoming?.busy ?? false)) {
        try {
          await ads.coldStart();
        } catch (_) {}
      }
      _go(Routes.shell);
    } catch (e) {
      // Never stay stuck on the splash.
      debugPrint('Splash: $e');
      _go(Routes.shell);
    }
  }

  void _go(String route) {
    if (!mounted || _leaving) return;
    _leaving = true;
    Get.offAllNamed(route);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const logo = 144.0;
    return Scaffold(
      backgroundColor: t.paper,
      body: Semantics(
        label: '${AppStrings.appName}. Loading',
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final breath = math.sin(_breath.value * math.pi) * 0.06;
            return Stack(
              fit: StackFit.expand,
              children: [
                // Soft brand glow and sparkles behind the logo.
                ExcludeSemantics(
                  child: CustomPaint(
                    painter: _GlowPainter(
                      glow: _glow.value,
                      sparks: _sparks.value,
                      colors: [t.signal, t.brandEnd, t.aiAccent],
                      dark: dark,
                    ),
                  ),
                ),
                // The logo stays exactly where the native splash put it.
                Center(
                  child: Transform.scale(
                    scale: 1 + breath,
                    child: ExcludeSemantics(
                      child: _Sweep(
                        progress: _sweep.value,
                        child: Image.asset(
                          AppImages.logo,
                          width: logo,
                          height: logo,
                          filterQuality: FilterQuality.medium,
                        ),
                      ),
                    ),
                  ),
                ),
                // Name and tagline below the logo.
                Align(
                  alignment: Alignment.center,
                  child: Padding(
                    padding: const EdgeInsets.only(top: logo + 92),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _StaggeredName(
                          text: AppStrings.appName,
                          progress: _c.value,
                          style: tt.headlineMedium!.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: t.ink,
                          ),
                          accent: t.signal,
                        ),
                        const SizedBox(height: AppSpace.s),
                        Opacity(
                          opacity: _tagline.value,
                          child: Transform.translate(
                            offset: Offset(0, 8 * (1 - _tagline.value)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpace.page,
                              ),
                              child: Text(
                                'Read, scan and understand documents',
                                textAlign: TextAlign.center,
                                style: tt.bodyMedium!.copyWith(
                                  color: t.secondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// "DocuAI" revealed letter by letter (fade + rise), "AI" in the accent.
class _StaggeredName extends StatelessWidget {
  const _StaggeredName({
    required this.text,
    required this.progress,
    required this.style,
    required this.accent,
  });
  final String text;
  final double progress;
  final TextStyle style;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    const start = 0.28, end = 0.72;
    final n = text.length;
    final step = (end - start) / (n + 2);
    final aiFrom = text.endsWith('AI') ? n - 2 : n;
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < n; i++)
            Builder(
              builder: (_) {
                final a = Curves.easeOutBack.transform(
                  ((progress - start - i * step) / (step * 3)).clamp(0.0, 1.0),
                );
                return Opacity(
                  opacity: a.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, 14 * (1 - a)),
                    child: Text(
                      text[i],
                      style:
                          i >= aiFrom ? style.copyWith(color: accent) : style,
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// A diagonal light band that crosses the child once ([progress] 0..1).
class _Sweep extends StatelessWidget {
  const _Sweep({required this.progress, required this.child});
  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (progress <= 0 || progress >= 1) return child;
    final x = -1.0 + progress * 3.0; // band travels from -1 to 2
    return ShaderMask(
      blendMode: BlendMode.srcATop,
      shaderCallback:
          (r) => LinearGradient(
            begin: Alignment(x - 1, -1),
            end: Alignment(x + 1, 1),
            colors: const [
              Color(0x00FFFFFF),
              Color(0x00FFFFFF),
              Color(0x73FFFFFF),
              Color(0x00FFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: const [0, 0.42, 0.5, 0.58, 1],
          ).createShader(r),
      child: child,
    );
  }
}

/// Radial brand glow behind the logo plus sparkles drifting outwards.
class _GlowPainter extends CustomPainter {
  _GlowPainter({
    required this.glow,
    required this.sparks,
    required this.colors,
    required this.dark,
  });
  final double glow;
  final double sparks;
  final List<Color> colors;
  final bool dark;

  static final _seeds = List.generate(22, (i) {
    final r = math.Random(7 + i * 13);
    return (
      angle: r.nextDouble() * math.pi * 2,
      dist: 0.55 + r.nextDouble() * 0.7,
      size: 1.6 + r.nextDouble() * 2.6,
      delay: r.nextDouble() * 0.35,
      color: i % 3,
    );
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (glow <= 0 && sparks <= 0) return;
    final c = size.center(Offset.zero);
    final base = math.min(size.width, size.height);
    // Glow: two overlapping soft discs (indigo / violet / teal).
    final radius = base * (0.22 + 0.2 * glow);
    final alpha = (dark ? 0.42 : 0.26) * glow;
    for (var i = 0; i < 3; i++) {
      final a = i * 2.1 + glow * 0.9;
      final o = Offset(math.cos(a), math.sin(a)) * (base * 0.035);
      canvas.drawCircle(
        c + o,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              colors[i].withValues(alpha: alpha),
              colors[i].withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: c + o, radius: radius)),
      );
    }
    // Sparkles.
    for (final s in _seeds) {
      final p = ((sparks - s.delay) / (1 - s.delay)).clamp(0.0, 1.0);
      if (p <= 0) continue;
      final d =
          base * 0.12 + base * 0.32 * s.dist * Curves.easeOut.transform(p);
      final pos = c + Offset(math.cos(s.angle), math.sin(s.angle)) * d;
      final fade = math.sin(p * math.pi);
      final paint =
          Paint()..color = colors[s.color].withValues(alpha: 0.85 * fade);
      _star(canvas, pos, s.size * (0.6 + 0.6 * fade), paint);
    }
  }

  void _star(Canvas canvas, Offset p, double r, Paint paint) {
    final path =
        Path()
          ..moveTo(p.dx, p.dy - r * 2)
          ..quadraticBezierTo(p.dx, p.dy, p.dx + r * 2, p.dy)
          ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy + r * 2)
          ..quadraticBezierTo(p.dx, p.dy, p.dx - r * 2, p.dy)
          ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy - r * 2)
          ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_GlowPainter o) =>
      o.glow != glow || o.sparks != sparks || o.dark != dark;
}
