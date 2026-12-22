import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/config/ads_config.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../services/ads_service.dart';
import '../../widgets/common.dart';
import '../../widgets/rows.dart';

/// Ads control centre: a master switch, every placement with its own
/// switch, and the frequency rules. Saved on the device; a remote JSON
/// (ADS_CONFIG_URL) can additionally switch things off or set the numbers.
class AdsSettingsView extends StatelessWidget {
  const AdsSettingsView({super.key});

  static void open() => Get.toNamed('/ads-settings');

  AdsService get ads => AdsService.to;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.xl, 22, AppSpace.xl, 6),
      child: Semantics(
        header: true,
        child: Text(
          text.toUpperCase(),
          style: tt.labelSmall!.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
            color: t.signal,
          ),
        ),
      ),
    );

    Widget placementRow(AdPlacement p) {
      final remoteOff = ads.remoteBlocks(p);
      final own =
          ads.everyOverrides[p.key] ??
          ads.remote.value?.interstitialEveryOverrides[p.key];
      final sub = <String>[
        if (p.kind == AdKind.interstitial)
          'Every ${ads.everyFor(p)} actions${own != null ? ' (own setting)' : ''}',
        if (remoteOff) 'Turned off by remote config',
      ];
      return SettingsSwitchRow(
        icon: switch (p.kind) {
          AdKind.banner => Icons.view_day_outlined,
          AdKind.interstitial => Icons.fullscreen_rounded,
          AdKind.appOpen => Icons.launch_rounded,
        },
        title: p.label,
        subtitle: sub.isEmpty ? null : sub.join(' · '),
        value: ads.local[p.key] ?? true,
        onChanged: (v) => ads.setPlacement(p, v),
      );
    }

    List<Widget> group(AdKind k) => [
      for (final p in AdPlacement.values.where((p) => p.kind == k))
        placementRow(p),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Ads settings')),
      body: Obx(() {
        ads.local.length;
        ads.everyOverrides.length;
        final remote = ads.remote.value;
        return ListView(
          padding: const EdgeInsets.only(bottom: AppSpace.x3),
          children: [
            if (!ads.supported)
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpace.l,
                  AppSpace.l,
                  AppSpace.l,
                  0,
                ),
                child: StatusBanner(
                  kind: StateKind.empty,
                  icon: AppIcons.info,
                  message:
                      AdsConfig.buildEnabled
                          ? 'Ads only run in the Android and iOS apps. '
                              'Your choices here are still saved.'
                          : 'This build was made without ads (ADS_ENABLED=false).',
                ),
              )
            else if (AdsConfig.usingTestIds)
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpace.l,
                  AppSpace.l,
                  AppSpace.l,
                  0,
                ),
                child: StatusBanner(
                  kind: StateKind.empty,
                  icon: AppIcons.info,
                  message:
                      'This build shows Google test ads. Real ad IDs are set '
                      'at build time (see README → Ads).',
                ),
              ),
            header('All ads'),
            SettingsSwitchRow(
              icon: Icons.campaign_outlined,
              title: 'Show ads',
              subtitle:
                  ads.remoteMaster
                      ? 'Master switch for every ad below'
                      : 'Turned off by remote config',
              value: ads.master.value,
              onChanged: ads.setMaster,
            ),
            header('Frequency'),
            SettingsRow.value(
              icon: Icons.repeat_rounded,
              title: 'Full-screen ad every',
              value:
                  '${remote?.interstitialEvery ?? ads.every.value} actions'
                  '${remote?.interstitialEvery != null ? ' (remote)' : ''}',
              onTap:
                  () => _number(
                    'Full-screen ad every N actions',
                    ads.every.value,
                    1,
                    50,
                    ads.setEvery,
                  ),
            ),
            SettingsRow.value(
              icon: Icons.timer_outlined,
              title: 'Minimum time between full-screen ads',
              value:
                  '${ads.effectiveCooldown} s'
                  '${remote?.interstitialCooldownSeconds != null ? ' (remote)' : ''}',
              onTap:
                  () => _number(
                    'Seconds between full-screen ads',
                    ads.cooldown.value,
                    0,
                    3600,
                    ads.setCooldown,
                  ),
            ),
            SettingsRow.value(
              icon: Icons.av_timer_rounded,
              title: 'Minimum time between app-open ads',
              value:
                  '${ads.effectiveAppOpenCooldown} s'
                  '${remote?.appOpenCooldownSeconds != null ? ' (remote)' : ''}',
              onTap:
                  () => _number(
                    'Seconds between app-open ads',
                    ads.appOpenCooldown.value,
                    0,
                    86400,
                    ads.setAppOpenCooldown,
                  ),
            ),
            SettingsRow.navigation(
              icon: Icons.tune_rounded,
              title: 'Frequency per action',
              subtitle: 'Give an action its own "every N"',
              onTap: _perActionSheet,
            ),
            header('Banners (bottom of each screen)'),
            ...group(AdKind.banner),
            header('Full-screen ads (on actions)'),
            ...group(AdKind.interstitial),
            header('App open'),
            ...group(AdKind.appOpen),
            header('Remote config'),
            SettingsRow.action(
              icon: Icons.cloud_sync_outlined,
              title:
                  AdsConfig.remoteConfigUrl.isEmpty
                      ? 'Not set for this build'
                      : 'Refresh remote config',
              subtitle:
                  AdsConfig.remoteConfigUrl.isEmpty
                      ? 'Build with ADS_CONFIG_URL to manage ads from a JSON file'
                      : (ads.remoteFetchedAt.value == null
                          ? (remote == null
                              ? 'Not loaded yet'
                              : 'Using the saved copy')
                          : 'Loaded at ${TimeOfDay.fromDateTime(ads.remoteFetchedAt.value!).format(context)}'),
              onTap:
                  AdsConfig.remoteConfigUrl.isEmpty
                      ? null
                      : () async {
                        final ok = await ads.refreshRemote();
                        Ui.toast(
                          ok
                              ? 'Remote ad rules updated'
                              : 'Couldn\'t load the remote ad rules',
                          error: !ok,
                          success: ok,
                        );
                      },
            ),
            if (ads.privacyOptionsRequired.value)
              SettingsRow.navigation(
                icon: AppIcons.privacy,
                title: 'Ad privacy choices',
                subtitle: 'Change your consent for personalised ads',
                onTap: ads.showPrivacyOptions,
              ),
            SettingsRow.action(
              icon: Icons.restart_alt_rounded,
              title: 'Reset ad settings',
              subtitle: 'All placements on, default frequency',
              onTap: () async {
                if (await Ui.confirm(
                  'Reset ad settings?',
                  'Every placement is switched back on and the frequency '
                      'goes back to the defaults.',
                  ok: 'Reset',
                )) {
                  await ads.resetToDefaults();
                }
              },
            ),
          ],
        );
      }),
    );
  }

  Future<void> _number(
    String title,
    int current,
    int min,
    int max,
    Future<void> Function(int) save,
  ) async {
    final v = await Ui.prompt(
      title,
      initial: '$current',
      hint: '$min – $max',
      keyboard: TextInputType.number,
      validate: (v) {
        final n = int.tryParse(v.trim());
        return n == null || n < min || n > max
            ? 'Enter a number from $min to $max'
            : null;
      },
    );
    final n = int.tryParse(v?.trim() ?? '');
    if (n != null) await save(n);
  }

  void _perActionSheet() => Ui.sheet(
    SheetBody(
      child: Obx(() {
        ads.everyOverrides.length;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader(
              'Frequency per action',
              subtitle: 'Empty uses the general setting.',
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final p in AdPlacement.values.where(
                    (p) => p.kind == AdKind.interstitial,
                  ))
                    SettingsRow.value(
                      icon: Icons.fullscreen_rounded,
                      title: p.label,
                      value:
                          ads.everyOverrides[p.key] == null
                              ? 'General (every ${ads.everyFor(p)})'
                              : 'Every ${ads.everyOverrides[p.key]} actions',
                      onTap: () async {
                        final v = await Ui.prompt(
                          'Every N actions: ${p.label}',
                          initial: '${ads.everyOverrides[p.key] ?? ''}',
                          hint: 'Empty = general setting',
                          keyboard: TextInputType.number,
                          validate: (v) {
                            if (v.trim().isEmpty) return null;
                            final n = int.tryParse(v.trim());
                            return n == null || n < 1 || n > 50
                                ? 'Enter 1 to 50, or leave empty'
                                : null;
                          },
                        );
                        if (v == null) return;
                        await ads.setEveryOverride(p, int.tryParse(v.trim()));
                      },
                    ),
                ],
              ),
            ),
          ],
        );
      }),
    ),
    isScrollControlled: true,
  );
}
