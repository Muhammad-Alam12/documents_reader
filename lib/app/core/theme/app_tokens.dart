import 'package:flutter/material.dart';

/// The semantic colour tokens of DocuAI (v1.0.20 "Ink & Paper"): a warm
/// paper page (or deep green-black at night), white cards with hairline
/// outlines, one deep teal ink accent, and a saffron marker for AI.
///
/// Screens read colours from here (or from the [ColorScheme] built from it),
/// never from raw hex values. Every text/background pair used for body text
/// meets WCAG AA (4.5:1) in both themes; see test/theme_contrast_test.dart.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.paper,
    required this.surface,
    required this.subtle,
    required this.elevated,
    required this.ink,
    required this.secondary,
    required this.border,
    required this.signal,
    required this.signalPressed,
    required this.onSignal,
    required this.signalTint,
    required this.aiAccent,
    required this.aiInk,
    required this.aiTint,
    required this.success,
    required this.successTint,
    required this.warning,
    required this.warningTint,
    required this.error,
    required this.onError,
    required this.errorTint,
    required this.toastBackground,
    required this.toastForeground,
    required this.scrim,
    required this.navBar,
    required this.dialog,
    required this.mutedOnTint,
    required this.heroStart,
    required this.heroEnd,
    required this.brandEnd,
    required this.onHero,
    required this.onHeroMuted,
    required this.favorite,
    required this.filePdf,
    required this.fileWord,
    required this.fileSheet,
    required this.fileSlide,
    required this.fileImage,
    required this.fileText,
    required this.fileEbook,
  });

  /// App background.
  final Color paper;

  /// Cards, sheets, dialogs, fields.
  final Color surface;

  /// Quiet fills: chips, thumbnails' frame, skeletons, code.
  final Color subtle;

  /// Raised surfaces in dark mode (menus); equals [surface] in light.
  final Color elevated;

  /// Primary text and icons.
  final Color ink;

  /// Metadata, supporting text, inactive icons.
  final Color secondary;

  /// Hairlines and card outlines.
  final Color border;

  /// The indigo accent: primary actions, selection, focus.
  final Color signal;

  /// Deeper indigo (pressed, hero buttons' label).
  final Color signalPressed;

  /// Label on filled indigo.
  final Color onSignal;

  /// Indigo wash behind selected rows, chips and icon badges.
  final Color signalTint;

  /// AI marker (badge gradient end). Never used for long text.
  final Color aiAccent;

  /// AI colour for icons and short labels with text-level contrast.
  final Color aiInk;

  final Color aiTint;

  final Color success;

  final Color successTint;

  final Color warning;

  final Color warningTint;

  final Color error;

  final Color onError;

  final Color errorTint;

  final Color toastBackground;

  final Color toastForeground;

  final Color scrim;

  /// Bottom navigation bar background (lavender-tinted).
  final Color navBar;

  /// Dialog background (lavender-tinted).
  final Color dialog;

  /// Supporting text and inactive icons on the lavender nav bar and dialogs.
  final Color mutedOnTint;

  /// Start of the indigo hero gradients.
  final Color heroStart;

  /// End of the AI hero gradient (teal).
  final Color heroEnd;

  /// End of the brand hero gradient (violet).
  final Color brandEnd;

  /// Text and icons on a hero gradient.
  final Color onHero;

  /// Supporting text on a hero gradient.
  final Color onHeroMuted;

  /// Star of a favourite document (icon only, paired with a label).
  final Color favorite;

  /// File family colours (icons and storage bar); the same in both themes.
  final Color filePdf;

  final Color fileWord;

  final Color fileSheet;

  final Color fileSlide;

  final Color fileImage;

  final Color fileText;

  final Color fileEbook;

  static const light = AppTokens(
    paper: Color(0xFFF6F4EF),
    surface: Color(0xFFFFFFFF),
    subtle: Color(0xFFEFEBE3),
    elevated: Color(0xFFFFFFFF),
    ink: Color(0xFF1A1D1C),
    secondary: Color(0xFF5F6461),
    border: Color(0xFFE5E0D6),
    signal: Color(0xFF0A6B66),
    signalPressed: Color(0xFF064E4A),
    onSignal: Color(0xFFFFFFFF),
    signalTint: Color(0xFFDFEFEC),
    aiAccent: Color(0xFFF0A132),
    aiInk: Color(0xFF8A5300),
    aiTint: Color(0xFFFCF0DA),
    success: Color(0xFF15803D),
    successTint: Color(0xFFE7F6EC),
    warning: Color(0xFFB45309),
    warningTint: Color(0xFFFEF3E2),
    error: Color(0xFFC81E1E),
    onError: Color(0xFFFFFFFF),
    errorTint: Color(0xFFFDECEC),
    toastBackground: Color(0xFF1E2423),
    toastForeground: Color(0xFFFFFFFF),
    scrim: Color(0x8A000000),
    navBar: Color(0xFFFBF9F5),
    dialog: Color(0xFFFFFFFF),
    mutedOnTint: Color(0xFF565B58),
    heroStart: Color(0xFF0A6B66),
    heroEnd: Color(0xFF13403D),
    brandEnd: Color(0xFFF0A132),
    onHero: Color(0xFFFFFFFF),
    onHeroMuted: Color(0xDEFFFFFF),
    favorite: Color(0xFFF5A524),
    filePdf: Color(0xFFE5484D),
    fileWord: Color(0xFF2F6FED),
    fileSheet: Color(0xFF16A34A),
    fileSlide: Color(0xFFF97316),
    fileImage: Color(0xFF8B5CF6),
    fileText: Color(0xFF64748B),
    fileEbook: Color(0xFF0EA5E9),
  );

  static const dark = AppTokens(
    paper: Color(0xFF0F1312),
    surface: Color(0xFF181D1C),
    subtle: Color(0xFF212826),
    elevated: Color(0xFF232A28),
    ink: Color(0xFFEDF1EF),
    secondary: Color(0xFF9AA4A0),
    border: Color(0xFF29312F),
    signal: Color(0xFF5CC9BE),
    signalPressed: Color(0xFF8FDDD5),
    onSignal: Color(0xFF00211F),
    signalTint: Color(0xFF15302D),
    aiAccent: Color(0xFFF5B657),
    aiInk: Color(0xFFF5B657),
    aiTint: Color(0xFF33270F),
    success: Color(0xFF4ADE80),
    successTint: Color(0xFF15291D),
    warning: Color(0xFFFBBF24),
    warningTint: Color(0xFF33270F),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorTint: Color(0xFF3A1A1A),
    toastBackground: Color(0xFF28302E),
    toastForeground: Color(0xFFFFFFFF),
    scrim: Color(0x8A000000),
    navBar: Color(0xFF141918),
    dialog: Color(0xFF1E2523),
    mutedOnTint: Color(0xFF9AA4A0),
    heroStart: Color(0xFF0E5D58),
    heroEnd: Color(0xFF0F2E2C),
    brandEnd: Color(0xFFF0A132),
    onHero: Color(0xFFFFFFFF),
    onHeroMuted: Color(0xDEFFFFFF),
    favorite: Color(0xFFF5A524),
    filePdf: Color(0xFFE5484D),
    fileWord: Color(0xFF2F6FED),
    fileSheet: Color(0xFF16A34A),
    fileSlide: Color(0xFFF97316),
    fileImage: Color(0xFF8B5CF6),
    fileText: Color(0xFF64748B),
    fileEbook: Color(0xFF0EA5E9),
  );

  static AppTokens of(BuildContext context) =>
      Theme.of(context).extension<AppTokens>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  /// Colour of a file family ('pdf', 'word', …; see DocKind).
  Color fileColor(String kind) => switch (kind) {
    'pdf' => filePdf,
    'word' => fileWord,
    'sheet' => fileSheet,
    'slide' => fileSlide,
    'image' => fileImage,
    'ebook' => fileEbook,
    _ => fileText,
  };

  /// The AI hero gradient (indigo to teal).
  LinearGradient get aiGradient => LinearGradient(
    colors: [heroStart, heroEnd],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// The brand hero gradient (indigo to violet).
  LinearGradient get brandGradient => LinearGradient(
    colors: [heroStart, brandEnd],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  @override
  AppTokens copyWith({
    Color? paper,
    Color? surface,
    Color? subtle,
    Color? elevated,
    Color? ink,
    Color? secondary,
    Color? border,
    Color? signal,
    Color? signalPressed,
    Color? onSignal,
    Color? signalTint,
    Color? aiAccent,
    Color? aiInk,
    Color? aiTint,
    Color? success,
    Color? successTint,
    Color? warning,
    Color? warningTint,
    Color? error,
    Color? onError,
    Color? errorTint,
    Color? toastBackground,
    Color? toastForeground,
    Color? scrim,
    Color? navBar,
    Color? dialog,
    Color? mutedOnTint,
    Color? heroStart,
    Color? heroEnd,
    Color? brandEnd,
    Color? onHero,
    Color? onHeroMuted,
    Color? favorite,
    Color? filePdf,
    Color? fileWord,
    Color? fileSheet,
    Color? fileSlide,
    Color? fileImage,
    Color? fileText,
    Color? fileEbook,
  }) => AppTokens(
    paper: paper ?? this.paper,
    surface: surface ?? this.surface,
    subtle: subtle ?? this.subtle,
    elevated: elevated ?? this.elevated,
    ink: ink ?? this.ink,
    secondary: secondary ?? this.secondary,
    border: border ?? this.border,
    signal: signal ?? this.signal,
    signalPressed: signalPressed ?? this.signalPressed,
    onSignal: onSignal ?? this.onSignal,
    signalTint: signalTint ?? this.signalTint,
    aiAccent: aiAccent ?? this.aiAccent,
    aiInk: aiInk ?? this.aiInk,
    aiTint: aiTint ?? this.aiTint,
    success: success ?? this.success,
    successTint: successTint ?? this.successTint,
    warning: warning ?? this.warning,
    warningTint: warningTint ?? this.warningTint,
    error: error ?? this.error,
    onError: onError ?? this.onError,
    errorTint: errorTint ?? this.errorTint,
    toastBackground: toastBackground ?? this.toastBackground,
    toastForeground: toastForeground ?? this.toastForeground,
    scrim: scrim ?? this.scrim,
    navBar: navBar ?? this.navBar,
    dialog: dialog ?? this.dialog,
    mutedOnTint: mutedOnTint ?? this.mutedOnTint,
    heroStart: heroStart ?? this.heroStart,
    heroEnd: heroEnd ?? this.heroEnd,
    brandEnd: brandEnd ?? this.brandEnd,
    onHero: onHero ?? this.onHero,
    onHeroMuted: onHeroMuted ?? this.onHeroMuted,
    favorite: favorite ?? this.favorite,
    filePdf: filePdf ?? this.filePdf,
    fileWord: fileWord ?? this.fileWord,
    fileSheet: fileSheet ?? this.fileSheet,
    fileSlide: fileSlide ?? this.fileSlide,
    fileImage: fileImage ?? this.fileImage,
    fileText: fileText ?? this.fileText,
    fileEbook: fileEbook ?? this.fileEbook,
  );

  @override
  AppTokens lerp(ThemeExtension<AppTokens>? other, double t) {
    if (other is! AppTokens) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppTokens(
      paper: l(paper, other.paper),
      surface: l(surface, other.surface),
      subtle: l(subtle, other.subtle),
      elevated: l(elevated, other.elevated),
      ink: l(ink, other.ink),
      secondary: l(secondary, other.secondary),
      border: l(border, other.border),
      signal: l(signal, other.signal),
      signalPressed: l(signalPressed, other.signalPressed),
      onSignal: l(onSignal, other.onSignal),
      signalTint: l(signalTint, other.signalTint),
      aiAccent: l(aiAccent, other.aiAccent),
      aiInk: l(aiInk, other.aiInk),
      aiTint: l(aiTint, other.aiTint),
      success: l(success, other.success),
      successTint: l(successTint, other.successTint),
      warning: l(warning, other.warning),
      warningTint: l(warningTint, other.warningTint),
      error: l(error, other.error),
      onError: l(onError, other.onError),
      errorTint: l(errorTint, other.errorTint),
      toastBackground: l(toastBackground, other.toastBackground),
      toastForeground: l(toastForeground, other.toastForeground),
      scrim: l(scrim, other.scrim),
      navBar: l(navBar, other.navBar),
      dialog: l(dialog, other.dialog),
      mutedOnTint: l(mutedOnTint, other.mutedOnTint),
      heroStart: l(heroStart, other.heroStart),
      heroEnd: l(heroEnd, other.heroEnd),
      brandEnd: l(brandEnd, other.brandEnd),
      onHero: l(onHero, other.onHero),
      onHeroMuted: l(onHeroMuted, other.onHeroMuted),
      favorite: l(favorite, other.favorite),
      filePdf: l(filePdf, other.filePdf),
      fileWord: l(fileWord, other.fileWord),
      fileSheet: l(fileSheet, other.fileSheet),
      fileSlide: l(fileSlide, other.fileSlide),
      fileImage: l(fileImage, other.fileImage),
      fileText: l(fileText, other.fileText),
      fileEbook: l(fileEbook, other.fileEbook),
    );
  }
}

/// Shorthand: `context.tokens.signal`.
extension AppTokensContext on BuildContext {
  AppTokens get tokens => AppTokens.of(this);
}

/// Spacing scale (dp). Use these instead of ad-hoc numbers.
class AppSpace {
  AppSpace._();
  static const double xs = 4,
      s = 8,
      m = 12,
      l = 16,
      xl = 20,
      xxl = 24,
      x3 = 32,
      x4 = 40;

  /// Horizontal page gutter.
  static const double page = 20;

  /// Content never stretches wider than this on tablets / landscape.
  static const double maxContentWidth = 720;
}

/// Corner radii.
class AppRadius {
  AppRadius._();

  /// Chips and small badges.
  static const double sm = 10;

  /// Icon badges and toasts.
  static const double md = 12;

  /// Cards, fields and list rows.
  static const double lg = 16;

  /// Buttons.
  static const double button = 14;

  /// Hero cards.
  static const double hero = 22;

  /// Bottom sheets (top corners).
  static const double sheet = 24;

  static const smAll = BorderRadius.all(Radius.circular(sm));
  static const mdAll = BorderRadius.all(Radius.circular(md));
  static const lgAll = BorderRadius.all(Radius.circular(lg));
  static const heroAll = BorderRadius.all(Radius.circular(hero));
}

/// Stroke widths.
class AppStroke {
  AppStroke._();
  static const double hairline = 1;
  static const double focus = 2;
}

/// Elevation: cards are flat with a hairline outline; shadows are reserved
/// for floating layers (menus, toasts).
class AppElevation {
  AppElevation._();
  static const double flat = 0;
  static const double floating = 3;
}

/// Minimum touch target.
const double kTouchTarget = 48;
