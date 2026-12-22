import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:http/http.dart' as http;

import '../core/config/ads_config.dart';
import '../routes/app_routes.dart';
import 'first_open_ads.dart';
import 'storage_service.dart';

/// The ad rules: a master switch, per-placement switches and frequency.
/// The same shape is stored on the device (Ads settings screen) and read
/// from the optional remote JSON (`ADS_CONFIG_URL`); see README → "Ads".
class AdRules {
  final bool? enabled;
  final Map<String, bool> placements;
  final int? interstitialEvery;
  final Map<String, int> interstitialEveryOverrides;
  final int? interstitialCooldownSeconds;
  final int? appOpenCooldownSeconds;

  const AdRules({
    this.enabled,
    this.placements = const {},
    this.interstitialEvery,
    this.interstitialEveryOverrides = const {},
    this.interstitialCooldownSeconds,
    this.appOpenCooldownSeconds,
  });

  static int? _int(Object? v) =>
      v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'));

  factory AdRules.fromJson(Map<String, dynamic> j) {
    final p = <String, bool>{};
    final raw = j['placements'];
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v is bool) p['$k'] = v;
      });
    }
    final o = <String, int>{};
    final rawO = j['interstitial_every_overrides'];
    if (rawO is Map) {
      rawO.forEach((k, v) {
        final n = _int(v);
        if (n != null && n > 0) o['$k'] = n;
      });
    }
    final every = _int(j['interstitial_every']);
    return AdRules(
      enabled: j['enabled'] is bool ? j['enabled'] as bool : null,
      placements: p,
      interstitialEvery: every != null && every > 0 ? every : null,
      interstitialEveryOverrides: o,
      interstitialCooldownSeconds: _int(j['interstitial_cooldown_seconds']),
      appOpenCooldownSeconds: _int(j['app_open_cooldown_seconds']),
    );
  }

  Map<String, dynamic> toJson() => {
    if (enabled != null) 'enabled': enabled,
    'placements': placements,
    if (interstitialEvery != null) 'interstitial_every': interstitialEvery,
    'interstitial_every_overrides': interstitialEveryOverrides,
    if (interstitialCooldownSeconds != null)
      'interstitial_cooldown_seconds': interstitialCooldownSeconds,
    if (appOpenCooldownSeconds != null)
      'app_open_cooldown_seconds': appOpenCooldownSeconds,
  };
}

/// One place for every ad: SDK start, consent, the placement switches,
/// banner choice per screen, interstitial frequency and app-open ads.
///
/// Every public method is safe to call when ads are off, unsupported
/// (tests, desktop) or failing: the user's action always goes ahead.
class AdsService extends GetxService implements FirstOpenAds {
  AdsService({http.Client? client}) : _client = client;

  static AdsService? get maybe =>
      Get.isRegistered<AdsService>() ? Get.find<AdsService>() : null;
  static AdsService get to => Get.find<AdsService>();

  final http.Client? _client;
  final _s = Get.find<StorageService>();

  // -------------------------------------------------- persisted settings
  final master = true.obs;
  final local = <String, bool>{}.obs;
  final every = AdsConfig.defaultInterstitialEvery.obs;
  final everyOverrides = <String, int>{}.obs;
  final cooldown = AdsConfig.defaultInterstitialCooldown.obs;
  final appOpenCooldown = AdsConfig.defaultAppOpenCooldown.obs;

  /// Rules from the remote JSON (null when none was ever fetched).
  final remote = Rxn<AdRules>();
  final remoteFetchedAt = Rxn<DateTime>();

  /// Consent finished and the SDK may request ads.
  final canRequest = false.obs;
  final privacyOptionsRequired = false.obs;

  /// Current screen, for the banner (route name and shell tab).
  final route = ''.obs;
  final shellTab = 0.obs;

  /// The shared bottom banner.
  final banner = Rxn<BannerAd>();
  int _bannerWidth = 0;
  bool _bannerLoading = false;

  /// True once the Mobile Ads SDK was started (reactive, so the banner host
  /// appears when the SDK finishes after the first frame).
  static final sdkStarted = false.obs;
  static Future<void>? _sdkInit;

  bool get supported {
    // Read the observable first, so an Obx always has something to watch.
    final started = sdkStarted.value;
    return AdsConfig.buildEnabled && AdsConfig.platformSupported && started;
  }

  // --------------------------------------------------------------- setup
  /// Starts the Mobile Ads SDK once (later calls share the first). Called
  /// after the first frame, never before runApp, so a slow or failing ads
  /// SDK can never hold up or crash start-up. Never throws.
  static Future<void> initSdk() => _sdkInit ??= _initSdk();

  static Future<void> _initSdk() async {
    if (!AdsConfig.buildEnabled || !AdsConfig.platformSupported) return;
    try {
      await MobileAds.instance.initialize().timeout(const Duration(seconds: 4));
      final ids =
          AdsConfig.testDeviceIds
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
      if (ids.isNotEmpty) {
        await MobileAds.instance.updateRequestConfiguration(
          RequestConfiguration(testDeviceIds: ids),
        );
      }
      sdkStarted.value = true;
    } on TimeoutException catch (e) {
      // The SDK keeps starting in the background; ads may still load.
      sdkStarted.value = true;
      debugPrint('MobileAds init: $e');
    } catch (e) {
      // Plugin or SDK missing/broken: run the app without ads.
      debugPrint('MobileAds init failed, ads off: $e');
    }
  }

  AdsService init() {
    master.value = _s.read<bool>('ads_master') ?? true;
    final p = _s.read<Map>('ads_placements');
    if (p != null) {
      local.assignAll({
        for (final e in p.entries)
          if (e.value is bool) '${e.key}': e.value as bool,
      });
    }
    final cached = _s.read<String>('ads_remote_cache');
    if (cached != null) {
      try {
        final j = jsonDecode(cached) as Map<String, dynamic>;
        remote.value = AdRules.fromJson(j);
        AdsRemoteConfig.current = AdsRemoteConfig.fromMap(j);
      } catch (_) {}
    }
    final rc = AdsRemoteConfig.current;
    every.value = _s.read<int>('ads_every') ?? rc.interstitialEvery;
    final o = _s.read<Map>('ads_every_overrides');
    if (o != null) {
      everyOverrides.assignAll({
        for (final e in o.entries)
          if (e.value is int) '${e.key}': e.value as int,
      });
    }
    cooldown.value =
        _s.read<int>('ads_cooldown') ?? rc.interstitialCooldownSeconds;
    appOpenCooldown.value =
        _s.read<int>('ads_app_open_cooldown') ?? rc.appOpenCooldownSeconds;
    return this;
  }

  @override
  void onInit() {
    super.onInit();
    if (AdsConfig.remoteConfigUrl.isNotEmpty) unawaited(refreshRemote());
    if (AdsConfig.buildEnabled && AdsConfig.platformSupported) {
      // Checks `supported` itself on every change, so it can be set up
      // before the SDK has finished starting.
      _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    }
  }

  @override
  void onClose() {
    _lifecycle?.dispose();
    banner.value?.dispose();
    _interstitial?.dispose();
    _appOpen?.dispose();
    super.onClose();
  }

  /// Fetches the remote rules (5 s limit), caches them, keeps the old ones
  /// on any failure.
  Future<bool> refreshRemote() async {
    final url = AdsConfig.remoteConfigUrl;
    if (url.isEmpty) return false;
    final client = _client ?? http.Client();
    try {
      final r = await client
          .get(Uri.parse(url))
          .timeout(AdsConfig.remoteTimeout);
      if (r.statusCode != 200) return false;
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is! Map<String, dynamic>) return false;
      remote.value = AdRules.fromJson(j);
      AdsRemoteConfig.current = AdsRemoteConfig.fromMap(j);
      remoteFetchedAt.value = DateTime.now();
      await _s.write('ads_remote_cache', jsonEncode(j));
      _rulesChanged();
      return true;
    } catch (e) {
      debugPrint('Ads remote config: $e');
      return false;
    } finally {
      if (_client == null) client.close();
    }
  }

  /// Consent (Google UMP) then first ad loads. Called by the splash
  /// screen; finishes within [timeout] even when the form is slow.
  Future<void> prepare({Duration timeout = const Duration(seconds: 8)}) async {
    try {
      await initSdk().timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (!supported) return;
    final done = Completer<void>();
    try {
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () async {
          try {
            await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
          } catch (_) {}
          if (!done.isCompleted) done.complete();
        },
        (_) {
          if (!done.isCompleted) done.complete();
        },
      );
      await done.future.timeout(timeout, onTimeout: () {});
      canRequest.value = await ConsentInformation.instance.canRequestAds();
      privacyOptionsRequired.value =
          await ConsentInformation.instance
              .getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
    } catch (e) {
      debugPrint('Ads consent: $e');
      // Outside the EEA/UK no form is needed; ask the SDK directly.
      try {
        canRequest.value = await ConsentInformation.instance.canRequestAds();
      } catch (_) {
        canRequest.value = true;
      }
    }
    _rulesChanged();
  }

  Future<void> showPrivacyOptions() async {
    if (!supported) return;
    try {
      await ConsentForm.showPrivacyOptionsForm((_) {});
      canRequest.value = await ConsentInformation.instance.canRequestAds();
    } catch (_) {}
  }

  /// Applies remote ad settings (Firebase Remote Config later, see the
  /// TODO on [AdsRemoteConfig]): unit IDs, kind switches and the same rules
  /// the remote JSON carries. Keys not in [m] keep their current value.
  void applyRemoteConfig(Map<String, Object?> m) {
    final rc = AdsRemoteConfig.fromMap(m, base: AdsRemoteConfig.current);
    AdsRemoteConfig.current = rc;
    bool has(String k) => m.containsKey(k);
    final old = remote.value;
    remote.value = AdRules(
      enabled:
          has(AdsRemoteConfig.kAdsEnabled) || has('enabled')
              ? rc.adsEnabled
              : old?.enabled,
      placements:
          has(AdsRemoteConfig.kPlacements)
              ? rc.placements
              : (old?.placements ?? const {}),
      interstitialEvery:
          has(AdsRemoteConfig.kInterstitialEvery)
              ? rc.interstitialEvery
              : old?.interstitialEvery,
      interstitialEveryOverrides:
          has(AdsRemoteConfig.kEveryOverrides)
              ? rc.interstitialEveryOverrides
              : (old?.interstitialEveryOverrides ?? const {}),
      interstitialCooldownSeconds:
          has(AdsRemoteConfig.kInterstitialCooldown)
              ? rc.interstitialCooldownSeconds
              : old?.interstitialCooldownSeconds,
      appOpenCooldownSeconds:
          has(AdsRemoteConfig.kAppOpenCooldown)
              ? rc.appOpenCooldownSeconds
              : old?.appOpenCooldownSeconds,
    );
    remoteFetchedAt.value = DateTime.now();
    _rulesChanged();
  }

  // ---------------------------------------------------------- the rules
  bool get remoteMaster =>
      (remote.value?.enabled ?? true) && AdsRemoteConfig.current.adsEnabled;

  /// True when [p] may show: build + platform + consent + both switches.
  bool enabled(AdPlacement p) {
    if (!supported || !canRequest.value) return false;
    return isOn(p);
  }

  /// The switches only (what the Ads screen shows as effective).
  bool isOn(AdPlacement p) =>
      master.value &&
      remoteMaster &&
      AdsRemoteConfig.current.allows(p.kind) &&
      (AdsRemoteConfig.current.placements[p.key] ?? true) &&
      (local[p.key] ?? true) &&
      (remote.value?.placements[p.key] ?? true);

  bool remoteBlocks(AdPlacement p) =>
      !remoteMaster ||
      !AdsRemoteConfig.current.allows(p.kind) ||
      AdsRemoteConfig.current.placements[p.key] == false ||
      remote.value?.placements[p.key] == false;

  int everyFor(AdPlacement p) =>
      remote.value?.interstitialEveryOverrides[p.key] ??
      everyOverrides[p.key] ??
      remote.value?.interstitialEvery ??
      every.value;

  int get effectiveCooldown =>
      remote.value?.interstitialCooldownSeconds ?? cooldown.value;
  int get effectiveAppOpenCooldown =>
      remote.value?.appOpenCooldownSeconds ?? appOpenCooldown.value;

  Future<void> setMaster(bool v) async {
    master.value = v;
    await _s.write('ads_master', v);
    _rulesChanged();
  }

  Future<void> setPlacement(AdPlacement p, bool v) async {
    local[p.key] = v;
    await _s.write('ads_placements', Map<String, bool>.from(local));
    _rulesChanged();
  }

  Future<void> setAllOfKind(AdKind k, bool v) async {
    for (final p in AdPlacement.values.where((p) => p.kind == k)) {
      local[p.key] = v;
    }
    await _s.write('ads_placements', Map<String, bool>.from(local));
    _rulesChanged();
  }

  Future<void> setEvery(int v) async {
    every.value = v.clamp(1, 50);
    await _s.write('ads_every', every.value);
  }

  Future<void> setEveryOverride(AdPlacement p, int? v) async {
    if (v == null || v < 1) {
      everyOverrides.remove(p.key);
    } else {
      everyOverrides[p.key] = v.clamp(1, 50);
    }
    await _s.write(
      'ads_every_overrides',
      Map<String, int>.from(everyOverrides),
    );
  }

  Future<void> setCooldown(int v) async {
    cooldown.value = v.clamp(0, 3600);
    await _s.write('ads_cooldown', cooldown.value);
  }

  Future<void> setAppOpenCooldown(int v) async {
    appOpenCooldown.value = v.clamp(0, 86400);
    await _s.write('ads_app_open_cooldown', appOpenCooldown.value);
  }

  Future<void> resetToDefaults() async {
    master.value = true;
    local.clear();
    every.value = AdsRemoteConfig.current.interstitialEvery;
    everyOverrides.clear();
    cooldown.value = AdsRemoteConfig.current.interstitialCooldownSeconds;
    appOpenCooldown.value = AdsRemoteConfig.current.appOpenCooldownSeconds;
    for (final k in [
      'ads_master',
      'ads_placements',
      'ads_every',
      'ads_every_overrides',
      'ads_cooldown',
      'ads_app_open_cooldown',
    ]) {
      _s.box.remove(k);
    }
    _rulesChanged();
  }

  /// Drops loaded ads that may no longer show and loads the ones that can.
  void _rulesChanged() {
    if (!supported) return;
    if (!AdPlacement.values.any(
      (p) => p.kind == AdKind.interstitial && enabled(p),
    )) {
      _interstitial?.dispose();
      _interstitial = null;
    } else {
      _loadInterstitial();
    }
    if (enabled(AdPlacement.appOpenResume) ||
        enabled(AdPlacement.appOpenColdStart)) {
      _loadAppOpen();
    }
    if (!AdPlacement.values.any((p) => p.kind == AdKind.banner && isOn(p))) {
      banner.value?.dispose();
      banner.value = null;
    }
  }

  // ---------------------------------------------------------- banners
  /// Opening these screens counts as an action for full-screen ads (the
  /// ad, when one is due, appears over the screen that just opened).
  static const routeInterstitials = {
    Routes.summary: AdPlacement.interstitialSummary,
    Routes.translate: AdPlacement.interstitialTranslate,
    Routes.chat: AdPlacement.interstitialChatOpen,
    Routes.tools: AdPlacement.interstitialTools,
    Routes.textResult: AdPlacement.interstitialOcr,
  };

  /// Called by GetMaterialApp.routingCallback for every navigation.
  void onRoute(String? name, {bool isBack = false}) {
    if (name == null) return;
    final changed = name != route.value;
    Future.microtask(() => route.value = name);
    final p = routeInterstitials[name];
    if (changed && !isBack && p != null) {
      // After the new screen's first frame, so it never delays opening.
      Future.delayed(const Duration(milliseconds: 400), () {
        interstitialAfter(p);
      });
    }
  }

  /// The banner placement of the screen on top, or null for none.
  AdPlacement? get currentBanner => switch (route.value) {
    Routes.shell => switch (shellTab.value) {
      0 => AdPlacement.bannerHome,
      1 => AdPlacement.bannerDocuments,
      2 => AdPlacement.bannerScan,
      3 => AdPlacement.bannerAssistant,
      _ => AdPlacement.bannerSettings,
    },
    Routes.reader => AdPlacement.bannerReader,
    Routes.viewer => AdPlacement.bannerViewer,
    Routes.scanEditor => AdPlacement.bannerScanEditor,
    Routes.textResult => AdPlacement.bannerTextResult,
    Routes.translate => AdPlacement.bannerTranslate,
    Routes.summary => AdPlacement.bannerSummary,
    Routes.chat => AdPlacement.bannerChat,
    Routes.tools => AdPlacement.bannerTools,
    // New tool screens share the Tools banner switch (no new placements).
    Routes.billScan => AdPlacement.bannerTools,
    Routes.converter => AdPlacement.bannerTools,
    Routes.folder => AdPlacement.bannerFolder,
    Routes.adsSettings => AdPlacement.bannerAdsSettings,
    _ => null, // splash, onboarding, unnamed full-screen pages
  };

  /// Loads (or reloads for a new width) the anchored adaptive banner.
  Future<void> ensureBanner(int width) async {
    if (!supported || !canRequest.value || width <= 0) return;
    if (_bannerLoading) return;
    if (banner.value != null && _bannerWidth == width) return;
    _bannerLoading = true;
    try {
      final size =
          await AdSize.getLargeAnchoredAdaptiveBannerAdSize(width) ??
          AdSize.banner;
      final ad = BannerAd(
        adUnitId: AdsConfig.bannerUnitId,
        size: size,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (ad) {
            final old = banner.value;
            banner.value = ad as BannerAd;
            _bannerWidth = width;
            if (old != null && !identical(old, ad)) old.dispose();
          },
          onAdFailedToLoad: (ad, err) {
            ad.dispose();
            debugPrint('Banner failed: ${err.message}');
            // Try again later; nothing is shown meanwhile.
            Future.delayed(const Duration(seconds: 60), () {
              if (banner.value == null) {
                _bannerWidth = 0;
                ensureBanner(width);
              }
            });
          },
        ),
      );
      await ad.load();
    } catch (e) {
      debugPrint('Banner: $e');
    } finally {
      _bannerLoading = false;
    }
  }

  // ------------------------------------------------------ interstitials
  InterstitialAd? _interstitial;
  bool _interstitialLoading = false;
  DateTime? _lastInterstitial;
  final _counters = <String, int>{};
  bool _fullScreen = false;
  DateTime? _fullScreenClosedAt;

  void _loadInterstitial() {
    if (!supported || !canRequest.value) return;
    if (_interstitial != null || _interstitialLoading) return;
    _interstitialLoading = true;
    InterstitialAd.load(
      adUnitId: AdsConfig.interstitialUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _interstitialLoading = false;
          _interstitial = ad;
          _wakeInterstitialWaiter();
        },
        onAdFailedToLoad: (err) {
          _interstitialLoading = false;
          debugPrint('Interstitial failed: ${err.message}');
          _wakeInterstitialWaiter();
        },
      ),
    ).catchError((Object e) {
      _interstitialLoading = false;
      _wakeInterstitialWaiter();
    });
  }

  Completer<void>? _interstitialWaiter;
  void _wakeInterstitialWaiter() {
    final w = _interstitialWaiter;
    _interstitialWaiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  // ------------------------------------- first launch (v1.0.16)
  // App-open ads waited for onboarding to finish (introDone) and no
  // interstitial was ever placed in onboarding, so the very first launch
  // showed no full-screen ad at all. The splash now shows an app-open ad
  // and onboarding an interstitial on that first launch.
  bool _onboardingAdDone = false;

  @override
  bool get onboardingInterstitialWanted =>
      !introDone &&
      !_onboardingAdDone &&
      enabled(AdPlacement.interstitialOnboarding);

  @override
  bool get interstitialReady => _interstitial != null;

  @override
  void preloadOnboardingInterstitial() {
    if (onboardingInterstitialWanted) _loadInterstitial();
  }

  @override
  Future<bool> showOnboardingInterstitial({
    Duration maxWait = Duration.zero,
  }) async {
    if (!onboardingInterstitialWanted || _fullScreen) return false;
    if (_interstitial == null) {
      if (maxWait > Duration.zero) {
        _interstitialWaiter ??= Completer<void>();
        final w = _interstitialWaiter!.future;
        _loadInterstitial();
        if (!_interstitialLoading && _interstitial == null) {
          _wakeInterstitialWaiter(); // could not start loading
        }
        await w.timeout(maxWait, onTimeout: () {});
      } else {
        _loadInterstitial();
      }
    }
    final ad = _interstitial;
    if (ad == null || _fullScreen || !onboardingInterstitialWanted) {
      return false;
    }
    _onboardingAdDone = true;
    _interstitial = null;
    await _presentInterstitial(ad);
    return true;
  }

  /// Counts the action, maybe shows an interstitial, then runs [then].
  /// [then] always runs (after the ad closes, or right away when no ad
  /// shows), and its result is returned.
  Future<T> maybeShowInterstitial<T>(
    AdPlacement p, {
    required FutureOr<T> Function() then,
  }) async {
    try {
      await _maybeInterstitial(p);
    } catch (e) {
      debugPrint('Interstitial: $e');
    }
    return then();
  }

  /// Fire-and-forget form for actions that already happened.
  void interstitialAfter(AdPlacement p) =>
      unawaited(maybeShowInterstitial<void>(p, then: () {}));

  Future<void> _maybeInterstitial(AdPlacement p) async {
    if (!enabled(p) || _fullScreen) return;
    final hasOwn =
        remote.value?.interstitialEveryOverrides.containsKey(p.key) == true ||
        everyOverrides.containsKey(p.key);
    final key = hasOwn ? p.key : '_global';
    final n = (_counters[key] ?? 0) + 1;
    _counters[key] = n;
    final ad = _interstitial;
    if (ad == null) {
      _loadInterstitial();
      return;
    }
    if (n % everyFor(p) != 0) return;
    final last = _lastInterstitial;
    if (last != null &&
        DateTime.now().difference(last).inSeconds < effectiveCooldown) {
      return;
    }
    _interstitial = null;
    try {
      await _presentInterstitial(ad);
    } finally {
      _counters[key] = 0;
    }
  }

  /// Shows a loaded interstitial and waits until it is closed (or failed).
  Future<void> _presentInterstitial(InterstitialAd ad) async {
    final closed = Completer<void>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) => _fullScreen = true,
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        if (!closed.isCompleted) closed.complete();
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        if (!closed.isCompleted) closed.complete();
      },
    );
    _fullScreen = true;
    try {
      await ad.show();
      await closed.future;
    } finally {
      _fullScreen = false;
      _fullScreenClosedAt = DateTime.now();
      _lastInterstitial = DateTime.now();
      _loadInterstitial(); // preload the next one
    }
  }

  // ------------------------------------------------------------ app open
  AppOpenAd? _appOpen;
  DateTime? _appOpenLoadedAt;
  bool _appOpenLoading = false;
  DateTime? _lastAppOpen;
  Completer<void>? _appOpenWaiter;
  AppLifecycleListener? _lifecycle;
  bool _wasInBackground = false;
  int _externalFlows = 0;
  DateTime? _suppressUntil;

  /// Set once onboarding is done; app-open ads never show before that.
  bool introDone = false;

  bool get _appOpenFresh =>
      _appOpen != null &&
      _appOpenLoadedAt != null &&
      DateTime.now().difference(_appOpenLoadedAt!) < AdsConfig.appOpenExpiry;

  void _loadAppOpen() {
    if (!supported || !canRequest.value) return;
    if (_appOpenFresh || _appOpenLoading) return;
    _appOpen?.dispose();
    _appOpen = null;
    _appOpenLoading = true;
    AppOpenAd.load(
      adUnitId: AdsConfig.appOpenUnitId,
      request: const AdRequest(),
      adLoadCallback: AppOpenAdLoadCallback(
        onAdLoaded: (ad) {
          _appOpenLoading = false;
          _appOpen = ad;
          _appOpenLoadedAt = DateTime.now();
          _appOpenWaiter?.complete();
          _appOpenWaiter = null;
        },
        onAdFailedToLoad: (err) {
          _appOpenLoading = false;
          debugPrint('App open failed: ${err.message}');
          _appOpenWaiter?.complete();
          _appOpenWaiter = null;
        },
      ),
    ).catchError((Object e) {
      _appOpenLoading = false;
    });
  }

  /// After the splash: waits up to [maxWait] for an app-open ad and shows
  /// it. On the very first launch (before onboarding) only with
  /// [firstOpen] (v1.0.16: the first splash shows it too).
  @override
  Future<void> coldStart({
    Duration maxWait = const Duration(seconds: 3),
    bool firstOpen = false,
  }) async {
    if ((!introDone && !firstOpen) ||
        !enabled(AdPlacement.appOpenColdStart)) {
      return;
    }
    if (_suppressed) return; // opened to show a file
    if (!_appOpenFresh) {
      _appOpenWaiter ??= Completer<void>();
      final w = _appOpenWaiter!.future;
      _loadAppOpen();
      await w.timeout(maxWait, onTimeout: () {});
    }
    await _showAppOpen(AdPlacement.appOpenColdStart, beforeIntro: firstOpen);
  }

  Future<void> _showAppOpen(AdPlacement p, {bool beforeIntro = false}) async {
    if (!enabled(p) || _fullScreen || (!introDone && !beforeIntro)) return;
    final last = _lastAppOpen;
    if (last != null &&
        DateTime.now().difference(last).inSeconds < effectiveAppOpenCooldown) {
      return;
    }
    if (!_appOpenFresh) {
      _loadAppOpen();
      return;
    }
    final ad = _appOpen!;
    _appOpen = null;
    final closed = Completer<void>();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        if (!closed.isCompleted) closed.complete();
      },
      onAdFailedToShowFullScreenContent: (ad, _) {
        ad.dispose();
        if (!closed.isCompleted) closed.complete();
      },
    );
    _fullScreen = true;
    try {
      await ad.show();
      await closed.future;
      _lastAppOpen = DateTime.now();
    } catch (e) {
      debugPrint('App open show: $e');
    } finally {
      _fullScreen = false;
      _fullScreenClosedAt = DateTime.now();
      _loadAppOpen();
    }
  }

  void _onLifecycle(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        // A full-screen ad also pauses the app; that is not "background".
        if (!_fullScreen) _wasInBackground = true;
      case AppLifecycleState.resumed:
        if (!_wasInBackground) return;
        _wasInBackground = false;
        if (_suppressed) return;
        unawaited(_showAppOpen(AdPlacement.appOpenResume));
      default:
        break;
    }
  }

  /// No app-open ad for [d] (the app was opened to show a file).
  void suppressAppOpen(Duration d) {
    final until = DateTime.now().add(d);
    if (_suppressUntil == null || _suppressUntil!.isBefore(until)) {
      _suppressUntil = until;
    }
  }

  bool get _suppressed {
    final now = DateTime.now();
    if (_externalFlows > 0 || _fullScreen) return true;
    if (_suppressUntil != null && now.isBefore(_suppressUntil!)) return true;
    final closedAt = _fullScreenClosedAt;
    return closedAt != null && now.difference(closedAt).inSeconds < 3;
  }

  /// Runs an action that leaves the app for a moment (file picker, camera,
  /// share sheet, another app, print dialog) without an app-open ad when
  /// the user comes back.
  static Future<T> external<T>(Future<T> Function() f) async {
    final a = maybe;
    if (a == null) return f();
    a._externalFlows++;
    try {
      return await f();
    } finally {
      a._externalFlows--;
      a._suppressUntil = DateTime.now().add(const Duration(seconds: 3));
    }
  }
}
