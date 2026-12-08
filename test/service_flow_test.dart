import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/cart/cart_view.dart';
import 'package:food_pos/screens/pos_menu/pos_menu_screen.dart';
import 'package:food_pos/screens/running_orders/running_order_detail_screen.dart';
import 'package:provider/provider.dart';

import 'fixtures/pos_fixtures.dart';

Widget _app(PosProvider provider, Widget home) =>
    ChangeNotifierProvider<PosProvider>.value(
      value: provider,
      child: MaterialApp(home: home),
    );

void main() {
  testWidgets('a sold-out dish is labelled and cannot be added', (tester) async {
    final provider = fixtureProvider();
    addTearDown(provider.dispose);
    final item = provider.menuItems.first;
    provider.updateMenuItem(item, isAvailable: false);

    await tester.pumpWidget(_app(provider, const PosMenuScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Sold out'), findsOneWidget);
    await tester.tap(find.text(item.name), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(provider.activeOrder, isNull);
    // A caller holding the old item snapshot must not add it either.
    provider.addToCart(item);
    expect(provider.activeOrder, isNull);
  });

  testWidgets('running order points unsent lines to the KOT path', (tester) async {
    final provider = fixtureProvider();
    addTearDown(provider.dispose);
    // ignore: deprecated_member_use_from_same_package
    provider.loginStaff('1234');
    provider.selectTable(provider.tables.first);
    provider.addToCart(provider.menuItems.first);

    await tester.pumpWidget(
      _app(provider, RunningOrderDetailScreen(order: provider.activeOrder!)),
    );
    expect(find.text('Checkout'), findsNothing);
    await tester.tap(find.text('Review KOT'));
    await tester.pumpAndSettle();
    expect(find.byType(CartViewScreen), findsOneWidget);
    expect(find.text('Send KOT'), findsOneWidget);
    expect(find.text('Checkout'), findsNothing);
  });
}
