import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'ui_helpers.dart';

/// Catches every uncaught error, keeps a short on-device log (Settings >
/// Error log) and tells the user what failed instead of failing silently.
/// Only error messages are stored, never document content.
class ErrorReporter {
  ErrorReporter._();
  static File? _file;
  static final List<String> recent = [];
  static DateTime _lastToast = DateTime(2000);

  static Future<void> init() async {
    Ui.onError = (e, s) => report(e, s);
    Ui.onLog = (e, s) => report(e, s, silent: true);
    Ui.friendly = friendly;
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/errors.log');
      if (await _file!.exists()) {
        final lines = await _file!.readAsLines();
        recent.addAll(
          lines.length > 200 ? lines.sublist(lines.length - 200) : lines,
        );
      }
    } on Object catch (e) {
      // The log is a convenience; the app works without it.
      debugPrint('Error log unavailable: $e');
    }
    FlutterError.onError = (d) {
      FlutterError.presentError(d);
      // Layout overflow warnings are cosmetic; log them without a toast.
      final silent = d.exceptionAsString().contains('overflowed');
      report(d.exception, d.stack, silent: silent);
    };
    PlatformDispatcher.instance.onError = (e, s) {
      report(e, s);
      return true;
    };
  }

  static String friendly(Object e) {
    if (e is PlatformException) {
      // Native messages can carry a whole Java stack trace; keep the first
      // sentence only. The full text still goes to the error log.
      final msg = (e.message ?? e.code).split('\n').first.trim();
      return msg.length > 140 ? '${msg.substring(0, 140)}…' : msg;
    }
    if (e is FileSystemException) {
      return 'File error: ${e.message} ${e.path ?? ''}'.trim();
    }
    if (e is SocketException) return 'No internet connection';
    if (e is TimeoutException) {
      return e.message ??
          'This took too long. Check your connection and try again.';
    }
    if (e is OutOfMemoryError) {
      return 'This file is too large to process on this phone';
    }
    final s = e.toString().replaceFirst('Exception: ', '');
    return s.length > 160 ? '${s.substring(0, 160)}…' : s;
  }

  static void report(Object e, StackTrace? s, {bool silent = false}) {
    final first = s?.toString().split('\n').take(4).join(' | ') ?? '';
    final line =
        '${DateTime.now().toIso8601String()}  ${e.runtimeType}: ${e is PlatformException ? '${e.code}: ${e.message}' : friendly(e)}  @ $first';
    recent.add(line);
    if (recent.length > 200) recent.removeAt(0);
    _file
        ?.writeAsString('$line\n', mode: FileMode.append)
        .catchError((_) => _file!);
    if (silent) return;
    final now = DateTime.now();
    if (now.difference(_lastToast).inMilliseconds < 1500) return;
    _lastToast = now;
    try {
      Ui.toast('Something went wrong: ${friendly(e)}', error: true);
    } on Object catch (toastError) {
      // No overlay yet (error during start-up): the line above is logged.
      debugPrint('Could not show error toast: $toastError');
    }
  }

  static Future<void> clear() async {
    recent.clear();
    try {
      await _file?.writeAsString('');
    } on FileSystemException catch (e) {
      debugPrint('Could not clear error log: $e');
    }
  }
}
