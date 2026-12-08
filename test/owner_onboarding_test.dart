import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/api/api_client.dart';
import 'package:food_pos/models/subscription_model.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/auth/org_registration_screen.dart';
import 'package:food_pos/screens/dashboard/first_shift_guide.dart';
import 'package:provider/provider.dart';

class _RegistrationProvider extends PosProvider {
  int registrations = 0;
  final setupAttempts = <String>[];

  @override
  Future<RegisterOrgResult> registerOrg({
    required String orgName,
    required String ownerName,
    required String email,
    required String password,
    required String outletName,
    String phone = '',
    String terminal = 'Counter 1',
  }) async {
    registrations++;
    return RegisterOrgResult(
      orgCode: 'ABCD2345',
      orgId: 'restaurant-1',
      orgName: orgName,
      adminPin: '8012',
    );
  }

  @override
  Future<void> bootstrapOrg(String code) async {
    setupAttempts.add(code);
    if (setupAttempts.length == 1) {
      throw NetworkException('device options offline');
    }
  }
}

void main() {
  testWidgets('iOS registration succeeds even when device setup must retry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _RegistrationProvider();
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<PosProvider>.value(
        value: provider,
        child: const MaterialApp(home: OrgRegistrationScreen()),
      ),
    );
    final submit = find.text('Start 7-day free trial');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(provider.registrations, 0);
    expect(find.text('This field is required'), findsWidgets);

    final passwordPrompt = find.textContaining(
      RegExp('auto-pay|mandate|day 8'),
    );
    expect(passwordPrompt, findsNothing);
    final fields = find.byType(TextFormField);
    for (final (index, value) in [
      (0, 'My Restaurant'),
      (1, 'Owner'),
      (2, 'owner@example.test'),
      (4, 'test-password'),
      (5, 'Main Outlet'),
    ]) {
      await tester.enterText(fields.at(index), value);
    }
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(provider.registrations, 1);
    expect(provider.setupAttempts, ['ABCD2345']);
    expect(find.text('Your organization is ready'), findsOneWidget);
    expect(find.text('ABCD2345'), findsOneWidget);
    expect(find.text('8012'), findsOneWidget);
    expect(find.textContaining('Check your connection'), findsOneWidget);
    expect(passwordPrompt, findsNothing);

    await tester.tap(find.text('Retry device setup'));
    await tester.pumpAndSettle();
    expect(provider.registrations, 1);
    expect(provider.setupAttempts, ['ABCD2345', 'ABCD2345']);
    expect(find.text('Continue to PIN login'), findsOneWidget);
    expect(find.textContaining('This device is set up.'), findsOneWidget);
  }, variant: TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('practice completes and restarts without a live POS provider', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: PracticeBillScreen()));
    expect(
      find.text('Practice only · Nothing is saved or printed'),
      findsOneWidget,
    );
    for (final action in [
      'Add Masala Chai · ₹50',
      'Simulate sending the KOT',
      'Simulate taking ₹50 cash',
    ]) {
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(find.text('Practice bill complete'), findsOneWidget);
    expect(find.textContaining('add anything to reports'), findsOneWidget);
    await tester.tap(find.text('Practice again'));
    await tester.pumpAndSettle();
    expect(find.text('Add Masala Chai · ₹50'), findsOneWidget);
  });
}
