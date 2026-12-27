import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/models/subscription_model.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/settings/subscription_card.dart';
import 'package:provider/provider.dart';

/// Demo-mode provider (apiEnabled=false keeps network paths inert) with the
/// subscription getters overridden to inject card states.
class _FakePosProvider extends PosProvider {
  SubscriptionStatus? status;
  String? statusError;

  @override
  SubscriptionStatus? get subscriptionStatus => status;

  @override
  String? get subscriptionStatusError => statusError;

  @override
  Future<void> loadSubscriptionStatus() async {}

  void emitChange() => notifyListeners();
}

SubscriptionStatus _status(
    {String subStatus = 'trial', String gatewayStatus = '', double price = 1999}) {
  final trial = subStatus == 'trial';
  return SubscriptionStatus(
    planCode: 'pro',
    planName: 'Pro',
    status: subStatus,
    gatewayStatus: gatewayStatus,
    periodEnd: trial ? null : DateTime(2026, 9, 20),
    priceRupees: price,
    trialEndsAt: trial ? DateTime(2026, 9, 27) : null,
    trialDaysLeft: trial ? 7 : 0,
    firstChargeAt: trial ? DateTime(2026, 9, 27) : null,
  );
}

Widget _wrap(PosProvider provider) =>
    ChangeNotifierProvider<PosProvider>.value(
      value: provider,
      child: MaterialApp(
        home: Scaffold(
          body: ListView(children: const [SubscriptionCardBody()]),
        ),
      ),
    );

void main() {
  testWidgets('free offer shows nothing to pay', (tester) async {
    final provider = _FakePosProvider()
      ..status = _status(subStatus: 'active', price: 0);
    await tester.pumpWidget(_wrap(provider));
    expect(find.textContaining('free right now'), findsOneWidget);
    expect(find.textContaining('Enable auto'), findsNothing);
    expect(find.text('Pay one cycle now'), findsNothing);
  });

  testWidgets('free offer with an end date shows the date and can stop an old renewal',
      (tester) async {
    final provider = _FakePosProvider()
      ..status = _status(gatewayStatus: 'active', price: 0);
    await tester.pumpWidget(_wrap(provider));
    expect(find.textContaining('free until 27 Sep 2026'), findsOneWidget);
    expect(find.text('Cancel auto-renew'), findsOneWidget);
    expect(find.text('Pay one cycle now'), findsNothing);
  });

  testWidgets('shows plan, status and both payment actions when auto-renew is off',
      (tester) async {
    final provider = _FakePosProvider()..status = _status();
    await tester.pumpWidget(_wrap(provider));

    expect(find.text('Pro'), findsOneWidget);
    expect(find.text('Trial'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    // Trial CTA authorizes the mandate with the first charge at trial end.
    expect(find.text('Enable auto-pay'), findsOneWidget);
    expect(find.text('Pay one cycle now'), findsOneWidget);
    expect(find.text('Cancel auto-renew'), findsNothing);
    // Trial banner + countdown rows.
    expect(find.textContaining('Free trial'), findsOneWidget);
    expect(find.text('Trial ends'), findsOneWidget);
  });

  testWidgets('shows cancel only when auto-renew is live', (tester) async {
    final provider = _FakePosProvider()
      ..status = _status(subStatus: 'active', gatewayStatus: 'active');
    await tester.pumpWidget(_wrap(provider));

    expect(find.text('On'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Enable auto-renew'), findsNothing);
    expect(find.text('Enable auto-pay'), findsNothing);
    expect(find.text('Pay one cycle now'), findsNothing);
    expect(find.text('Cancel auto-renew'), findsOneWidget);
  });

  testWidgets('trial with auto-pay armed shows first charge and cancel',
      (tester) async {
    final provider = _FakePosProvider()
      ..status = _status(subStatus: 'trial', gatewayStatus: 'active');
    await tester.pumpWidget(_wrap(provider));

    expect(find.text('On'), findsOneWidget);
    expect(find.text('First charge'), findsOneWidget);
    expect(find.text('Cancel auto-renew'), findsOneWidget);
    expect(find.text('Enable auto-pay'), findsNothing);
  });

  testWidgets('shows the load error when no status is available',
      (tester) async {
    final provider = _FakePosProvider()..statusError = 'No subscription on file';
    await tester.pumpWidget(_wrap(provider));

    expect(find.text('No subscription on file'), findsOneWidget);
    expect(find.text('Enable auto-renew'), findsNothing);
  });

  testWidgets('rebuilds when the provider notifies (webhook-driven refresh)',
      (tester) async {
    final provider = _FakePosProvider()..status = _status();
    await tester.pumpWidget(_wrap(provider));
    expect(find.text('Off'), findsOneWidget);

    provider.status = _status(subStatus: 'active', gatewayStatus: 'active');
    provider.emitChange();
    await tester.pump();

    expect(find.text('On'), findsOneWidget);
    expect(find.text('Cancel auto-renew'), findsOneWidget);
  });

  testWidgets('does not overflow on narrow mobile screen widths',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final provider = _FakePosProvider()..status = _status();
    await tester.pumpWidget(
      ChangeNotifierProvider<PosProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Container(
                padding: const EdgeInsets.all(18),
                child: const SubscriptionCardBody(),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Pay one cycle now'), findsOneWidget);
    expect(find.text('Enable auto-pay'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
