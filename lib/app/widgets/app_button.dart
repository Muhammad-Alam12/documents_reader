import 'package:flutter/material.dart';

import '../core/theme/app_tokens.dart';

enum AppButtonVariant { primary, secondary, tertiary, destructive }

/// The app's button. 48dp tall, verb labels, optional leading icon, a
/// loading state that keeps its width, and a disabled state when
/// [onPressed] is null.
class AppButton extends StatelessWidget {
  const AppButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.variant = AppButtonVariant.primary,
    this.loading = false,
    this.expand = false,
  });

  const AppButton.primary(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = AppButtonVariant.primary;

  const AppButton.secondary(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = AppButtonVariant.secondary;

  const AppButton.tertiary(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = AppButtonVariant.tertiary;

  const AppButton.destructive(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = AppButtonVariant.destructive;

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final AppButtonVariant variant;
  final bool loading;

  /// Fill the available width.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 20),
          const SizedBox(width: AppSpace.s),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
    // The label stays in the layout (invisible) so the width never jumps.
    final child =
        loading
            ? Stack(
              alignment: Alignment.center,
              children: [
                Opacity(opacity: 0, child: content),
                SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: switch (variant) {
                      AppButtonVariant.primary => t.onSignal,
                      AppButtonVariant.destructive => t.onError,
                      _ => t.signal,
                    },
                  ),
                ),
              ],
            )
            : content;
    final action = loading ? null : onPressed;
    final button = switch (variant) {
      AppButtonVariant.primary => FilledButton(
        onPressed: action,
        style:
            loading
                ? FilledButton.styleFrom(
                  disabledBackgroundColor: t.signal,
                  disabledForegroundColor: t.onSignal,
                )
                : null,
        child: child,
      ),
      AppButtonVariant.secondary => OutlinedButton(
        onPressed: action,
        child: child,
      ),
      AppButtonVariant.tertiary => TextButton(onPressed: action, child: child),
      AppButtonVariant.destructive => FilledButton(
        onPressed: action,
        style: FilledButton.styleFrom(
          backgroundColor: t.error,
          foregroundColor: t.onError,
          disabledBackgroundColor: loading ? t.error : null,
          disabledForegroundColor: loading ? t.onError : null,
        ),
        child: child,
      ),
    };
    return Semantics(
      button: true,
      enabled: action != null,
      label: loading ? '$label, in progress' : null,
      excludeSemantics: loading,
      child: expand ? SizedBox(width: double.infinity, child: button) : button,
    );
  }
}

/// Icon-only control: 48dp hit area, tooltip and semantic label required.
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.selectedIcon,
    this.color,
    this.filled = false,
    this.size = 24,
  });

  final IconData icon;
  final IconData? selectedIcon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? color;

  /// Signal-filled round button (e.g. the chat Send button).
  final bool filled;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final glyph = Icon(
      selected ? (selectedIcon ?? icon) : icon,
      size: size,
      color: filled ? null : (selected ? t.signal : color),
    );
    final button =
        filled
            ? IconButton.filled(
              tooltip: tooltip,
              onPressed: onPressed,
              style: IconButton.styleFrom(
                backgroundColor: t.signal,
                foregroundColor: t.onSignal,
                disabledBackgroundColor: t.subtle,
                disabledForegroundColor: t.secondary,
              ),
              icon: glyph,
            )
            : IconButton(
              tooltip: tooltip,
              onPressed: onPressed,
              isSelected: selected,
              icon: glyph,
            );
    return Semantics(
      label: tooltip,
      selected: selected,
      button: true,
      excludeSemantics: true,
      enabled: onPressed != null,
      onTap: onPressed,
      child: button,
    );
  }
}
