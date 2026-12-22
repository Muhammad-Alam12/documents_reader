import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// Everything about ads that can change without touching code lives here:
/// ad unit IDs (Google's official TEST IDs by default, overridable with
/// `--dart-define` / config/dart_defines.json), the placement registry and
/// the default frequency rules. See README → "Ads".
///
/// The native App IDs are NOT read here: Android takes
/// `ADMOB_ANDROID_APP_ID` from the dart-defines in
/// android/app/build.gradle.kts (manifest placeholder), and iOS reads
/// `ADMOB_IOS_APP_ID` from ios/Flutter/{Debug,Release}.xcconfig.
class AdsConfig {
  AdsConfig._();

  // ------------------------------------------------- Google TEST IDs
  // https://developers.google.com/admob/android/test-ads
  // https://developers.google.com/admob/ios/test-ads
  static const testAndroidAppId = 'ca-app-pub-3940256099942544~3347511713';
  static const testIosAppId = 'ca-app-pub-3940256099942544~1458002511';
  static const _testAndroidBanner = 'ca-app-pub-3940256099942544/9214589741';
  static const _testAndroidInterstitial =
      'ca-app-pub-3940256099942544/1033173712';
  static const _testAndroidAppOpen = 'ca-app-pub-3940256099942544/9257395921';
  static const _testIosBanner = 'ca-app-pub-3940256099942544/2435281174';
  static const _testIosInterstitial = 'ca-app-pub-3940256099942544/4411468910';
  static const _testIosAppOpen = 'ca-app-pub-3940256099942544/5575463023';

  // --------------------------------------------- dart-define overrides
  /// Master build switch: `ADS_ENABLED=false` compiles a build with no ads.
  static const buildEnabled = bool.fromEnvironment(
    'ADS_ENABLED',
    defaultValue: true,
  );

  /// Optional URL of a JSON file with the remote ad rules (see README).
  static const remoteConfigUrl = String.fromEnvironment('ADS_CONFIG_URL');

  /// Comma-separated test device IDs (shown in logcat on first ad request).
  static const testDeviceIds = String.fromEnvironment('ADMOB_TEST_DEVICE_IDS');

  static const _androidBanner = String.fromEnvironment(
    'ADMOB_ANDROID_BANNER_ID',
  );
  static const _androidInterstitial = String.fromEnvironment(
    'ADMOB_ANDROID_INTERSTITIAL_ID',
  );
  static const _androidAppOpen = String.fromEnvironment(
    'ADMOB_ANDROID_APP_OPEN_ID',
  );
  static const _iosBanner = String.fromEnvironment('ADMOB_IOS_BANNER_ID');
  static const _iosInterstitial = String.fromEnvironment(
    'ADMOB_IOS_INTERSTITIAL_ID',
  );
  static const _iosAppOpen = String.fromEnvironment('ADMOB_IOS_APP_OPEN_ID');

  /// Ads run only in the Android and iOS apps (not in tests or desktop).
  static bool get platformSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// An empty or missing define falls back to Google's test unit.
  static String _pick(String v, String test) =>
      v.trim().isEmpty ? test : v.trim();

  /// Order: remote config (when it names a unit) -> build define ->
  /// Google's test unit. See [AdsRemoteConfig].
  static String get bannerUnitId {
    final rc = AdsRemoteConfig.current;
    return Platform.isIOS
        ? _pick(rc.iosBannerId, _pick(_iosBanner, _testIosBanner))
        : _pick(rc.androidBannerId, _pick(_androidBanner, _testAndroidBanner));
  }

  static String get interstitialUnitId {
    final rc = AdsRemoteConfig.current;
    return Platform.isIOS
        ? _pick(
          rc.iosInterstitialId,
          _pick(_iosInterstitial, _testIosInterstitial),
        )
        : _pick(
          rc.androidInterstitialId,
          _pick(_androidInterstitial, _testAndroidInterstitial),
        );
  }

  static String get appOpenUnitId {
    final rc = AdsRemoteConfig.current;
    return Platform.isIOS
        ? _pick(rc.iosAppOpenId, _pick(_iosAppOpen, _testIosAppOpen))
        : _pick(
          rc.androidAppOpenId,
          _pick(_androidAppOpen, _testAndroidAppOpen),
        );
  }

  /// True while the build still uses Google's test units.
  static bool get usingTestIds =>
      bannerUnitId.startsWith('ca-app-pub-3940256099942544/') &&
      interstitialUnitId.startsWith('ca-app-pub-3940256099942544/');

  // ------------------------------------------------- default rules
  /// Show an interstitial on every Nth eligible action.
  static const defaultInterstitialEvery = 3;

  /// Minimum seconds between two interstitials.
  static const defaultInterstitialCooldown = 60;

  /// Minimum seconds between two app-open ads.
  static const defaultAppOpenCooldown = 120;

  /// A loaded app-open ad is discarded after this long (Google: 4 hours).
  static const defaultAppOpenExpiryMinutes = 240;
  static Duration get appOpenExpiry =>
      Duration(minutes: AdsRemoteConfig.current.appOpenExpiryMinutes);

  /// Remote config fetch limit at start-up.
  static const remoteTimeout = Duration(seconds: 5);
}

enum AdKind { banner, interstitial, appOpen }

/// Every ad setting that a remote config may change, in ONE model whose
/// defaults are exactly the app's built-in behaviour (so with no remote
/// config nothing changes). Read everywhere through [AdsRemoteConfig.current].
///
/// Sources today: the optional `ADS_CONFIG_URL` JSON (AdsService.refreshRemote
/// feeds it through [AdsService.applyRemoteConfig]).
///
/// TODO(firebase-remote-config): when a Firebase project and
/// google-services.json exist, add `firebase_core` + `firebase_remote_config`,
/// call `Firebase.initializeApp()` in main(), then after
/// `FirebaseRemoteConfig.instance.fetchAndActivate()` pass
/// `{for (final k in AdsRemoteConfig.keys) k: rc.getValue(k).asString()}`
/// (skipping empty strings) to `AdsService.to.applyRemoteConfig(map)`, and
/// listen to `rc.onConfigUpdated` the same way. Every value may arrive as a
/// string; [AdsRemoteConfig.fromMap] parses strings, numbers, booleans and
/// JSON text. Keys and JSON shape: README -> "Firebase Remote Config".
@immutable
class AdsRemoteConfig {
  /// Master switch for every ad.
  final bool adsEnabled;

  /// Switches per ad kind.
  final bool bannerEnabled;
  final bool interstitialEnabled;
  final bool appOpenEnabled;

  /// AdMob unit IDs; empty = the build's define, then Google's test unit.
  /// (The AdMob *App* ID lives in the Android manifest / iOS Info.plist and
  /// cannot change at run time.)
  final String androidBannerId;
  final String androidInterstitialId;
  final String androidAppOpenId;
  final String iosBannerId;
  final String iosInterstitialId;
  final String iosAppOpenId;

  /// Frequency rules (defaults used until the user changes them in Ads
  /// settings; the remote values themselves are applied as remote rules).
  final int interstitialEvery;
  final int interstitialCooldownSeconds;
  final int appOpenCooldownSeconds;
  final int appOpenExpiryMinutes;

  /// Per-placement switches and interstitial frequency, by [AdPlacement.key].
  final Map<String, bool> placements;
  final Map<String, int> interstitialEveryOverrides;

  const AdsRemoteConfig({
    this.adsEnabled = true,
    this.bannerEnabled = true,
    this.interstitialEnabled = true,
    this.appOpenEnabled = true,
    this.androidBannerId = '',
    this.androidInterstitialId = '',
    this.androidAppOpenId = '',
    this.iosBannerId = '',
    this.iosInterstitialId = '',
    this.iosAppOpenId = '',
    this.interstitialEvery = AdsConfig.defaultInterstitialEvery,
    this.interstitialCooldownSeconds = AdsConfig.defaultInterstitialCooldown,
    this.appOpenCooldownSeconds = AdsConfig.defaultAppOpenCooldown,
    this.appOpenExpiryMinutes = AdsConfig.defaultAppOpenExpiryMinutes,
    this.placements = const {},
    this.interstitialEveryOverrides = const {},
  });

  /// Today's behaviour.
  static const defaults = AdsRemoteConfig();

  /// The values in force (defaults until a remote config is applied).
  static AdsRemoteConfig current = defaults;

  /// Remote Config parameter keys (flat, Firebase style).
  static const kAdsEnabled = 'ads_enabled';
  static const kBannerEnabled = 'banner_enabled';
  static const kInterstitialEnabled = 'interstitial_enabled';
  static const kAppOpenEnabled = 'app_open_enabled';
  static const kAndroidBannerId = 'admob_android_banner_id';
  static const kAndroidInterstitialId = 'admob_android_interstitial_id';
  static const kAndroidAppOpenId = 'admob_android_app_open_id';
  static const kIosBannerId = 'admob_ios_banner_id';
  static const kIosInterstitialId = 'admob_ios_interstitial_id';
  static const kIosAppOpenId = 'admob_ios_app_open_id';
  static const kInterstitialEvery = 'interstitial_every';
  static const kInterstitialCooldown = 'interstitial_cooldown_seconds';
  static const kAppOpenCooldown = 'app_open_cooldown_seconds';
  static const kAppOpenExpiry = 'app_open_expiry_minutes';
  static const kPlacements = 'placements';
  static const kEveryOverrides = 'interstitial_every_overrides';

  static const keys = [
    kAdsEnabled,
    kBannerEnabled,
    kInterstitialEnabled,
    kAppOpenEnabled,
    kAndroidBannerId,
    kAndroidInterstitialId,
    kAndroidAppOpenId,
    kIosBannerId,
    kIosInterstitialId,
    kIosAppOpenId,
    kInterstitialEvery,
    kInterstitialCooldown,
    kAppOpenCooldown,
    kAppOpenExpiry,
    kPlacements,
    kEveryOverrides,
  ];

  /// True when ads of [kind] may show (master + kind switch).
  bool allows(AdKind kind) =>
      adsEnabled &&
      switch (kind) {
        AdKind.banner => bannerEnabled,
        AdKind.interstitial => interstitialEnabled,
        AdKind.appOpen => appOpenEnabled,
      };

  static bool? _bool(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = '${v ?? ''}'.trim().toLowerCase();
    if (const {'true', '1', 'yes', 'on'}.contains(s)) return true;
    if (const {'false', '0', 'no', 'off'}.contains(s)) return false;
    return null;
  }

  static int? _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}'.trim());
  }

  static String? _str(Object? v) => v is String ? v.trim() : null;

  /// A map from an object or from JSON text (Remote Config sends strings).
  static Map<String, Object?>? _map(Object? v) {
    if (v is Map) return v.map((k, v) => MapEntry('$k', v));
    if (v is String && v.trim().startsWith('{')) {
      try {
        final j = jsonDecode(v);
        if (j is Map) return j.map((k, v) => MapEntry('$k', v));
      } catch (_) {}
    }
    return null;
  }

  /// Applies the keys present in [m] on top of [base]; unknown keys and
  /// unreadable values are ignored. Also accepts the older remote JSON's
  /// `enabled` for [adsEnabled].
  factory AdsRemoteConfig.fromMap(
    Map<String, Object?> m, {
    AdsRemoteConfig base = defaults,
  }) {
    final p = _map(m[kPlacements]);
    final o = _map(m[kEveryOverrides]);
    int? positive(Object? v) {
      final n = _int(v);
      return n != null && n > 0 ? n : null;
    }

    int? nonNegative(Object? v) {
      final n = _int(v);
      return n != null && n >= 0 ? n : null;
    }

    return AdsRemoteConfig(
      adsEnabled:
          _bool(m[kAdsEnabled]) ?? _bool(m['enabled']) ?? base.adsEnabled,
      bannerEnabled: _bool(m[kBannerEnabled]) ?? base.bannerEnabled,
      interstitialEnabled:
          _bool(m[kInterstitialEnabled]) ?? base.interstitialEnabled,
      appOpenEnabled: _bool(m[kAppOpenEnabled]) ?? base.appOpenEnabled,
      androidBannerId: _str(m[kAndroidBannerId]) ?? base.androidBannerId,
      androidInterstitialId:
          _str(m[kAndroidInterstitialId]) ?? base.androidInterstitialId,
      androidAppOpenId: _str(m[kAndroidAppOpenId]) ?? base.androidAppOpenId,
      iosBannerId: _str(m[kIosBannerId]) ?? base.iosBannerId,
      iosInterstitialId: _str(m[kIosInterstitialId]) ?? base.iosInterstitialId,
      iosAppOpenId: _str(m[kIosAppOpenId]) ?? base.iosAppOpenId,
      interstitialEvery:
          positive(m[kInterstitialEvery]) ?? base.interstitialEvery,
      interstitialCooldownSeconds:
          nonNegative(m[kInterstitialCooldown]) ??
          base.interstitialCooldownSeconds,
      appOpenCooldownSeconds:
          nonNegative(m[kAppOpenCooldown]) ?? base.appOpenCooldownSeconds,
      appOpenExpiryMinutes:
          positive(m[kAppOpenExpiry]) ?? base.appOpenExpiryMinutes,
      placements:
          p == null
              ? base.placements
              : {
                for (final e in p.entries)
                  if (_bool(e.value) != null) e.key: _bool(e.value)!,
              },
      interstitialEveryOverrides:
          o == null
              ? base.interstitialEveryOverrides
              : {
                for (final e in o.entries)
                  if (positive(e.value) != null) e.key: positive(e.value)!,
              },
    );
  }

  Map<String, Object?> toMap() => {
    kAdsEnabled: adsEnabled,
    kBannerEnabled: bannerEnabled,
    kInterstitialEnabled: interstitialEnabled,
    kAppOpenEnabled: appOpenEnabled,
    kAndroidBannerId: androidBannerId,
    kAndroidInterstitialId: androidInterstitialId,
    kAndroidAppOpenId: androidAppOpenId,
    kIosBannerId: iosBannerId,
    kIosInterstitialId: iosInterstitialId,
    kIosAppOpenId: iosAppOpenId,
    kInterstitialEvery: interstitialEvery,
    kInterstitialCooldown: interstitialCooldownSeconds,
    kAppOpenCooldown: appOpenCooldownSeconds,
    kAppOpenExpiry: appOpenExpiryMinutes,
    kPlacements: placements,
    kEveryOverrides: interstitialEveryOverrides,
  };
}

/// Every place an ad can appear. The [key] is what the in-app Ads screen
/// stores and what the remote JSON uses under "placements".
enum AdPlacement {
  // Banners (one per screen).
  bannerHome('banner_home', 'Home', AdKind.banner),
  bannerDocuments('banner_documents', 'Documents', AdKind.banner),
  bannerScan('banner_scan', 'Scan tab', AdKind.banner),
  bannerAssistant('banner_assistant', 'AI tab', AdKind.banner),
  bannerSettings('banner_settings', 'Settings', AdKind.banner),
  bannerReader('banner_reader', 'PDF reader', AdKind.banner),
  bannerViewer(
    'banner_viewer',
    'File viewer (sheets, slides, text)',
    AdKind.banner,
  ),
  bannerScanEditor('banner_scan_editor', 'Scan editor', AdKind.banner),
  bannerTextResult('banner_text_result', 'Extracted text', AdKind.banner),
  bannerTranslate('banner_translate', 'Translate', AdKind.banner),
  bannerSummary('banner_summary', 'AI summary', AdKind.banner),
  bannerChat('banner_chat', 'Chat with document', AdKind.banner),
  bannerTools('banner_tools', 'PDF tools', AdKind.banner),
  bannerFolder('banner_folder', 'History / Favorites list', AdKind.banner),
  bannerAdsSettings(
    'banner_ads_settings',
    'Ads settings screen',
    AdKind.banner,
  ),

  // Interstitials (one per kind of action).
  interstitialOpenDocument(
    'interstitial_open_document',
    'Open a document',
    AdKind.interstitial,
  ),
  interstitialImport(
    'interstitial_import',
    'Import files',
    AdKind.interstitial,
  ),
  interstitialScan(
    'interstitial_scan',
    'Scan / save a scan',
    AdKind.interstitial,
  ),
  interstitialOcr(
    'interstitial_ocr',
    'Extract text (OCR)',
    AdKind.interstitial,
  ),
  interstitialSummary(
    'interstitial_summary',
    'Open AI summary',
    AdKind.interstitial,
  ),
  interstitialTranslate(
    'interstitial_translate',
    'Open Translate',
    AdKind.interstitial,
  ),
  interstitialChatOpen(
    'interstitial_chat_open',
    'Open chat with a document',
    AdKind.interstitial,
  ),
  interstitialChatSend(
    'interstitial_chat_send',
    'Send a chat message',
    AdKind.interstitial,
  ),
  interstitialTools(
    'interstitial_tools',
    'Run a PDF tool',
    AdKind.interstitial,
  ),
  interstitialExport(
    'interstitial_export',
    'Export / convert / save a copy',
    AdKind.interstitial,
  ),
  interstitialShare('interstitial_share', 'Share', AdKind.interstitial),
  interstitialOnboarding(
    'interstitial_onboarding',
    'Onboarding (first launch)',
    AdKind.interstitial,
  ),

  // App open.
  appOpenColdStart('app_open_cold_start', 'App open: on start', AdKind.appOpen),
  appOpenResume(
    'app_open_resume',
    'App open: back from background',
    AdKind.appOpen,
  );

  const AdPlacement(this.key, this.label, this.kind);
  final String key;
  final String label;
  final AdKind kind;

  static AdPlacement? byKey(String k) =>
      values.where((p) => p.key == k).firstOrNull;
}
