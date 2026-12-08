import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/api/dto.dart';
import 'package:food_pos/core/format.dart';
import 'package:food_pos/core/printing/receipt_builder.dart';
import 'package:food_pos/core/share/bill_pdf.dart';
import 'package:food_pos/core/share/whatsapp_bill.dart';
import 'package:food_pos/models/menu_model.dart';
import 'package:food_pos/models/outlet_model.dart';
import 'package:food_pos/models/settings_model.dart';
import 'package:food_pos/widgets/bill_breakdown.dart';

final _menu = MenuItem(
  id: 'm1',
  name: 'Current menu name',
  category: 'Curries',
  price: 180,
  isVeg: false,
  imageUrl: '',
  variants: [ProductVariant(id: 'v1', name: 'Renamed size', price: 220)],
);

Map<String, dynamic> _paidJson({String status = 'completed'}) => {
  'id': 'o1',
  'status': status,
  'order_number': 'ORD-1',
  'invoice_number': 'INV-1',
  'created_at': '2026-10-10T10:00:00Z',
  'paid_paise': 10000,
  'subtotal_paise': 9999,
  'discount_paise': 1000,
  'discount_percent': 20,
  'tax_paise': 3,
  'tax_percent': 5,
  'service_charge_paise': 100,
  'grand_total_paise': 9102,
  'payment_method': 'cash',
  'items': [
    {
      'id': 'i1',
      'menu_item_id': 'm1',
      'name': 'Old curry',
      'is_veg': true,
      'variant_id': 'v1',
      'variant_name': 'Half',
      'unit_paise': 5000,
      'total_paise': 9999,
      'quantity': 2,
      'modifiers': [
        {'modifier_item_id': 'mo1', 'name': 'Onion', 'price_paise': 500},
      ],
    },
  ],
};

void main() {
  test('paid and refunded bills keep posted amounts and line snapshots', () {
    for (final status in ['completed', 'refunded']) {
      final order = orderFromApi(
        _paidJson(status: status),
        (_) => _menu,
      ).copy();
      final item = order.items.single;
      expect(item.displayName, 'Old curry (Half)');
      expect(item.menuItem.isVeg, isTrue);
      expect(item.selectedVariant?.price, 45);
      expect(item.addOnsLabel, '+ Onion');
      expect(item.unitPrice, 50);
      expect(item.totalPrice, 99.99);
      expect(order.subtotal, 99.99);
      expect(order.computedDiscount, 10);
      expect(order.computedTax, 0.03);
      expect(order.grandTotal, 91.02);
      expect(order.totalPaid, 100);
    }
  });

  test('open edits recompute while preserving the original unit price', () {
    final order = orderFromApi(_paidJson(status: 'billing'), (_) => _menu);
    order.items.single.quantity = 1;
    expect(order.items.single.totalPrice, 50);
    expect(order.subtotal, 50);
    expect(order.computedDiscount, 10);
    expect(order.computedTax, 2.05);
    expect(order.grandTotal, 43.05);
  });

  test('zero snapshots are retained and omitted legacy values fall back', () {
    final order = orderFromApi({
      'status': 'completed',
      'tax_percent': 5,
      'items': [
        {'menu_item_id': 'm1', 'quantity': 1},
        {
          'menu_item_id': 'm1',
          'quantity': 1,
          'unit_paise': 0,
          'total_paise': 0,
        },
      ],
    }, (_) => _menu);
    expect(order.items.first.unitPrice, 180);
    expect(order.items.last.unitPrice, 0);
    expect(order.subtotal, 180);
    expect(order.grandTotal, 189);
  });

  testWidgets('bill and receipt outputs split odd GST in the same direction', (
    tester,
  ) async {
    final order = orderFromApi(_paidJson(), (_) => _menu);
    expect(order.cgst, 0.02);
    expect(order.sgst, 0.01);
    expect(toPaise(order.cgst) + toPaise(order.sgst), 3);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BillBreakdown(order: order)),
      ),
    );
    expect(find.text(formatInr(0.02)), findsOneWidget);
    expect(find.text(formatInr(0.01)), findsOneWidget);

    final settings = RestaurantSettings();
    final thermal = String.fromCharCodes(buildReceiptBytes(order, settings));
    expect(thermal, matches(RegExp(r'CGST \(2.5%\)[\s\S]*?0\.02')));
    expect(thermal, matches(RegExp(r'SGST \(2.5%\)[\s\S]*?0\.01')));
    expect(thermal, contains('Rs. 91.02'));
    final wa = buildWhatsAppBillText(
      order: order,
      settings: settings,
      outlet: Outlet.none,
    );
    expect(wa, contains('Old curry (Half)'));
    expect(wa, contains('₹99.99'));
    expect(wa, contains('CGST:            ₹0.02'));
    expect(wa, contains('SGST:            ₹0.01'));
    expect(wa, contains('GRAND TOTAL: ₹91.02'));
    final pdf = await BillShare.buildReceiptPdf(order, settings);
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
  });

  test('inclusive GST remains inside the paid total', () {
    final order = orderFromApi({
      ..._paidJson(),
      'is_tax_inclusive': true,
      'tax_paise': 1,
      'grand_total_paise': 9099,
    }, (_) => _menu);
    expect(order.cgst, 0.01);
    expect(order.sgst, 0);
    expect(order.grandTotal, 90.99);
  });
}
