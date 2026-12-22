import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// Typography roles on the bundled interface font, Plus Jakarta Sans
/// (SIL OFL; weights 400/500/600/700/800 in assets/fonts/plus_jakarta_sans,
/// never fetched at runtime). Scripts it does not cover (Arabic, Urdu,
/// Devanagari, CJK…) fall back to the platform fonts glyph by glyph.
///
/// Page titles are heavy (w800) with slightly tightened spacing; everything
/// else keeps Material's calm weights.
class AppType {
  AppType._();

  /// Font family name declared in pubspec.yaml.
  static const family = 'PlusJakartaSans';

  /// Figures of equal width, for numbers that line up in columns (sheet
  /// cells, page counters, sizes).
  static const tabular = [FontFeature.tabularFigures()];

  static TextTheme textTheme(AppTokens t) {
    const base = TextStyle(
      fontFamily: family,
      leadingDistribution: TextLeadingDistribution.even,
    );
    final ink = base.copyWith(color: t.ink);
    final muted = base.copyWith(color: t.secondary);
    final heavy = ink.copyWith(fontWeight: FontWeight.w800);
    return TextTheme(
      // Page title (app bars of tab roots and pushed pages).
      headlineMedium: heavy.copyWith(
        fontSize: 22,
        height: 1.25,
        letterSpacing: -0.3,
      ),
      // Home headline ("Your documents, understood.").
      headlineSmall: heavy.copyWith(
        fontSize: 24,
        height: 1.25,
        letterSpacing: -0.4,
      ),
      // Dialog and sheet titles.
      titleLarge: ink.copyWith(
        fontSize: 20,
        height: 1.3,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      // Section heading.
      titleMedium: ink.copyWith(
        fontSize: 18,
        height: 1.3,
        fontWeight: FontWeight.w700,
      ),
      // Row titles.
      titleSmall: ink.copyWith(
        fontSize: 15,
        height: 1.35,
        fontWeight: FontWeight.w600,
      ),
      // Body.
      bodyLarge: ink.copyWith(fontSize: 16, height: 1.5),
      bodyMedium: ink.copyWith(fontSize: 14, height: 1.45),
      // Metadata: never below 12sp, always the secondary token.
      bodySmall: muted.copyWith(fontSize: 12.5, height: 1.4),
      // Button label.
      labelLarge: ink.copyWith(
        fontSize: 15,
        height: 1.2,
        fontWeight: FontWeight.w600,
      ),
      labelMedium: ink.copyWith(
        fontSize: 13,
        height: 1.25,
        fontWeight: FontWeight.w600,
      ),
      // Badges, overlines.
      labelSmall: muted.copyWith(
        fontSize: 12,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
      ),
    );
  }
}
