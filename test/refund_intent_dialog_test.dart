import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/sync/order_intent.dart';
import 'package:food_pos/models/order_model.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/modals/refund_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RefundProvider extends PosProvider {
  bool pending = false;
  int checks = 0;
  OrderIntentResult reply = const OrderIntentResult.unknown();

  @override
  bool hasPendingRefund(String orderId) => pending;

  @override
  Future<OrderIntentResult> recoverRefund(String orderId) async {
    checks++;
    return reply;
  }
}

void main() {
  late RestaurantOrder order;
  late _RefundProvider provider;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    provider = _RefundProvider();
    order = RestaurantOrder(
      id: 'order',
      orderNumber: 'ORD-1',
      invoiceNumber: 'INV-1',
      orderType: OrderType.takeaway,
      createdAt: DateTime(2026),
      status: OrderStatus.completed,
      items: [],
      settledAmounts: (subtotal: 100, discount: 0, tax: 0, total: 100),
    );
    addTearDown(provider.dispose);
  });

  Future<void> openDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<PosProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => RefundDialog.show(context, order),
                child: const Text('Open refund'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open refund'));
    await tester.pumpAndSettle();
  }

  testWidgets('a pending refund can be checked without resubmitting or authorizing', (
    tester,
  ) async {
    provider.pending = true;
    await openDialog(tester);
    expect(find.text('Confirm Refund'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Check refund status'));
    await tester.pumpAndSettle();
    expect(provider.checks, 1);
    expect(find.text('Refund Authorization'), findsNothing);
    expect(find.text(OrderIntentResult.unknownMessage), findsOneWidget);

    provider.reply = const OrderIntentResult.applied({'id': 'order'});
    await tester.tap(find.text('Check refund status'));
    await tester.pumpAndSettle();
    expect(provider.checks, 2);
    expect(find.text('The original refund was recorded.'), findsOneWidget);
    expect(find.byType(RefundDialog), findsNothing);
  });

  testWidgets('invalid partial amount is rejected before asking for the PIN', (
    tester,
  ) async {
    await openDialog(tester);
    await tester.tap(find.text('Partial Refund'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'NaN');
    final confirm = find.text('Confirm Refund');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.textContaining('with up to 2 decimal places'), findsOneWidget);
    expect(find.text('Refund Authorization'), findsNothing);
  });
}
