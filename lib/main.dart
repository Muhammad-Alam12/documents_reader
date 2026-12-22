import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import 'app/core/constants/app_strings.dart';
import 'app/core/theme/app_theme.dart';
import 'app/core/initial_binding.dart';
import 'app/core/utils/error_reporter.dart';
import 'app/routes/app_pages.dart';
import 'app/routes/app_routes.dart';
import 'app/services/ads_service.dart';
import 'app/services/storage_service.dart';
import 'app/widgets/ad_banner_host.dart';

Future<void> main() async {
  // Every error that escapes (async gaps, timers, plugins) is caught by the
  // zone, logged to the on-device error log and shown as a short message;
  // the app keeps running instead of closing.
  runZonedGuarded<Future<void>>(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await ErrorReporter.init();
    // Release builds: a widget that fails to build shows a calm notice
    // instead of a grey box (debug keeps Flutter's red error screen).
    if (kReleaseMode) ErrorWidget.builder = friendlyErrorWidget;
    await InitialBinding.init();
    // Android 15+ (targetSdk 35+) always draws edge-to-edge; make the
    // system bars transparent and let each screen's SafeArea / AppBar
    // handle insets.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    runApp(const DocuAiApp());
    // The ads SDK starts after the first frame and never blocks or
    // crashes start-up (the splash waits for it a few seconds at most).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(AdsService.initSdk());
    });
  }, (e, s) => ErrorReporter.report(e, s));
}

/// What a part of a screen shows when it could not be drawn (release).
Widget friendlyErrorWidget(FlutterErrorDetails d) => const Material(
  color: Color(0x00000000),
  child: Center(
    child: Padding(
      padding: EdgeInsets.all(16),
      child: Text(
        'This part could not be shown. Go back and try again.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: Color(0xFF6B6F80)),
      ),
    ),
  ),
);

class DocuAiApp extends StatelessWidget {
  /// [showIntro] starts on the splash (and the onboarding on the first
  /// launch); tests start straight on Home.
  const DocuAiApp({super.key, this.showIntro = true});
  final bool showIntro;

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: AppStrings.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: Get.find<StorageService>().themeMode,
      initialRoute: showIntro ? Routes.splash : Routes.shell,
      getPages: AppPages.pages,
      defaultTransition: Transition.native,
      // The banner follows the screen on top.
      routingCallback:
          (r) =>
              AdsService.maybe?.onRoute(r?.current, isBack: r?.isBack ?? false),
      // Status/navigation bar icons follow the theme on screens without an
      // AppBar (Home, sheets); dark icons on a dark Home were invisible.
      builder:
          (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: _barsFor(Theme.of(context).brightness),
            child: AdBannerHost(child: child ?? const SizedBox.shrink()),
          ),
    );
  }
}

SystemUiOverlayStyle _barsFor(Brightness b) {
  final dark = b == Brightness.dark;
  return (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
      .copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness:
            dark ? Brightness.light : Brightness.dark,
      );
}
