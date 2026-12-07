import 'package:flutter/material.dart';
import 'package:omi/branding/app_brand.dart';

import 'package:omi/pages/apps/widgets/omi_web_page.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/platform/platform_manager.dart';

/// The Hollamuse device storefront or the official website.
Uri omiShopUrl(String source) => Uri.parse(AppBrand.deviceStoreUrl);

/// Opens the Hollamuse storefront in the app and records the entry point in analytics.
Future<void> openOmiShop(BuildContext context, {required String source}) async {
  PlatformManager.instance.analytics.getOmiDeviceClicked();
  PlatformManager.instance.analytics.track('Omi Shop Opened', properties: {'source': source});
  final title = context.l10n.getOmiDevice;
  // Presented as a sheet that slides up, with Close rather than Back: it is a detour, not a step.
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => OmiWebPage(title: title, url: omiShopUrl(source), showClose: true),
    ),
  );
}
