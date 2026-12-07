import 'package:flutter_test/flutter_test.dart';

import 'package:omi/branding/app_brand.dart';
import 'package:omi/models/subscription.dart';
import 'package:omi/providers/usage_provider.dart';

void main() {
  test('China release disables pricing and billing even with a visible subscription response', () async {
    final provider = UsageProvider();
    addTearDown(provider.dispose);
    expect(provider.showSubscriptionUI, !AppBrand.chinaRelease);
    provider.debugSetSubscription(
      UserSubscriptionResponse(
        subscription: Subscription(plan: PlanType.basic, status: SubscriptionStatus.active),
        transcriptionSecondsUsed: 0,
        transcriptionSecondsLimit: 3600,
        wordsTranscribedUsed: 0,
        wordsTranscribedLimit: 0,
        insightsGainedUsed: 0,
        insightsGainedLimit: 0,
        showSubscriptionUi: true,
      ),
    );
    expect(provider.showSubscriptionUI, !AppBrand.chinaRelease);
    expect(provider.isOutOfCredits, isFalse);

    if (AppBrand.chinaRelease) {
      await provider.loadAvailablePlans();
      expect(provider.availablePlans, isNull);
      expect(await provider.createUserCheckoutSession(priceId: 'unused'), isNull);
      expect(await provider.upgradeUserSubscription(priceId: 'unused'), isNull);
      expect(await provider.openCustomerPortal(), isNull);
      expect(await provider.cancelUserSubscription(), isFalse);
      expect(provider.error, isNull);
    }
  });
}
