import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/widgets/stat_kpi_card.dart';

StatKpiCard _card(String title) => StatKpiCard(
      title: title,
      value: '₹12,345',
      icon: Icons.payments_outlined,
      iconColor: Colors.green,
      iconBgColor: Colors.white,
    );

void main() {
  // The Expense screen puts cards in a Row inside a scroll view, where the
  // height is unbounded. This used to throw in layout and leave a blank,
  // frozen screen.
  testWidgets('lays out with unbounded height (row in a scroll view)', (tester) async {
    await tester.binding.setSurfaceSize(const Size(402, 874));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Row(children: [
            Expanded(child: _card("Today's Expenses")),
            const SizedBox(width: 14),
            Expanded(child: _card('This Month Total')),
          ]),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text("Today's Expenses"), findsOneWidget);
    expect(find.text('₹12,345'), findsNWidgets(2));
  });

  testWidgets('still fits a fixed-height grid tile', (tester) async {
    await tester.binding.setSurfaceSize(const Size(402, 874));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GridView.count(
          crossAxisCount: 2,
          childAspectRatio: 1.75,
          children: [_card('Shift sales'), _card('Orders')],
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('₹12,345'), findsNWidgets(2));
  });
}
