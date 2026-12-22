import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../core/constants/app_strings.dart';
import '../core/theme/app_icons.dart';
import '../core/theme/app_tokens.dart';
import 'app_button.dart';

/// Section heading with an optional text action ("See all").
class SectionHeader extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry padding;
  const SectionHeader(
    this.title, {
    super.key,
    this.action,
    this.onAction,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpace.xs,
      AppSpace.xxl,
      AppSpace.xs,
      AppSpace.xs,
    ),
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kTouchTarget),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          if (action != null)
            TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    ),
  );
}

enum StateKind { empty, loading, error, success }

/// Empty, loading, error and success states: an icon, a title, a plain
/// explanation and (when there is one) the next action.
class StateView extends StatelessWidget {
  const StateView({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.kind = StateKind.empty,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.compact = false,
  });

  const StateView.loading({super.key, this.title = 'Loading…', this.message})
    : kind = StateKind.loading,
      icon = null,
      actionLabel = null,
      actionIcon = null,
      onAction = null,
      secondaryLabel = null,
      onSecondary = null,
      compact = false;

  /// Error with a Retry button.
  const StateView.error({
    super.key,
    this.title = 'Something went wrong',
    required this.message,
    required this.onAction,
    this.actionLabel = 'Retry',
    this.icon = AppIcons.error,
    this.compact = false,
  }) : kind = StateKind.error,
       actionIcon = AppIcons.refresh,
       secondaryLabel = null,
       onSecondary = null;

  final String title;
  final String? message;
  final IconData? icon;
  final StateKind kind;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// No scrolling/centering; for use inside an already scrolling list.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final (fg, bg) = switch (kind) {
      StateKind.error => (t.error, t.errorTint),
      StateKind.success => (t.success, t.successTint),
      _ => (t.signal, t.signalTint),
    };
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (kind == StateKind.loading)
          const SizedBox.square(
            dimension: 32,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          )
        else if (icon != null)
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Icon(icon, size: 38, color: fg),
          ),
        const SizedBox(height: 18),
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: tt.titleMedium,
          ),
        ),
        if (message != null) ...[
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              message!,
              textAlign: TextAlign.center,
              style: tt.bodyMedium!.copyWith(color: t.secondary),
            ),
          ),
        ],
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 18),
          AppButton.primary(
            actionLabel!,
            icon: actionIcon,
            onPressed: onAction,
          ),
        ],
        if (secondaryLabel != null && onSecondary != null) ...[
          const SizedBox(height: AppSpace.s),
          AppButton.secondary(secondaryLabel!, onPressed: onSecondary),
        ],
      ],
    );
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xxl),
        child: body,
      );
    }
    // Scrollable so it never overflows (keyboard open, large text).
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.x3),
        child: body,
      ),
    );
  }
}

/// A one-line notice with icon (error / warning / info) and an optional
/// action. Colour is never the only signal.
class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.message,
    this.kind = StateKind.error,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final StateKind kind;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (fg, bg) = switch (kind) {
      StateKind.error => (t.error, t.errorTint),
      StateKind.success => (t.success, t.successTint),
      _ => (t.warning, t.warningTint),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.l,
          AppSpace.m,
          AppSpace.s,
          AppSpace.m,
        ),
        decoration: BoxDecoration(color: bg, borderRadius: AppRadius.mdAll),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                icon ??
                    (kind == StateKind.error
                        ? AppIcons.error
                        : AppIcons.warning),
                color: fg,
                size: 22,
              ),
            ),
            const SizedBox(width: AppSpace.m),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2, right: AppSpace.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium!.copyWith(color: t.ink),
                    ),
                    // Below the text so a long label never squeezes it.
                    if (actionLabel != null && onAction != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpace.xs),
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: t.ink,
                            backgroundColor: t.surface,
                            minimumSize: const Size(64, 40),
                            side: BorderSide(color: t.border),
                          ),
                          onPressed: onAction,
                          child: Text(actionLabel!),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pill that marks AI output: white sparkle and "Generated by AI" on the
/// indigo-to-teal AI gradient.
class GeneratedLabel extends StatelessWidget {
  const GeneratedLabel({super.key});
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        gradient: t.aiGradient,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.aiSelected, size: 14, color: t.onHero),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Generated by AI',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall!.copyWith(
                color: t.onHero,
                letterSpacing: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// AI-generated content, introduced by the [GeneratedLabel] pill so it is
/// never confused with the document's own words.
class GeneratedBlock extends StatelessWidget {
  const GeneratedBlock({
    super.key,
    required this.child,
    this.showLabel = true,
    this.footer,
  });

  final Widget child;
  final bool showLabel;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showLabel) ...[
          const GeneratedLabel(),
          const SizedBox(height: AppSpace.m),
        ],
        child,
        if (footer != null) footer!,
      ],
    );
  }
}

class AiNotice extends StatelessWidget {
  const AiNotice({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
    child: Text(
      AppStrings.aiLabel,
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}

class Md extends StatelessWidget {
  final String data;
  const Md(this.data, {super.key});
  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return MarkdownBody(
      data: data,
      selectable: true,
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: tt.bodyLarge!.copyWith(fontSize: 15),
        listBullet: tt.bodyLarge!.copyWith(fontSize: 15),
        h1: tt.titleMedium,
        h2: tt.titleMedium,
        h3: tt.titleSmall,
        code: tt.bodyMedium!.copyWith(
          fontFamily: 'monospace',
          backgroundColor: context.tokens.subtle,
        ),
      ),
    );
  }
}

/// Placeholder lines while real content loads.
class LoadingLines extends StatefulWidget {
  final int lines;
  const LoadingLines({super.key, this.lines = 6});
  @override
  State<LoadingLines> createState() => _LoadingLinesState();
}

class _LoadingLinesState extends State<LoadingLines>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      label: 'Loading',
      child: AnimatedBuilder(
        animation: _c,
        builder:
            (_, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: List.generate(widget.lines, (i) {
                return Container(
                  margin: const EdgeInsets.only(bottom: AppSpace.m),
                  height: 12,
                  width: i == widget.lines - 1 ? 160 : double.infinity,
                  decoration: BoxDecoration(
                    color: Color.lerp(t.subtle, t.border, _c.value),
                    borderRadius: AppRadius.smAll,
                  ),
                );
              }),
            ),
      ),
    );
  }
}

/// Title (and optional explanation) at the top of a bottom sheet.
class SheetHeader extends StatelessWidget {
  const SheetHeader(
    this.title, {
    super.key,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpace.xl,
      0,
      AppSpace.l,
      AppSpace.m,
    ),
  });
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: tt.titleLarge),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: AppSpace.xs),
                  Text(subtitle!, style: tt.bodySmall),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// One tappable row in a sheet menu.
class SheetAction extends StatelessWidget {
  const SheetAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.selected = false,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final bool destructive;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = destructive ? t.error : null;
    return ListTile(
      leading: Icon(icon, color: c ?? (selected ? t.signal : null)),
      title: Text(
        label,
        style: TextStyle(
          color: c,
          fontWeight: selected ? FontWeight.w600 : null,
        ),
      ),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: selected ? Icon(AppIcons.check, color: t.signal) : null,
      selected: selected,
      selectedColor: t.ink,
      onTap: onTap,
    );
  }
}

/// Body for list-style bottom sheets: respects the system navigation bar and
/// scrolls instead of overflowing on short screens or with large text.
class SheetBody extends StatelessWidget {
  final Widget child;
  const SheetBody({super.key, required this.child});
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: AppSpace.s),
      child: child,
    ),
  );
}

/// Centres content and caps its width on tablets and landscape.
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AppSpace.maxContentWidth),
      child: child,
    ),
  );
}

/// Horizontal padding that centres a list's content at
/// [AppSpace.maxContentWidth] on wide screens.
EdgeInsets pageInsets(
  BuildContext context, {
  double top = 0,
  double bottom = AppSpace.x3,
  double gutter = AppSpace.page,
}) {
  final w = MediaQuery.sizeOf(context).width;
  final side =
      w > AppSpace.maxContentWidth + 2 * gutter
          ? (w - AppSpace.maxContentWidth) / 2
          : gutter;
  return EdgeInsets.fromLTRB(side, top, side, bottom);
}
