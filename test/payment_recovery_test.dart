import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/models/order_model.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/payment/payment_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PaymentProvider extends PosProvider {
  bool pending = true;
  int checks = 0;
  RestaurantOrder? order = RestaurantOrder(
    id: 'order',
    orderNumber: 'ORD-1',
    orderType: OrderType.takeaway,
    createdAt: DateTime(2026),
    items: [],
  );

  @override
  RestaurantOrder? get activeOrder => order;

  @override
  bool hasPendingPayment(String orderId) => pending && orderId == 'order';

  void refreshWithoutOrder() {
    order = null;
    notifyListeners();
  }

  @override
  Future<PaymentResult> recoverPayment(String orderId) async {
    expect(orderId, 'order');
    checks++;
    return const PaymentResult.unknown(
      'Still waiting for the original outcome.',
    );
  }
}

void main() {
  testWidgets(
    'a pending payment shows status only, even after the paid order leaves the cart',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final provider = _PaymentProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<PosProvider>.value(
          value: provider,
          child: const MaterialApp(home: PaymentScreen()),
        ),
      );
      expect(find.text('Payment needs confirmation'), findsOneWidget);
      expect(
        find.textContaining('Do not ask the guest to pay again'),
        findsOneWidget,
      );
      expect(find.byType(ChoiceChip), findsNothing);
      provider.refreshWithoutOrder();
      await tester.pump();
      await tester.tap(find.text('Check payment status'));
      await tester.pumpAndSettle();
      expect(provider.checks, 1);
      expect(
        find.text('Still waiting for the original outcome.'),
        findsOneWidget,
      );
      expect(find.textContaining('Collect'), findsNothing);
    },
  );
}
