import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/material.dart';

import 'app_tokens.dart';
import 'app_typography.dart';

/// Builds the light and dark [ThemeData] from [AppTokens]. Component themes
/// live here so screens rarely need to style a widget themselves.
///
/// The scheme is Material 3's indigo seed scheme with the token colours on
/// top, so containers the tokens do not name (navigation bar, dialogs,
/// segmented buttons, menus) keep Material's quiet lavender tones.
class AppTheme {
  AppTheme._();

  static ThemeData light() => build(AppTokens.light, Brightness.light);
  static ThemeData dark() => build(AppTokens.dark, Brightness.dark);

  static ColorScheme scheme(AppTokens t, Brightness b) => ColorScheme.fromSeed(
    seedColor: AppTokens.light.signal,
    brightness: b,
  ).copyWith(
    primary: t.signal,
    onPrimary: t.onSignal,
    tertiary: t.aiInk,
    tertiaryContainer: t.aiTint,
    onTertiaryContainer: t.ink,
    error: t.error,
    onError: t.onError,
    errorContainer: t.errorTint,
    onErrorContainer: t.ink,
    surface: t.surface,
    onSurface: t.ink,
    onSurfaceVariant: t.secondary,
    outlineVariant: t.border,
    scrim: t.scrim,
    inverseSurface: t.toastBackground,
    onInverseSurface: t.toastForeground,
    surfaceTint: const Color(0x00000000),
  );

  static ThemeData build(AppTokens t, Brightness b) {
    final cs = scheme(t, b);
    // Roles on top of Material's typography, all in the bundled
    // interface font (Plus Jakarta Sans), including roles AppType leaves
    // unset (display*, headlineLarge, titles of system dialogs…).
    final platform = Typography.material2021();
    final text = (b == Brightness.dark ? platform.white : platform.black)
        .merge(AppType.textTheme(t))
        .apply(fontFamily: AppType.family);
    final hairline = BorderSide(color: t.border);
    const buttonSize = Size(0, 46);
    const buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.button)),
    );
    const cardShape = RoundedRectangleBorder(borderRadius: AppRadius.lgAll);
    OutlineInputBorder field(BorderSide side) =>
        OutlineInputBorder(borderRadius: AppRadius.lgAll, borderSide: side);
    final label = text.labelLarge!;

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      fontFamily: AppType.family,
      colorScheme: cs,
      extensions: [t],
      scaffoldBackgroundColor: t.paper,
      canvasColor: t.paper,
      textTheme: text,
      dividerColor: t.border,
      dividerTheme: DividerThemeData(
        color: t.border,
        thickness: AppStroke.hairline,
        space: AppStroke.hairline,
      ),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: t.paper,
        surfaceTintColor: const Color(0x00000000),
        foregroundColor: t.ink,
        iconTheme: IconThemeData(color: t.ink),
        actionsIconTheme: IconThemeData(color: t.ink),
        titleTextStyle: text.headlineMedium,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        elevation: 0,
        backgroundColor: t.navBar,
        surfaceTintColor: const Color(0x00000000),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            size: 24,
            color:
                s.contains(WidgetState.selected)
                    ? cs.onSecondaryContainer
                    : t.mutedOnTint,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => text.labelMedium!.copyWith(
            fontSize: 12.5,
            color: s.contains(WidgetState.selected) ? t.ink : t.mutedOnTint,
            fontWeight: FontWeight.w500,
            // Slightly tight so "Documents" stays on one line on 360dp
            // phones at the 1.15× label cap.
            letterSpacing: -0.3,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: buttonSize,
          shape: buttonShape,
          textStyle: label,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: buttonSize,
          shape: buttonShape,
          textStyle: label,
          foregroundColor: t.signal,
          side: BorderSide(color: cs.outline),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, kTouchTarget),
          textStyle: label,
          foregroundColor: t.signal,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size.square(kTouchTarget),
          foregroundColor: t.ink,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: cs.primaryContainer,
        foregroundColor: cs.onPrimaryContainer,
        extendedTextStyle: label,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: t.surface,
        surfaceTintColor: const Color(0x00000000),
        margin: EdgeInsets.zero,
        shape: cardShape.copyWith(side: hairline),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: t.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.l,
          vertical: 14,
        ),
        hintStyle: text.bodyLarge!.copyWith(color: t.secondary),
        prefixIconColor: t.secondary,
        suffixIconColor: t.secondary,
        border: field(hairline),
        enabledBorder: field(hairline),
        focusedBorder: field(BorderSide(color: t.signal, width: 2)),
        errorBorder: field(BorderSide(color: t.error)),
        focusedErrorBorder: field(BorderSide(color: t.error, width: 2)),
        errorStyle: text.bodySmall!.copyWith(color: t.error),
        errorMaxLines: 3,
      ),
      chipTheme: ChipThemeData(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.smAll),
        side: hairline,
        labelStyle: text.labelMedium!.copyWith(fontWeight: FontWeight.w500),
        showCheckmark: true,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: t.secondary,
        textColor: t.ink,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall!.copyWith(fontSize: 13.5),
        selectedTileColor: t.signalTint,
        selectedColor: t.ink,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: t.navBar,
        surfaceTintColor: const Color(0x00000000),
        textStyle: text.bodyLarge,
        labelTextStyle: WidgetStatePropertyAll(text.bodyLarge),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: t.signal,
        linearTrackColor: t.border,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: t.surface,
        modalBackgroundColor: t.surface,
        surfaceTintColor: const Color(0x00000000),
        showDragHandle: true,
        modalBarrierColor: t.scrim,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheet),
          ),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.dialog,
        surfaceTintColor: const Color(0x00000000),
        titleTextStyle: text.titleLarge!.copyWith(
          fontSize: 22,
          fontWeight: FontWeight.w400,
        ),
        contentTextStyle: text.bodyMedium!.copyWith(color: t.mutedOnTint),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: t.toastBackground,
        contentTextStyle: text.bodyMedium!.copyWith(color: t.toastForeground),
        actionTextColor: t.toastForeground,
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
