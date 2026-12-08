import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/main.dart' as app;
import 'package:food_pos/models/staff_model.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/auth/org_setup_screen.dart';
import 'package:food_pos/screens/auth/pin_login_screen.dart';
import 'package:food_pos/screens/shell/main_adaptive_shell.dart';
import 'package:food_pos/screens/shift/open_shift_screen.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Logs into the E2E Test Kitchen tenant on the running device/simulator.
/// Point FOODPOS_API_URL at a test backend with this organization and supply
/// the organization code and owner PIN:
/// `--dart-define=FOODPOS_E2E_ORG=<code> --dart-define=FOODPOS_E2E_PIN=<pin>`.
const _e2eOrg = String.fromEnvironment('FOODPOS_E2E_ORG');
const _e2ePin = String.fromEnvironment('FOODPOS_E2E_PIN');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('E2E login with org code + admin PIN', (tester) async {
    if (_e2eOrg.isEmpty || _e2ePin.isEmpty) {
      markTestSkipped('Set FOODPOS_E2E_ORG and FOODPOS_E2E_PIN to run.');
      return;
    }
    // Start unpaired without clearing a device's existing preferences.
    // Pairing and staff authentication still use the real test backend.
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const app.RestoPosApp());

    Future<void> waitFor(Finder screen) async {
      for (var i = 0; i < 40 && screen.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(screen, findsOneWidget);
      await tester.pumpAndSettle();
    }

    final setup = find.byType(OrgSetupScreen);
    await waitFor(setup);
    final provider = tester.element(setup).read<PosProvider>();
    await tester.enterText(find.byType(TextField).first, _e2eOrg);
    final continueButton = find.widgetWithText(ElevatedButton, 'Continue');
    await tester.ensureVisible(continueButton);
    await tester.tap(continueButton);
    await waitFor(find.byType(PinLoginScreen));
    expect(provider.orgCode, _e2eOrg);
    expect(provider.currentStaff, isNull);

    // Shared terminals require a profile choice; a single profile is named
    // and already selected.
    final picker = find.textContaining('Choose profile');
    if (picker.evaluate().isNotEmpty) {
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final owner = find.widgetWithText(ListTile, 'E2E Owner');
      await tester.ensureVisible(owner);
      await tester.tap(owner);
      await tester.pumpAndSettle();
    }
    expect(find.text('E2E Owner'), findsOneWidget);

    for (final d in _e2ePin.split('')) {
      final key = find.text(d).last;
      await tester.ensureVisible(key);
      await tester.tap(key);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(
      provider.currentStaff,
      isNull,
      reason: 'PIN entry must wait for Enter',
    );
    final enter = find.widgetWithText(ElevatedButton, 'Enter');
    await tester.ensureVisible(enter);
    await tester.tap(enter);
    await waitFor(
      find.byWidgetPredicate(
        (widget) => widget is MainAdaptiveShell || widget is OpenShiftScreen,
      ),
    );
    expect(provider.currentStaff?.name, 'E2E Owner');
    expect(provider.currentStaff?.role, StaffRole.admin);

    // Open shift if required.
    if (find.byType(OpenShiftScreen).evaluate().isNotEmpty) {
      final openShift = find.text('Start Shift & Open Register →');
      await tester.ensureVisible(openShift);
      await tester.tap(openShift);
    }
    await waitFor(find.byType(MainAdaptiveShell));
  });
}
