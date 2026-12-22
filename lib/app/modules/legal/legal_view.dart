import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/ui_helpers.dart';
import '../../routes/app_routes.dart';
import '../../services/ads_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';

/// A legal page bundled with the app.
enum LegalDoc {
  privacy('privacy', 'Privacy Policy', 'assets/legal/privacy.md'),
  terms('terms', 'Terms & Conditions', 'assets/legal/terms.md');

  const LegalDoc(this.key, this.title, this.asset);

  /// Route argument (enum names may be obfuscated in release builds).
  final String key;
  final String title;
  final String asset;

  /// Web copy (empty until it is published; see AppConstants).
  String get url => switch (this) {
    LegalDoc.privacy => AppConstants.privacyUrl,
    LegalDoc.terms => AppConstants.termsUrl,
  };
}

/// Privacy Policy / Terms & Conditions, rendered in the app from the bundled
/// Markdown (works offline), with "Open in browser" for the web copy.
class LegalView extends StatefulWidget {
  const LegalView({super.key});

  static Future<void>? open(LegalDoc doc) =>
      Get.toNamed(Routes.legal, arguments: doc.key);

  @override
  State<LegalView> createState() => _LegalViewState();
}

class _LegalViewState extends State<LegalView> {
  late final LegalDoc doc =
      LegalDoc.values.firstWhereOrNull((d) => d.key == Get.arguments) ??
      LegalDoc.privacy;
  late final Future<String> _text = rootBundle.loadString(doc.asset);

  Future<void> _openInBrowser() async {
    final url = doc.url.trim();
    if (url.isEmpty) {
      Ui.toast(
        'The web version is not published yet. This page is the full text.',
      );
      return;
    }
    try {
      final ok = await AdsService.external(
        () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      );
      if (!ok) Ui.toast('No browser found to open the page', error: true);
    } catch (_) {
      Ui.toast('No browser found to open the page', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          AppIconButton(
            icon: AppIcons.open,
            tooltip: 'Open in browser',
            onPressed: _openInBrowser,
          ),
        ],
      ),
      body: FutureBuilder<String>(
        future: _text,
        builder: (context, snap) {
          if (snap.hasError) {
            return StateView.error(
              message: 'This page could not be loaded.',
              onAction: () => setState(() {}),
            );
          }
          if (!snap.hasData) return const StateView.loading();
          return ListView(
            padding: pageInsets(context, top: AppSpace.l),
            children: [
              Md(snap.data!),
              const SizedBox(height: AppSpace.xl),
              AppButton.secondary(
                'Open in browser',
                icon: AppIcons.open,
                expand: true,
                onPressed: _openInBrowser,
              ),
            ],
          );
        },
      ),
    );
  }
}
