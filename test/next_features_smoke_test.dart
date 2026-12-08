import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/models/staff_model.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/counter/counter_rush_screen.dart';
import 'package:food_pos/screens/drafts/offline_order_draft_screen.dart';
import 'package:food_pos/screens/more/more_hub_screen.dart';
import 'package:food_pos/screens/printer/printer_status_screen.dart';
import 'package:food_pos/screens/reports/daily_close_screen.dart';
import 'package:provider/provider.dart';
import '../tool/demo_main.dart';

void main() {
  Future<PosProvider> signedIn({StaffRole role = StaffRole.admin}) async {
    final pos = createDemoProvider();
    final staff = pos.staffList.firstWhere((s) => s.role == role);
    expect(await pos.loginStaffById(staff.id, '1234'), isTrue);
    expect(pos.currentStaff?.role, role);
    return pos;
  }

  testWidgets('More hub exposes the four next-feature entries for admin', (tester) async {
    final pos = await signedIn();
    await tester.binding.setSurfaceSize(const Size(900, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: pos,
        child: const MaterialApp(home: MoreHubScreen()),
      ),
    );
    await tester.pump();
    for (final title in [
      'Owner daily close',
      'Counter rush',
      'Offline order draft',
      'Printer Status & Test',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    pos.dispose();
  });

  testWidgets('cashier gets rush/draft/printer but not owner daily close', (tester) async {
    final pos = await signedIn(role: StaffRole.cashier);
    await tester.binding.setSurfaceSize(const Size(900, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: pos,
        child: const MaterialApp(home: MoreHubScreen()),
      ),
    );
    await tester.pump();
    expect(find.text('Owner daily close'), findsNothing);
    expect(find.text('Counter rush'), findsOneWidget);
    expect(find.text('Offline order draft'), findsOneWidget);
    expect(find.text('Printer Status & Test'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    pos.dispose();
  });

  testWidgets('feature screens mount for signed-in demo staff', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final pos = await signedIn();
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> mount(Widget screen) async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: pos,
          child: MaterialApp(home: screen),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
    }

    await mount(const CounterRushScreen());
    expect(find.text('Common takeaway items'), findsOneWidget);
    expect(find.textContaining('Paneer Tikka'), findsWidgets);

    await mount(const OfflineOrderDraftScreen());
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(OfflineOrderDraftScreen), findsOneWidget);
    expect(find.text('Offline order draft'), findsWidgets);

    await mount(const PrinterStatusScreen());
    expect(find.text('Billing printer'), findsOneWidget);
    expect(find.text('Kitchen printer'), findsOneWidget);

    await mount(const DailyCloseScreen());
    expect(find.textContaining('live server'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    pos.dispose();
  });
}
