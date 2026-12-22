import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../core/theme/app_tokens.dart';
import '../services/ads_service.dart';

/// Hosts the one anchored adaptive banner at the very bottom of the app,
/// under every screen (wired in GetMaterialApp.builder).
///
/// The banner sits *below* each screen rather than on top of it, so it can
/// never cover a bottom navigation bar, the chat composer or the reader
/// toolbars: those screens simply get a little less height. The banner
/// shown follows the screen on top (each screen has its own placement
/// switch); it hides on the splash and onboarding, on unnamed full-screen
/// pages, and while the keyboard is open.
class AdBannerHost extends StatelessWidget {
  const AdBannerHost({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ads = AdsService.maybe;
    if (ads == null) return child;
    final mq = MediaQuery.of(context);
    return Obx(() {
      // `supported` first: until the SDK has started nothing else is
      // listened to.
      final placement = ads.supported ? ads.currentBanner : null;
      final wanted =
          placement != null &&
          ads.enabled(placement) &&
          mq.viewInsets.bottom == 0;
      if (wanted) {
        final width = (mq.size.width - mq.padding.horizontal).truncate();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => ads.ensureBanner(width),
        );
      }
      final ad = wanted ? ads.banner.value : null;
      // The tree shape never changes (only the bottom part's content), so
      // the navigator below keeps its state when the banner comes and goes.
      return Column(
        children: [
          Expanded(
            child: MediaQuery(
              data:
                  ad == null
                      ? mq
                      : mq.copyWith(
                        padding: mq.padding.copyWith(bottom: 0),
                        viewPadding: mq.viewPadding.copyWith(bottom: 0),
                      ),
              child: child,
            ),
          ),
          if (ad != null)
            Material(
              color: context.tokens.surface,
              child: SafeArea(
                top: false,
                child: Semantics(
                  label: 'Advertisement',
                  container: true,
                  child: SizedBox(
                    width: ad.size.width.toDouble(),
                    height: ad.size.height.toDouble(),
                    child: AdWidget(key: ValueKey(ad.hashCode), ad: ad),
                  ),
                ),
              ),
            ),
        ],
      );
    });
  }
}
