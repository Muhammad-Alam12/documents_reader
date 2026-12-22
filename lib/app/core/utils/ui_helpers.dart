import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../theme/app_icons.dart';
import '../theme/app_tokens.dart';

class Ui {
  Ui._();
  static void Function(Object, StackTrace)? onError;

  /// Logs an error without showing anything (set by ErrorReporter); when
  /// set, [busy] shows its own message with Retry instead of [onError]'s.
  static void Function(Object, StackTrace)? onLog;

  /// Short human text for an error (set by ErrorReporter).
  static String Function(Object) friendly = (e) => '$e';
  static void _report(Object e, StackTrace s) {
    if (onError != null) {
      onError!(e, s);
    } else {
      toast('Something went wrong: $e', error: true);
    }
  }

  /// Shows a short message. Errors are marked by colour *and* an icon;
  /// [actionLabel] adds a button (e.g. "Undo") that runs [onAction].
  static void toast(
    String msg, {
    bool error = false,
    bool success = false,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 3),
  }) {
    final ctx = Get.overlayContext ?? Get.context;
    final t = ctx == null ? AppTokens.light : AppTokens.of(ctx);
    final bg = error ? t.error : t.toastBackground;
    final fg = error ? t.onError : t.toastForeground;
    final icon =
        error ? AppIcons.error : (success ? AppIcons.success : AppIcons.info);
    Get.closeCurrentSnackbar();
    // The toast is a dark rounded card; the snackbar itself is only a
    // transparent carrier for it.
    final card = Material(
      color: bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpace.l,
          AppSpace.m,
          actionLabel == null ? AppSpace.l : AppSpace.s,
          AppSpace.m,
        ),
        child: Row(
          children: [
            Icon(icon, color: fg, semanticLabel: error ? 'Error' : null),
            const SizedBox(width: AppSpace.m),
            Expanded(
              child: Text(
                msg,
                style: TextStyle(color: fg, fontSize: 14, height: 1.4),
              ),
            ),
            if (actionLabel != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: fg),
                onPressed: () {
                  Get.closeCurrentSnackbar();
                  onAction?.call();
                },
                child: Text(actionLabel),
              ),
          ],
        ),
      ),
    );
    Get.rawSnackbar(
      message: msg,
      messageText: card,
      // On the tab shell, float above the bottom navigation bar.
      margin: EdgeInsets.fromLTRB(
        AppSpace.l,
        0,
        AppSpace.l,
        Get.currentRoute == '/' ? 88 : AppSpace.l,
      ),
      padding: EdgeInsets.zero,
      borderRadius: 0,
      backgroundColor: Colors.transparent,
      duration: duration,
      snackPosition: SnackPosition.BOTTOM,
    );
  }

  /// Closes the top dialog, sheet or page.
  ///
  /// GetX's `Get.back()` only dismisses a visible snackbar and returns when
  /// one is showing, so after any toast a dialog button, sheet item or
  /// "back" did nothing on the first tap. This always pops the route.
  static void back<T>([T? result]) {
    final nav = Get.key.currentState;
    if (nav != null && nav.canPop()) nav.pop<T>(result);
  }

  /// Shows a modal bottom sheet on the root navigator, above every page's
  /// own bars (e.g. the reader's bottom toolbar), with an opaque app-themed
  /// surface. `Get.bottomSheet` defaults to a *transparent* background, which
  /// made sheet text unreadable over dark content on devices.
  static Future<T?> sheet<T>(
    Widget child, {
    bool isScrollControlled = true,
    double maxHeightFactor = 0.85,
    bool isDismissible = true,
    bool enableDrag = true,
  }) {
    final ctx = Get.overlayContext ?? Get.context!;
    final theme = Theme.of(ctx);
    final h = MediaQuery.sizeOf(ctx).height;
    return showModalBottomSheet<T>(
      context: ctx,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: isScrollControlled,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      showDragHandle: true,
      backgroundColor: theme.colorScheme.surface,
      barrierColor: AppTokens.of(ctx).scrim,
      constraints: BoxConstraints(maxHeight: h * maxHeightFactor),
      builder:
          (c) => SafeArea(
            top: false,
            child: DefaultTextStyle.merge(
              style: TextStyle(color: theme.colorScheme.onSurface),
              child: child,
            ),
          ),
    );
  }

  static bool _busyOpen = false;

  /// True while a [busy] job is running (used to ignore repeated taps).
  static bool get isBusy => _busyOpen;

  /// Runs [job] behind a blocking progress dialog. Errors are reported to the
  /// user (and the error log) and `null` is returned. A second call while one
  /// job is running is ignored, so double taps never start work twice.
  ///
  /// [progress] (0..1, or null while unknown) turns the spinner into a
  /// determinate bar with a percentage; [status] replaces [label] while the
  /// job runs ("Page 3 of 12…"). A failure shows a plain message with a
  /// Retry button that runs [job] again. [timeout] (if given) stops waiting
  /// with a readable error instead of leaving the dialog up forever.
  static Future<T?> busy<T>(
    Future<T> Function() job, {
    String label = 'Working…',
    ValueListenable<double?>? progress,
    ValueListenable<String>? status,
    Duration? timeout,
    bool retry = true,
  }) async {
    if (_busyOpen) return null;
    _busyOpen = true;
    final route = DialogRoute<void>(
      context: Get.overlayContext!,
      barrierDismissible: false,
      builder:
          (c) => PopScope(
            canPop: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xxl),
                    child: _BusyBody(
                      label: label,
                      progress: progress,
                      status: status,
                    ),
                  ),
                ),
              ),
            ),
          ),
    );
    final nav = Navigator.of(Get.overlayContext!, rootNavigator: true);
    nav.push(route);
    try {
      final f = job();
      return await (timeout == null
          ? f
          : f.timeout(
            timeout,
            onTimeout:
                () =>
                    throw TimeoutException(
                      'This is taking too long. Check your connection and '
                      'try again.',
                      timeout,
                    ),
          ));
    } catch (e, s) {
      final log = onLog;
      if (log == null) {
        _report(e, s);
      } else {
        log(e, s);
        final what = label.replaceAll(RegExp(r'[.…]+$'), '');
        toast(
          '$what failed: ${friendly(e)}',
          error: true,
          duration: const Duration(seconds: 6),
          actionLabel: retry ? 'Retry' : null,
          onAction:
              retry
                  ? () async {
                    final r = await busy(
                      job,
                      label: label,
                      progress: progress,
                      status: status,
                      timeout: timeout,
                    );
                    if (r != null) toast('Done', success: true);
                  }
                  : null,
        );
      }
      return null;
    } finally {
      // Remove exactly our dialog, even if something else opened on top.
      if (route.isActive) nav.removeRoute(route);
      _busyOpen = false;
    }
  }

  /// Runs [job] behind a progress dialog with a determinate bar: the job
  /// reports (done, total) and an optional status line. Unlike [busy],
  /// errors are passed on to the caller (it decides what to show). Runs
  /// [job] without a dialog when another one is already up.
  static Future<T> withProgress<T>(
    String label,
    Future<T> Function(void Function(int done, int total, [String? status]))
    job,
  ) async {
    final value = ValueNotifier<double?>(null);
    final status = ValueNotifier<String>('');
    void report(int done, int total, [String? s]) {
      value.value = total > 0 ? done / total : null;
      if (s != null) status.value = s;
    }

    final ctx = Get.overlayContext;
    if (_busyOpen || ctx == null) return job(report);
    _busyOpen = true;
    final route = DialogRoute<void>(
      context: ctx,
      barrierDismissible: false,
      builder:
          (c) => PopScope(
            canPop: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xxl),
                    child: _BusyBody(
                      label: label,
                      progress: value,
                      status: status,
                    ),
                  ),
                ),
              ),
            ),
          ),
    );
    final nav = Navigator.of(ctx, rootNavigator: true);
    nav.push(route);
    try {
      return await job(report);
    } finally {
      if (route.isActive) nav.removeRoute(route);
      _busyOpen = false;
    }
  }

  static Future<String?> prompt(
    String title, {
    String initial = '',
    String hint = '',
    bool obscure = false,
    String ok = 'Save',
    TextInputType? keyboard,
    String? Function(String)? validate,
  }) => Get.dialog<String>(
    _PromptDialog(
      title: title,
      initial: initial,
      hint: hint,
      obscure: obscure,
      ok: ok,
      keyboard: keyboard,
      validate: validate,
    ),
  );

  /// Asks before an action. [body] states the consequence; [ok] is the
  /// verb on the confirming button ("Delete document", "Clear history").
  static Future<bool> confirm(
    String title,
    String body, {
    String ok = 'Continue',
    String cancel = 'Cancel',
    bool destructive = false,
  }) async {
    final r = await Get.dialog<bool>(
      Builder(
        builder: (c) {
          final t = AppTokens.of(c);
          return AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(child: Text(body)),
            actions: [
              TextButton(onPressed: () => Ui.back(false), child: Text(cancel)),
              FilledButton(
                style:
                    destructive
                        ? FilledButton.styleFrom(
                          backgroundColor: t.error,
                          foregroundColor: t.onError,
                        )
                        : null,
                onPressed: () => Ui.back(true),
                child: Text(ok),
              ),
            ],
          );
        },
      ),
    );
    return r ?? false;
  }
}

/// Text prompt that owns (and disposes) its controller and can validate input
/// inline instead of silently ignoring a bad value.
class _PromptDialog extends StatefulWidget {
  final String title, initial, hint, ok;
  final bool obscure;
  final TextInputType? keyboard;
  final String? Function(String)? validate;
  const _PromptDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.ok,
    required this.obscure,
    this.keyboard,
    this.validate,
  });

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _c = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _c.text.trim();
    final err = widget.validate?.call(v);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    content: TextField(
      controller: _c,
      autofocus: true,
      obscureText: widget.obscure,
      keyboardType: widget.keyboard,
      inputFormatters:
          widget.keyboard == TextInputType.number
              ? [FilteringTextInputFormatter.digitsOnly]
              : null,
      decoration: InputDecoration(hintText: widget.hint, errorText: _error),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.ok)),
    ],
  );
}

/// Spinner or determinate bar plus the label for [Ui.busy].
class _BusyBody extends StatelessWidget {
  const _BusyBody({required this.label, this.progress, this.status});
  final String label;
  final ValueListenable<double?>? progress;
  final ValueListenable<String>? status;

  @override
  Widget build(BuildContext context) {
    Widget text(String s) => Text(
      s,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodyLarge,
    );
    final p = progress;
    final st = status;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (p == null)
          const CircularProgressIndicator(strokeWidth: 2.6)
        else
          ValueListenableBuilder<double?>(
            valueListenable: p,
            builder:
                (c, v, _) => Column(
                  children: [
                    LinearProgressIndicator(
                      value: v?.clamp(0.0, 1.0),
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    if (v != null) ...[
                      const SizedBox(height: AppSpace.xs),
                      Text('${(v.clamp(0.0, 1.0) * 100).round()}%'),
                    ],
                  ],
                ),
          ),
        const SizedBox(height: AppSpace.l),
        if (st == null)
          text(label)
        else
          ValueListenableBuilder<String>(
            valueListenable: st,
            builder: (c, v, _) => text(v.isEmpty ? label : v),
          ),
      ],
    );
  }
}
