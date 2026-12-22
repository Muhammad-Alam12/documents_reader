import 'package:flutter/material.dart';

import '../core/theme/app_icons.dart';
import '../core/theme/app_tokens.dart';
import '../core/utils/error_reporter.dart';
import 'common.dart';

/// Progress of a long job: a label, a bar (determinate when [value] is
/// 0..1, otherwise moving) and the percentage when it is known. Used for
/// opening, scanning, OCR, converting, translating, importing, saving and
/// AI answers so every long action shows that it is working.
class ProgressPanel extends StatelessWidget {
  const ProgressPanel({
    super.key,
    required this.label,
    this.value,
    this.detail,
    this.onCancel,
    this.card = true,
  });

  final String label;

  /// 0..1, or null while the total is unknown.
  final double? value;
  final String? detail;
  final VoidCallback? onCancel;

  /// Draws the surface card with a hairline outline (false: bare, for use
  /// inside another card or dialog).
  final bool card;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    final v = value?.clamp(0.0, 1.0);
    final body = Semantics(
      liveRegion: true,
      label: v == null ? label : '$label ${(v * 100).round()} percent',
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: tt.bodyMedium!.copyWith(color: t.ink),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (v != null)
                  Padding(
                    padding: const EdgeInsets.only(left: AppSpace.s),
                    child: Text(
                      '${(v * 100).round()}%',
                      style: tt.labelMedium!.copyWith(color: t.secondary),
                    ),
                  ),
                if (onCancel != null)
                  TextButton(onPressed: onCancel, child: const Text('Cancel')),
              ],
            ),
            const SizedBox(height: AppSpace.s),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: v,
                minHeight: 6,
                color: t.signal,
                backgroundColor: t.subtle,
              ),
            ),
            if (detail != null) ...[
              const SizedBox(height: AppSpace.xs),
              Text(
                detail!,
                style: tt.bodySmall!.copyWith(color: t.secondary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
    );
    if (!card) return body;
    return Container(
      padding: const EdgeInsets.all(AppSpace.l),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: AppRadius.lgAll,
        border: Border.all(color: t.border),
      ),
      child: body,
    );
  }
}

/// Covers [child] with a scrim and a [ProgressPanel] while [loading], and
/// blocks taps on it, so a screen never looks frozen or blank during a
/// long job.
class LoadingOverlay extends StatelessWidget {
  const LoadingOverlay({
    super.key,
    required this.loading,
    required this.child,
    this.label = 'Working…',
    this.value,
    this.detail,
  });

  final bool loading;
  final Widget child;
  final String label;
  final double? value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (loading)
          Positioned.fill(
            child: AbsorbPointer(
              child: ColoredBox(
                color: context.tokens.paper.withValues(alpha: 0.72),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xxl),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: ProgressPanel(
                        label: label,
                        value: value,
                        detail: detail,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A failure as a full state: what went wrong in plain words and Retry.
/// [error] may be an exception (shown through [ErrorReporter.friendly]) or
/// a ready message.
class ErrorPanel extends StatelessWidget {
  const ErrorPanel({
    super.key,
    required this.error,
    required this.onRetry,
    this.title = 'Something went wrong',
    this.compact = false,
  });

  final Object error;
  final VoidCallback onRetry;
  final String title;
  final bool compact;

  static String messageFor(Object error) =>
      error is String ? error : ErrorReporter.friendly(error);

  @override
  Widget build(BuildContext context) => StateView.error(
    title: title,
    message: messageFor(error),
    onAction: onRetry,
    icon: AppIcons.error,
    compact: compact,
  );
}
