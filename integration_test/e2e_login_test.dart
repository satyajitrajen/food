import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:food_pos/main.dart' as app;

/// Logs into the E2E Test Kitchen tenant on the running device/simulator.
/// Requires FOODPOS_API_URL pointing at the backend that has this org
/// (local default: http://127.0.0.1:8080), plus the org code and owner PIN:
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
    app.main();
    await tester.pumpAndSettle(const Duration(seconds: 2));

    // Wait past splash (up to ~12s for boot + splash delay).
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (find.text('Set Up This Device').evaluate().isNotEmpty ||
          find.text('Enter PIN').evaluate().isNotEmpty ||
          find.textContaining('Staff').evaluate().isNotEmpty ||
          find.text('Start Shift & Open Register →').evaluate().isNotEmpty ||
          find.text('POS').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    // Org setup (fresh install / unbound terminal).
    if (find.text('Set Up This Device').evaluate().isNotEmpty) {
      final codeField = find.byType(TextField).first;
      await tester.enterText(codeField, _e2eOrg);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle(const Duration(seconds: 3));
      // Allow network bootstrap.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        if (find.text('Continue').evaluate().isEmpty ||
            find.textContaining('E2E').evaluate().isNotEmpty ||
            find.text('Enter').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    // PIN login — select E2E Owner if visible, then enter the PIN.
    if (find.text('E2E Owner').evaluate().isNotEmpty) {
      await tester.tap(find.text('E2E Owner').first);
      await tester.pumpAndSettle();
    }

    for (final d in _e2ePin.split('')) {
      await tester.tap(find.text(d).last);
      await tester.pump(const Duration(milliseconds: 200));
    }
    // 4-digit PIN auto-submits after ~900ms.
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (find.text('Start Shift & Open Register →').evaluate().isNotEmpty ||
          find.text('POS').evaluate().isNotEmpty ||
          find.text('HISHOBKR').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    // Open shift if required.
    if (find.text('Start Shift & Open Register →').evaluate().isNotEmpty) {
      await tester.tap(find.text('Start Shift & Open Register →'));
      await tester.pumpAndSettle(const Duration(seconds: 3));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        if (find.text('POS').evaluate().isNotEmpty ||
            find.textContaining('Main Outlet').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    expect(
      find.text('POS').evaluate().isNotEmpty ||
          find.textContaining('Main Outlet').evaluate().isNotEmpty ||
          find.text('Orders').evaluate().isNotEmpty,
      isTrue,
      reason: 'Expected to land in the main shell after login',
    );
  });
}
