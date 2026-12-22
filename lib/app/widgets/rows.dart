import 'package:flutter/material.dart';

import '../core/theme/app_tokens.dart';

/// Settings row with a leading outlined icon, a plain name, optional
/// supporting text and a trailing control that says what a tap does.
class SettingsRow extends StatelessWidget {
  /// Opens another screen or sheet (chevron).
  const SettingsRow.navigation({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.destructive = false,
  }) : value = null,
       trailing = null,
       iconColor = null;

  /// Shows the current value on the right; tap to change it.
  const SettingsRow.value({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    this.subtitle,
    required this.onTap,
  }) : trailing = null,
       destructive = false,
       iconColor = null;

  /// Runs an action (no chevron), optionally with a custom trailing widget.
  const SettingsRow.action({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.trailing,
    this.destructive = false,
    this.iconColor,
  }) : value = null;

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? value;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool destructive;

  /// Status colour for the leading icon (paired with text, never alone).
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final color = destructive ? t.error : null;
    final valueText =
        value == null
            ? null
            : Text(
              value!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodyMedium!.copyWith(color: t.secondary),
            );
    return ListTile(
      leading: Icon(icon, color: color ?? iconColor),
      title: Text(title, style: TextStyle(color: color)),
      // A long value goes under the title instead of squeezing it.
      subtitle:
          subtitle != null || valueText != null
              ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (valueText != null) valueText,
                  if (subtitle != null) Text(subtitle!),
                ],
              )
              : null,
      // Rows read as plain list items; the value under the title says
      // what a tap changes.
      trailing: trailing,
      onTap: onTap,
    );
  }
}

/// On/off setting.
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    secondary: Icon(icon),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    value: value,
    onChanged: onChanged,
  );
}

/// One choice of a radio group (wrap rows in a [RadioGroup]).
class SettingsRadioRow<T> extends StatelessWidget {
  const SettingsRadioRow({
    super.key,
    required this.value,
    required this.title,
    this.icon,
    this.subtitle,
  });
  final T value;
  final String title;
  final String? subtitle;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => RadioListTile<T>(
    value: value,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    secondary: icon == null ? null : Icon(icon),
    controlAffinity: ListTileControlAffinity.trailing,
  );
}

/// A feature glyph on a soft wash of its colour (rounded square), as on the
/// action cards.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.color, this.size = 22});
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.tokens.signal;
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.1),
        borderRadius: AppRadius.mdAll,
      ),
      child: Icon(icon, color: c, size: size),
    );
  }
}
