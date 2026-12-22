// v1.0.16: the first launch showed no full-screen ad. App-open ads waited
// for onboarding to finish and onboarding had no interstitial. These tests
// drive the first-launch flow with a fake ad service.
import 'dart:async';

import 'package:docu_ai/app/core/config/ads_config.dart';
import 'package:docu_ai/app/core/theme/app_theme.dart';
import 'package:docu_ai/app/modules/onboarding/onboarding_view.dart';
import 'package:docu_ai/app/services/first_open_ads.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class FakeAds implements FirstOpenAds {
  FakeAds({
    this.appOpenLoads = true,
    this.interstitialLoaded = true,
    this.hang = false,
    this.throws = false,
  });

  final bool appOpenLoads;
  bool interstitialLoaded;
  final bool hang;
  final bool throws;

  final calls = <String>[];
  int appOpenShown = 0;
  int interstitialShown = 0;
  bool wanted = true;

  @override
  Future<void> coldStart({
    Duration maxWait = const Duration(seconds: 3),
    bool firstOpen = false,
  }) async {
    calls.add('coldStart(firstOpen: $firstOpen)');
    if (throws) throw StateError('ad SDK broke');
    if (hang) return Completer<void>().future; // never finishes
    if (appOpenLoads && firstOpen) appOpenShown++;
  }

  @override
  bool get interstitialReady => interstitialLoaded;

  @override
  bool get onboardingInterstitialWanted => wanted;

  @override
  void preloadOnboardingInterstitial() => calls.add('preload');

  @override
  Future<bool> showOnboardingInterstitial({
    Duration maxWait = Duration.zero,
  }) async {
    calls.add('showInterstitial');
    if (throws) throw StateError('ad SDK broke');
    if (hang) return Completer<bool>().future;
    if (!interstitialLoaded) return false;
    interstitialShown++;
    wanted = false;
    return true;
  }
}

void main() {
  group('first launch: app-open ad on the splash', () {
    test('requests and shows the app-open ad before onboarding', () async {
      final ads = FakeAds();
      final order = <String>[];
      await FirstOpenAdFlow.splash(ads, () => order.add('go onboarding'));
      expect(ads.calls, ['coldStart(firstOpen: true)']);
      expect(ads.appOpenShown, 1);
      expect(order, ['go onboarding']);
    });

    test('ad fails: still goes to onboarding', () async {
      final ads = FakeAds(throws: true);
      var went = 0;
      await FirstOpenAdFlow.splash(ads, () => went++);
      expect(went, 1);
    });

    test('ad never finishes: goes on after the cap', () async {
      final ads = FakeAds(hang: true);
      var went = 0;
      await FirstOpenAdFlow.splash(
        ads,
        () => went++,
        cap: const Duration(milliseconds: 50),
      );
      expect(went, 1);
    });

    test('no ad service (ads off): goes to onboarding', () async {
      var went = 0;
      await FirstOpenAdFlow.splash(null, () => went++);
      expect(went, 1);
    });

    test('the splash waits at most ~4.5 s for the ad to load', () {
      expect(FirstOpenAdFlow.splashLoadWait.inMilliseconds, inInclusiveRange(3000, 5000));
    });
  });

  group('first launch: interstitial during onboarding', () {
    test('a page change shows it when loaded, only once', () async {
      final ads = FakeAds();
      expect(await FirstOpenAdFlow.step(ads), isTrue);
      expect(ads.interstitialShown, 1);
      expect(await FirstOpenAdFlow.step(ads), isFalse); // not again
      expect(ads.interstitialShown, 1);
    });

    test('not loaded yet: the page change does not wait, it preloads', () async {
      final ads = FakeAds(interstitialLoaded: false);
      expect(await FirstOpenAdFlow.step(ads), isFalse);
      expect(ads.calls, ['preload']);
    });

    test('finish shows it if it has not shown, then goes Home', () async {
      final ads = FakeAds();
      final order = <String>[];
      await FirstOpenAdFlow.finish(ads, () => order.add('home'));
      expect(ads.interstitialShown, 1);
      expect(order, ['home']);
    });

    test('finish: failure or timeout still goes Home', () async {
      var home = 0;
      await FirstOpenAdFlow.finish(FakeAds(throws: true), () => home++);
      await FirstOpenAdFlow.finish(
        FakeAds(hang: true),
        () => home++,
        cap: const Duration(milliseconds: 50),
      );
      await FirstOpenAdFlow.finish(null, () => home++);
      expect(home, 3);
    });

    test('there is an onboarding interstitial placement', () {
      expect(AdPlacement.byKey('interstitial_onboarding')?.kind, AdKind.interstitial);
    });
  });

  testWidgets('onboarding: Next shows the interstitial, then turns the page', (t) async {
    final ads = FakeAds();
    OnboardingView.adsOverride = ads;
    addTearDown(() => OnboardingView.adsOverride = null);
    await t.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      GetMaterialApp(theme: AppTheme.light(), home: const OnboardingView()),
    );
    await t.pump();
    expect(ads.calls, contains('preload'));
    double page() =>
        t.widget<PageView>(find.byType(PageView)).controller!.page ?? 0;
    expect(page(), 0);
    await t.tap(find.text('Next'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(ads.interstitialShown, 1);
    expect(page().round(), 1);
    // Next page change: no second ad, page still turns.
    await t.tap(find.text('Next'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(ads.interstitialShown, 1);
    expect(page().round(), 2);
    // Stop the looping animation.
    await t.pumpWidget(const SizedBox());
  });
}
