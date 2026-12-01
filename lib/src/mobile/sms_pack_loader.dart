import 'package:flutter/services.dart';

import '../core/parser.dart';
import '../core/sms_pack.dart';
import '../ui_shared/currency_controller.dart';

Future<void> loadSmsPacks([AssetBundle? bundle]) async {
  final assetBundle = bundle ?? rootBundle;
  final manifest = await AssetManifest.loadFromAssetBundle(assetBundle);
  final jsons = await Future.wait([
    for (final path in manifest.listAssets())
      if (path.startsWith('assets/packs/') && path.endsWith('.json'))
        assetBundle.loadString(path),
  ]);
  SmsParser.registerPacks(SmsPack.loadAll(jsons));
}

void bindSmsRegion(CurrencyController controller) {
  void updateRegion() {
    SmsParser.region = controller.profile.country;
    SmsParser.currency = controller.profile.code;
  }

  updateRegion();
  controller.addListener(updateRegion);
}
