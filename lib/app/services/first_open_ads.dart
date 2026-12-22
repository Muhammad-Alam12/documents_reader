import 'dart:async';

import 'package:flutter/foundation.dart';

/// The ads the very first launch shows (v1.0.16): an app-open ad on the
/// splash and an interstitial during onboarding. [AdsService] implements
/// it; tests use a fake.
abstract class FirstOpenAds {
  /// Waits up to [maxWait] for an app-open ad to load and shows it.
  /// [firstOpen] allows it before onboarding is finished.
  Future<void> coldStart({
    Duration maxWait = const Duration(seconds: 3),
    bool firstOpen = false,
  });

  /// Starts loading the onboarding interstitial (no-op when not allowed).
  void preloadOnboardingInterstitial();

  /// The onboarding interstitial may still show (first launch, allowed,
  /// not shown yet).
  bool get onboardingInterstitialWanted;

  /// An interstitial is loaded and can show at once.
  bool get interstitialReady;

  /// Shows the onboarding interstitial, waiting up to [maxWait] for it to
  /// load. True when it was shown.
  Future<bool> showOnboardingInterstitial({
    Duration maxWait = Duration.zero,
  });
}

/// What the splash and onboarding do with [FirstOpenAds]: every step is
/// capped in time, and any error or timeout just carries on, so an ad can
/// never block or crash the first launch.
class FirstOpenAdFlow {
  FirstOpenAdFlow._();

  /// Longest wait for the app-open ad to load on the first splash.
  static const splashLoadWait = Duration(milliseconds: 4500);

  /// Longest wait for the onboarding interstitial to load on finish.
  static const finishLoadWait = Duration(seconds: 3);

  /// Safety cap on a whole ad step (load + on screen), after which the app
  /// moves on regardless.
  static const stepCap = Duration(seconds: 90);

  /// First launch, on the splash: app-open ad (if it loads in time), then
  /// [go] (to onboarding). [go] always runs, exactly once.
  static Future<void> splash(
    FirstOpenAds? ads,
    void Function() go, {
    Duration loadWait = splashLoadWait,
    Duration cap = stepCap,
  }) async {
    if (ads != null) {
      try {
        await ads
            .coldStart(maxWait: loadWait, firstOpen: true)
            .timeout(cap);
      } catch (e) {
        debugPrint('First-open app-open ad: $e');
      }
    }
    go();
  }

  /// Onboarding page change: shows the interstitial only when it is
  /// already loaded (never makes the user wait). True when it showed.
  static Future<bool> step(FirstOpenAds? ads, {Duration cap = stepCap}) async {
    if (ads == null) return false;
    try {
      if (!ads.onboardingInterstitialWanted) return false;
      if (!ads.interstitialReady) {
        ads.preloadOnboardingInterstitial();
        return false;
      }
      return await ads
          .showOnboardingInterstitial(maxWait: Duration.zero)
          .timeout(cap, onTimeout: () => false);
    } catch (e) {
      debugPrint('Onboarding interstitial: $e');
      return false;
    }
  }

  /// Onboarding finish (Get started / Skip): the interstitial if it was not
  /// shown yet (waiting up to [loadWait] for it), then [go]. [go] always
  /// runs, exactly once.
  static Future<void> finish(
    FirstOpenAds? ads,
    void Function() go, {
    Duration loadWait = finishLoadWait,
    Duration cap = stepCap,
  }) async {
    try {
      if (ads != null && ads.onboardingInterstitialWanted) {
        await ads
            .showOnboardingInterstitial(maxWait: loadWait)
            .timeout(cap, onTimeout: () => false);
      }
    } catch (e) {
      debugPrint('Onboarding interstitial: $e');
    }
    go();
  }
}
