import 'package:flutter/material.dart';

import '../core/theme/app_tokens.dart';
import 'rows.dart';

/// A feature shortcut: a tinted icon badge, a bold name and one quiet line,
/// on a white card (Home actions, AI tools, PDF tools).
class ActionCard extends StatelessWidget {
  /// Tile height that fits icon + two text lines at the current text scale.
  static double extent(BuildContext context, {int subLines = 1}) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return 90 + (38 + 17.0 * (subLines - 1)) * scale.clamp(1.0, 2.0);
  }

  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback onTap;
  final Color? color;

  /// Lines the supporting text may take (1 on Home, 2 for tools).
  final int subLines;
  const ActionCard({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.sub,
    this.color,
    this.subLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: sub == null ? label : '$label, $sub',
      excludeSemantics: true,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBadge(icon, color: color),
                const SizedBox(height: AppSpace.m),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
                ),
                if (sub != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub!,
                    maxLines: subLines,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Grid of [ActionCard]s. Three columns where labels fit, otherwise two
/// (narrow phones, large text); rows grow with the text size so labels
/// never clip.
class ActionGrid extends StatelessWidget {
  const ActionGrid({
    super.key,
    required this.children,
    this.columns = 3,
    this.subLines = 1,
  });
  final List<Widget> children;
  final int columns;
  final int subLines;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      // Width a column needs at 1× text for a label like "Image to text".
      const minColumn = 112.0;
      var n = columns;
      while (n > 2 && (box.maxWidth - 10 * (n - 1)) / n / scale < minColumn) {
        n--;
      }
      return GridView(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: n,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          mainAxisExtent: ActionCard.extent(context, subLines: subLines),
        ),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: children,
      );
    },
  );
}

/// Gradient banner with a white title, a line of explanation and an
/// optional action (Home "AI Assistant", Scan, AI tab).
class HeroCard extends StatelessWidget {
  const HeroCard({
    super.key,
    required this.title,
    required this.message,
    this.gradient,
    this.action,
    this.leading,
    this.onTap,
  });

  final String title;
  final String message;

  /// Defaults to the AI gradient (indigo to teal).
  final Gradient? gradient;

  /// Trailing widget (e.g. a white "Open" button or an arrow).
  final Widget? action;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final body = Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 14)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: tt.titleMedium!.copyWith(
                    color: t.onHero,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  message,
                  style: tt.bodyMedium!.copyWith(
                    color: t.onHeroMuted,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          if (action != null) ...[const SizedBox(width: AppSpace.m), action!],
        ],
      ),
    );
    return Material(
      borderRadius: AppRadius.heroAll,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(gradient: gradient ?? t.aiGradient),
        child: onTap == null ? body : InkWell(onTap: onTap, child: body),
      ),
    );
  }
}

/// White filled button for use on a [HeroCard].
class HeroButton extends StatelessWidget {
  const HeroButton(this.label, {super.key, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: t.onHero,
        foregroundColor: AppTokens.light.signalPressed,
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}
