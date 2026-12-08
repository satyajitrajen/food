import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/models/staff_model.dart';
import 'fixtures/pos_fixtures.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/auth/pin_login_screen.dart';
import 'package:provider/provider.dart';

Widget _wrap(PosProvider provider) => ChangeNotifierProvider<PosProvider>.value(
  value: provider,
  child: const MaterialApp(home: PinLoginScreen()),
);

void main() {
  PosProvider providerWithPin(String pin) {
    final provider = fixtureProvider();
    final staff = provider.currentOutletStaff.first;
    provider.loadFixture(
      outlets: [provider.currentOutlet],
      staff: [
        Staff(
          id: staff.id,
          name: staff.name,
          role: staff.role,
          pin: pin,
          avatarUrl: staff.avatarUrl,
          mobile: staff.mobile,
        ),
      ],
    );
    return provider;
  }

  Future<void> tapKey(WidgetTester tester, String label) async {
    final key = find.text(label);
    await tester.ensureVisible(key);
    await tester.tap(key);
    await tester.pump();
  }

  Future<void> chooseStaff(WidgetTester tester, String name) async {
    final picker = find.textContaining(RegExp('Choose profile|Switch profile'));
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final profile = find.widgetWithText(ListTile, name);
    await tester.ensureVisible(profile);
    await tester.tap(profile);
    await tester.pumpAndSettle();
  }

  testWidgets('picker button shows the counter staff count', (tester) async {
    await tester.pumpWidget(_wrap(fixtureProvider()));
    await tester.pumpAndSettle();

    expect(find.textContaining('Choose profile'), findsOneWidget);
    expect(find.textContaining('5 at this outlet'), findsOneWidget);
  });

  testWidgets('sheet searches and switches the signing-in profile', (
    tester,
  ) async {
    await tester.pumpWidget(_wrap(fixtureProvider()));
    await tester.pumpAndSettle();

    final picker = find.textContaining('Choose profile');
    await tester.scrollUntilVisible(picker, 100);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(find.text('Who is signing in?'), findsOneWidget);
    expect(find.text('Rahul Sharma'), findsWidgets);

    // Search narrows the scrollable list to the match.
    await tester.enterText(find.byType(TextField), 'Priya');
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsOneWidget);
    expect(find.text('Priya Joshi'), findsWidgets);
    expect(find.text('1 of 5'), findsOneWidget);

    // Tapping switches the top profile, resets the PIN and closes the sheet.
    await tester.tap(find.text('Priya Joshi'));
    await tester.pumpAndSettle();
    expect(find.text('Who is signing in?'), findsNothing);
    expect(find.text('Priya Joshi'), findsOneWidget);
    expect(find.text('Manager'), findsOneWidget);
  });

  testWidgets('empty search shows the empty state', (tester) async {
    await tester.pumpWidget(_wrap(fixtureProvider()));
    await tester.pumpAndSettle();

    final picker = find.textContaining('Choose profile');
    await tester.scrollUntilVisible(picker, 100);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zzz-no-one');
    await tester.pumpAndSettle();
    expect(find.text('No staff match that search.'), findsOneWidget);
  });

  testWidgets('a valid four-digit PIN never submits on a 900 ms pause', (
    tester,
  ) async {
    final provider = fixtureProvider();
    addTearDown(provider.dispose);
    await tester.pumpWidget(_wrap(provider));
    await tester.pumpAndSettle();
    await chooseStaff(tester, 'Rahul Sharma');

    for (final digit in '1234'.split('')) {
      await tapKey(tester, digit);
    }
    await tester.pump(const Duration(milliseconds: 900));
    expect(provider.currentStaff, isNull);
    expect(find.text('Enter PIN'), findsOneWidget);

    await tapKey(tester, 'Enter');
    await tester.pumpAndSettle();
    expect(provider.currentStaff?.id, 'st-01');
  });

  testWidgets('both a five-digit prefix and a complete six-digit PIN wait for Enter', (
    tester,
  ) async {
    final provider = providerWithPin('123456');
    addTearDown(provider.dispose);
    await tester.pumpWidget(_wrap(provider));
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.textContaining('Incorrect PIN'), findsNothing);
    expect(find.bySemanticsLabel('PIN, 5 digits entered'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit6);
    await tester.pump(const Duration(milliseconds: 900));
    expect(provider.currentStaff, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(provider.currentStaff?.id, 'st-01');
  });

  testWidgets('a five-digit PIN signs in with physical Enter', (tester) async {
    final provider = providerWithPin('12345');
    addTearDown(provider.dispose);
    await tester.pumpWidget(_wrap(provider));
    await tester.pumpAndSettle();
    for (final digit in '12345'.split('')) {
      await tapKey(tester, digit);
    }
    expect(provider.currentStaff, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(provider.currentStaff?.id, 'st-01');
  });

  testWidgets(
    'switching a profile clears input; a valid PIN signs in only its owner',
    (tester) async {
      final provider = fixtureProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(_wrap(provider));
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pump();
      expect(find.bySemanticsLabel('PIN, 0 digits entered'), findsOneWidget);
      await chooseStaff(tester, 'Rahul Sharma');

      for (final label in ['1', 'Clear PIN', 'Delete last digit', 'Enter']) {
        final key = find.bySemanticsLabel(label);
        expect(
          tester
              .getSemantics(key)
              .getSemanticsData()
              .hasAction(SemanticsAction.tap),
          isTrue,
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(find.bySemanticsLabel('PIN, 1 digit entered'), findsOneWidget);

      await chooseStaff(tester, 'Priya Joshi');
      expect(find.bySemanticsLabel('PIN, 0 digits entered'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text('Enter a 4–6 digit PIN.'), findsOneWidget);

      for (final key in [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
      ]) {
        await tester.sendKeyEvent(key);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pumpAndSettle();
      expect(provider.currentStaff, isNull);
      expect(
        find.textContaining('Incorrect PIN for Priya Joshi'),
        findsOneWidget,
      );
    },
  );
}
