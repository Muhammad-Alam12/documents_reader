// WCAG 2.x contrast checks for the design tokens, both themes.
// Body text pairs must reach 4.5:1; large text, icons and focus/selection
// indicators 3:1.
import 'dart:math' as math;

import 'package:docu_ai/app/core/theme/app_theme.dart';
import 'package:docu_ai/app/core/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _channel(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

double contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  for (final (name, t) in [
    ('light', AppTokens.light),
    ('dark', AppTokens.dark),
  ]) {
    group('$name tokens', () {
      final body = <String, (Color, Color)>{
        'ink on paper': (t.ink, t.paper),
        'ink on surface': (t.ink, t.surface),
        'ink on subtle': (t.ink, t.subtle),
        'ink on elevated': (t.ink, t.elevated),
        'ink on signal tint (selected rows)': (t.ink, t.signalTint),
        'ink on error tint (banners)': (t.ink, t.errorTint),
        'ink on warning tint (banners)': (t.ink, t.warningTint),
        'ink on success tint': (t.ink, t.successTint),
        'secondary on paper (metadata)': (t.secondary, t.paper),
        'secondary on surface (metadata)': (t.secondary, t.surface),
        'secondary on subtle': (t.secondary, t.subtle),
        'on-signal on signal (primary button)': (t.onSignal, t.signal),
        'on-signal on signal pressed': (t.onSignal, t.signalPressed),
        'signal on surface (text buttons)': (t.signal, t.surface),
        'signal on paper (text buttons)': (t.signal, t.paper),
        'on-error on error (destructive button, error toast)': (
          t.onError,
          t.error,
        ),
        'error on surface (destructive rows)': (t.error, t.surface),
        'error on paper': (t.error, t.paper),
        'success on surface': (t.success, t.surface),
        'warning on surface': (t.warning, t.surface),
        'AI label on surface': (t.aiInk, t.surface),
        'AI label on paper': (t.aiInk, t.paper),
        'toast text on toast': (t.toastForeground, t.toastBackground),
        'ink on nav bar': (t.ink, t.navBar),
        'muted text on nav bar (idle tabs)': (t.mutedOnTint, t.navBar),
        'ink on dialog': (t.ink, t.dialog),
        'muted text on dialog (dialog body)': (t.mutedOnTint, t.dialog),
        'signal on dialog (dialog text buttons)': (t.signal, t.dialog),
        'hero text on hero gradient start': (t.onHero, t.heroStart),
      };
      body.forEach((what, pair) {
        test('$what ≥ 4.5', () {
          final r = contrast(pair.$1, pair.$2);
          expect(r, greaterThanOrEqualTo(4.5), reason: '$what is $r');
        });
      });

      final large = <String, (Color, Color)>{
        'signal on subtle (selected thumbnail frame)': (t.signal, t.subtle),
        'secondary icons on signal tint': (t.secondary, t.signalTint),
        'signal on signal tint (selected icon)': (t.signal, t.signalTint),
        'error icon on error tint': (t.error, t.errorTint),
        'warning icon on warning tint': (t.warning, t.warningTint),
        'success icon on success tint': (t.success, t.successTint),
        'signal focus outline on paper': (t.signal, t.paper),
        'signal focus outline on surface': (t.signal, t.surface),
        'AI accent icon on surface': (t.aiInk, t.surface),
      };
      large.forEach((what, pair) {
        test('$what ≥ 3', () {
          final r = contrast(pair.$1, pair.$2);
          expect(r, greaterThanOrEqualTo(3.0), reason: '$what is $r');
        });
      });
    });
  }

  test('themes carry their tokens and a matching scheme', () {
    for (final (theme, t) in [
      (AppTheme.light(), AppTokens.light),
      (AppTheme.dark(), AppTokens.dark),
    ]) {
      expect(theme.extension<AppTokens>(), t);
      expect(theme.colorScheme.primary, t.signal);
      expect(theme.colorScheme.onPrimary, t.onSignal);
      expect(theme.colorScheme.surface, t.surface);
      expect(theme.scaffoldBackgroundColor, t.paper);
      final meta = theme.textTheme.bodySmall!;
      expect(meta.fontSize, greaterThanOrEqualTo(12));
      expect(meta.color, t.secondary);
      // Page titles: heavy platform sans in ink.
      expect(theme.textTheme.headlineMedium!.fontFamily, isNot('serif'));
      expect(theme.textTheme.headlineMedium!.fontWeight, FontWeight.w800);
      expect(theme.textTheme.headlineMedium!.color, t.ink);
      expect(theme.appBarTheme.titleTextStyle, theme.textTheme.headlineMedium);
      expect(theme.textTheme.labelLarge!.fontWeight, FontWeight.w600);
    }
  });
}
