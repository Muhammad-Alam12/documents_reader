// v1.0.12: every ad setting comes from one AdsRemoteConfig whose defaults are
// the app's built-in values, ready for Firebase Remote Config.
import 'package:docu_ai/app/core/config/ads_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => AdsRemoteConfig.current = AdsRemoteConfig.defaults);

  test('defaults equal the built-in behaviour', () {
    const d = AdsRemoteConfig.defaults;
    expect(d.adsEnabled && d.bannerEnabled, isTrue);
    expect(d.interstitialEnabled && d.appOpenEnabled, isTrue);
    expect(d.interstitialEvery, AdsConfig.defaultInterstitialEvery);
    expect(
      d.interstitialCooldownSeconds,
      AdsConfig.defaultInterstitialCooldown,
    );
    expect(d.appOpenCooldownSeconds, AdsConfig.defaultAppOpenCooldown);
    expect(AdsConfig.appOpenExpiry, const Duration(hours: 4));
    expect(d.androidBannerId, isEmpty); // -> build define -> Google test id
    for (final k in AdKind.values) {
      expect(d.allows(k), isTrue);
    }
  });

  test('Remote Config style values (strings, JSON text) are parsed', () {
    final rc = AdsRemoteConfig.fromMap({
      'ads_enabled': 'true',
      'interstitial_enabled': 'false',
      'app_open_enabled': false,
      'admob_android_banner_id': 'ca-app-pub-1/2',
      'interstitial_every': '4',
      'interstitial_cooldown_seconds': 90,
      'app_open_expiry_minutes': 'oops', // ignored
      'placements': '{"banner_home": false, "banner_reader": "true"}',
      'interstitial_every_overrides': {'interstitial_open_document': '2'},
      'unknown_key': 1,
    });
    expect(rc.interstitialEnabled, isFalse);
    expect(rc.allows(AdKind.interstitial), isFalse);
    expect(rc.allows(AdKind.appOpen), isFalse);
    expect(rc.allows(AdKind.banner), isTrue);
    expect(rc.androidBannerId, 'ca-app-pub-1/2');
    expect(rc.interstitialEvery, 4);
    expect(rc.interstitialCooldownSeconds, 90);
    expect(rc.appOpenExpiryMinutes, AdsConfig.defaultAppOpenExpiryMinutes);
    expect(rc.placements, {'banner_home': false, 'banner_reader': true});
    expect(rc.interstitialEveryOverrides, {'interstitial_open_document': 2});
    // Round trip, and keys not given keep the base value.
    final again = AdsRemoteConfig.fromMap(rc.toMap());
    expect(again.toMap(), rc.toMap());
    final partial = AdsRemoteConfig.fromMap({'banner_enabled': '0'}, base: rc);
    expect(partial.bannerEnabled, isFalse);
    expect(partial.interstitialEvery, 4);
    // The older remote JSON's "enabled" still works.
    expect(AdsRemoteConfig.fromMap({'enabled': false}).adsEnabled, isFalse);
    expect(AdsRemoteConfig.keys.toSet(), rc.toMap().keys.toSet());
  });

  test('applied config drives the ad expiry', () {
    AdsRemoteConfig.current = AdsRemoteConfig.fromMap({
      'app_open_expiry_minutes': 30,
    });
    expect(AdsConfig.appOpenExpiry, const Duration(minutes: 30));
  });
}
