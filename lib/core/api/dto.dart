import '../../models/customer_model.dart';
import '../../models/expense_model.dart';
import '../../models/inventory_model.dart';
import '../../models/kot_model.dart';
import '../../models/menu_model.dart';
import '../../models/order_model.dart';
import '../../models/outlet_model.dart';
import '../../models/report_model.dart';
import '../../models/settings_model.dart';
import '../../models/shift_model.dart';
import '../../models/staff_model.dart';
import '../../models/subscription_model.dart';
import '../../models/table_model.dart';
import '../../models/cash_model.dart';

/// Money convention: the Go API speaks INTEGER PAISE; the Flutter models
/// speak DOUBLE RUPEES. Conversion happens only here, at the API edge.
int toPaise(double rupees) => (rupees * 100).round();

double toRupees(int paise) => paise / 100.0;

int _int(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

double _double(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? 0.0;
  return 0.0;
}

String _str(dynamic v, [String def = '']) => v is String ? v : def;

String? _optStr(dynamic v) => (v is String && v.isNotEmpty) ? v : null;

DateTime? _dt(dynamic v) {
  if (v is! String || v.isEmpty) return null;
  final parsed = DateTime.tryParse(v);
  return parsed?.toLocal();
}

DateTime _dtOrNow(dynamic v) => _dt(v) ?? DateTime.now();

String orderTypeToApi(OrderType t) {
  switch (t) {
    case OrderType.dineIn:
      return 'dine_in';
    case OrderType.takeaway:
      return 'takeaway';
    case OrderType.delivery:
      return 'delivery';
  }
}

OrderType orderTypeFromApi(String s) {
  switch (s) {
    case 'takeaway':
      return OrderType.takeaway;
    case 'delivery':
      return OrderType.delivery;
    default:
      return OrderType.dineIn;
  }
}

OrderStatus orderStatusFromApi(String s) {
  switch (s) {
    case 'preparing':
      return OrderStatus.preparing;
    case 'ready':
      return OrderStatus.ready;
    case 'served':
      return OrderStatus.served;
    case 'billing':
      return OrderStatus.billing;
    case 'completed':
      return OrderStatus.completed;
    case 'cancelled':
      return OrderStatus.cancelled;
    case 'refunded':
      return OrderStatus.refunded;
    default:
      return OrderStatus.received;
  }
}

KOTStatus kotStatusFromApi(String s) {
  switch (s) {
    case 'preparing':
      return KOTStatus.preparing;
    case 'ready':
      return KOTStatus.ready;
    case 'served':
      return KOTStatus.served;
    case 'cancelled':
      return KOTStatus.cancelled;
    default:
      return KOTStatus.newTicket;
  }
}

String kotStatusToApi(KOTStatus s) {
  switch (s) {
    case KOTStatus.newTicket:
      return 'new';
    case KOTStatus.preparing:
      return 'preparing';
    case KOTStatus.ready:
      return 'ready';
    case KOTStatus.served:
      return 'served';
    case KOTStatus.cancelled:
      return 'cancelled';
  }
}

TableStatus tableStatusFromApi(String s) {
  switch (s) {
    case 'occupied':
      return TableStatus.occupied;
    case 'reserved':
      return TableStatus.reserved;
    case 'billing':
      return TableStatus.billing;
    case 'cleaning':
      return TableStatus.cleaning;
    default:
      return TableStatus.available;
  }
}

String tableStatusToApi(TableStatus s) {
  switch (s) {
    case TableStatus.available:
      return 'available';
    case TableStatus.occupied:
      return 'occupied';
    case TableStatus.reserved:
      return 'reserved';
    case TableStatus.billing:
      return 'billing';
    case TableStatus.cleaning:
      return 'cleaning';
  }
}

String paymentMethodToApi(String label) => PaymentMethodX.fromLabel(label).name;

/// Refund modes: 'Cash' | 'UPI' | 'Original Method' (labels or API values).
String refundModeToApi(String label) {
  final l = label.trim().toLowerCase();
  if (l == 'upi') return 'upi';
  if (l.startsWith('original')) return 'original';
  return 'cash';
}

String staffRoleFromApi(String s) {
  switch (s) {
    case 'admin':
      return 'admin';
    case 'manager':
      return 'manager';
    case 'cashier':
      return 'cashier';
    case 'kitchen':
      return 'kitchen';
    default:
      return 'waiter';
  }
}

ExpenseCategory expenseCategoryFromApi(String s) {
  switch (s) {
    case 'rent':
      return ExpenseCategory.rent;
    case 'electricity':
      return ExpenseCategory.electricity;
    case 'gas':
      return ExpenseCategory.gas;
    case 'salary':
      return ExpenseCategory.salary;
    case 'maintenance':
      return ExpenseCategory.maintenance;
    case 'transport':
      return ExpenseCategory.transport;
    case 'raw_materials':
      return ExpenseCategory.rawMaterials;
    default:
      return ExpenseCategory.miscellaneous;
  }
}

String expenseCategoryToApi(ExpenseCategory c) {
  switch (c) {
    case ExpenseCategory.rent:
      return 'rent';
    case ExpenseCategory.electricity:
      return 'electricity';
    case ExpenseCategory.gas:
      return 'gas';
    case ExpenseCategory.salary:
      return 'salary';
    case ExpenseCategory.maintenance:
      return 'maintenance';
    case ExpenseCategory.transport:
      return 'transport';
    case ExpenseCategory.rawMaterials:
      return 'raw_materials';
    case ExpenseCategory.miscellaneous:
      return 'miscellaneous';
  }
}

// ---- Readers (API JSON → Flutter models) ----

Outlet outletFromApi(Map<String, dynamic> j) => Outlet(
      id: _str(j['id']),
      name: _str(j['name']),
      address: _str(j['address']),
      terminal: _str(j['terminal']),
      isOnline: j['is_online'] != false,
      gstin: _str(j['gstin']),
      fssai: _str(j['fssai']),
      phone: _str(j['phone']),
      email: _str(j['email']),
      timezone: _str(j['timezone']).isEmpty ? 'Asia/Kolkata' : _str(j['timezone']),
    );

Staff staffFromApi(Map<String, dynamic> j) {
  final role = staffRoleFromApi(_str(j['role']));
  return Staff(
    id: _str(j['id']),
    outletId: _optStr(j['outlet_id']),
    name: _str(j['name']),
    role: StaffRole.values.firstWhere(
      (r) => r.name == role,
      orElse: () => StaffRole.waiter,
    ),
    pin: '',
    avatarUrl: _str(j['avatar_url']),
    mobile: _str(j['mobile']),
    isActive: j['is_active'] != false,
    isProtected: j['is_protected'] == true || j['is_protected'] == 1,
  );
}

RestaurantTable tableFromApi(Map<String, dynamic> j) {
  final waiterId = _optStr(j['assigned_waiter_id']);
  return RestaurantTable(
    id: _str(j['id']),
    tableNumber: _str(j['table_number']),
    seats: _int(j['seats']),
    floor: _str(j['floor'], 'Ground Floor'),
    status: tableStatusFromApi(_str(j['status'])),
    activeOrderId: _optStr(j['active_order_id']),
    currentOrderAmount: toRupees(_int(j['current_amount_paise'])),
    runningMinutes: _int(j['running_minutes']),
    guestCount: _int(j['guest_count']),
    assignedWaiter: waiterId,
    mergedWithTableId: _optStr(j['merged_with_table_id']),
  );
}

MenuItem menuItemFromApi(Map<String, dynamic> j) => MenuItem(
      id: _str(j['id']),
      outletId: _optStr(j['outlet_id']),
      name: _str(j['name']),
      category: _str(j['category']),
      price: toRupees(_int(j['price_paise'])),
      isVeg: j['is_veg'] == true,
      imageUrl: _str(j['image_url']),
      description: _str(j['description']),
      isBestseller: j['is_bestseller'] == true,
      isAvailable: j['is_available'] != false,
      variants: (j['variants'] as List? ?? [])
          .whereType<Map>()
          .map((v) => ProductVariant(
                id: _str(v['id']),
                name: _str(v['name']),
                price: toRupees(_int(v['price_paise'])),
              ))
          .toList(),
      modifierGroups: (j['modifier_groups'] as List? ?? [])
          .whereType<Map>()
          .map((g) => ModifierGroup(
                id: _str(g['id']),
                name: _str(g['name']),
                isMultiSelect: g['is_multi_select'] == true,
                isRequired: g['is_required'] == true,
                items: (g['items'] as List? ?? [])
                    .whereType<Map>()
                    .map((m) => ModifierItem(
                          id: _str(m['id']),
                          name: _str(m['name']),
                          price: toRupees(_int(m['price_paise'])),
                        ))
                    .toList(),
              ))
          .toList(),
    );

MenuItem _menuItemForLookup(String id, String name, double price,
    {bool isVeg = true}) => MenuItem(
      id: id,
      name: name,
      category: '',
      price: price,
      isVeg: isVeg,
      imageUrl: '',
    );

OrderItem orderItemFromApi(
  Map<String, dynamic> j,
  MenuItem? Function(String id)? menuLookup,
) {
  final menuItemId = _str(j['menu_item_id']);
  final unitPrice = _moneySnapshot(j['unit_paise']);
  final lineTotal = _moneySnapshot(j['total_paise']);
  final quantity = _int(j['quantity']);
  final mods = (j['modifiers'] as List? ?? [])
      .whereType<Map>()
      .map((m) => ModifierItem(
            id: _str(m['modifier_item_id']),
            name: _str(m['name']),
            price: toRupees(_int(m['price_paise'])),
            isSelected: true,
          ))
      .toList();
  final modsTotal = mods.fold(0.0, (s, m) => s + m.price);
  final menu = menuLookup?.call(menuItemId);
  final name = _optStr(j['name']) ?? menu?.name ?? menuItemId;
  final isVeg = j['is_veg'] == null
      ? menu?.isVeg ?? true
      : j['is_veg'] == true || j['is_veg'] == 1;
  ProductVariant? variant;
  final variantId = _optStr(j['variant_id']);
  final variantName = _optStr(j['variant_name']);
  final basePrice = unitPrice == null ? null : roundMoney(unitPrice - modsTotal);
  if (variantId != null || variantName != null) {
    final catalogVariant = menu?.variants.where((v) => v.id == variantId).firstOrNull;
    variant = ProductVariant(
      id: variantId ?? 'order-variant',
      name: variantName ?? catalogVariant?.name ?? 'Variant',
      price: basePrice ?? catalogVariant?.price ?? 0,
    );
  }
  return OrderItem(
    id: _str(j['id']),
    menuItem: menu?.copyWith(
          name: name,
          isVeg: isVeg,
          price: variant == null ? basePrice : null,
          variants: menu.variants,
          modifierGroups: menu.modifierGroups,
        ) ??
        _menuItemForLookup(menuItemId, name, basePrice ?? 0, isVeg: isVeg),
    selectedVariant: variant,
    selectedModifiers: mods,
    quantity: quantity,
    itemNote: _optStr(j['note']),
    isKOTSent: j['is_kot_sent'] == true,
    isCancelled: j['is_cancelled'] == true,
    cancelReason: _optStr(j['cancel_reason']),
    unitPriceSnapshot: unitPrice,
    lineTotalSnapshot: lineTotal == null ? null : (amount: lineTotal, quantity: quantity),
  );
}

double? _moneySnapshot(dynamic paise) => paise == null ? null : toRupees(_int(paise));

RestaurantOrder orderFromApi(
  Map<String, dynamic> j,
  MenuItem? Function(String id)? menuLookup,
) {
  final status = orderStatusFromApi(_str(j['status']));
  return RestaurantOrder(
      id: _str(j['id']),
      orderNumber: _str(j['order_number']),
      orderType: orderTypeFromApi(_str(j['type'])),
      tableId: _optStr(j['table_id']),
      tableNumber: _optStr(j['table_number']),
      createdAt: _dtOrNow(j['created_at']),
      status: status,
      customerName: _optStr(j['customer_name']),
      customerPhone: _optStr(j['customer_phone']),
      deliveryAddress: _optStr(j['delivery_address']),
      waiterId: _optStr(j['waiter_id']),
      waiterName: _optStr(j['waiter_name']),
      guestCount: _int(j['guest_count']) <= 0 ? 1 : _int(j['guest_count']),
      orderNote: _optStr(j['order_note']),
      items: (j['items'] as List? ?? [])
          .whereType<Map>()
          .map((i) => orderItemFromApi(i.cast<String, dynamic>(), menuLookup))
          .toList(),
      discountPercent: _double(j['discount_percent']),
      discountAmount: toRupees(_int(j['discount_paise'])),
      discountReason: _optStr(j['discount_reason']),
      taxPercent: _double(j['tax_percent']),
      isTaxInclusive: j['is_tax_inclusive'] == true,
      serviceCharge: toRupees(_int(j['service_charge_paise'])),
      packagingCharge: toRupees(_int(j['packaging_charge_paise'])),
      deliveryCharge: toRupees(_int(j['delivery_charge_paise'])),
      invoiceNumber: _optStr(j['invoice_number']),
      paidAt: _dt(j['paid_at']),
      paymentMethod: _paymentMethodLabel(j['payment_method']),
      paymentReference: _optStr(j['payment_reference']),
      paymentSplits: (j['payments'] as List? ?? [])
          .whereType<Map>()
          .map((p) => PaymentLeg(
                method: PaymentMethodX.fromLabel(p['method'] as String?).label,
                amount: toRupees(_int(p['amount_paise'])),
              ))
          .toList(),
      totalPaid: toRupees(_int(j['paid_paise'])),
      refundedAmount: toRupees(_int(j['refunded_paise'])),
      settledAmounts: status == OrderStatus.completed || status == OrderStatus.refunded
          ? (
              subtotal: _moneySnapshot(j['subtotal_paise']),
              discount: _moneySnapshot(j['discount_paise']),
              tax: _moneySnapshot(j['tax_paise']),
              total: _moneySnapshot(j['grand_total_paise']),
            )
          : null,
    );
}

/// Backend stores the literal 'split' when a bill has multiple tenders.
String? _paymentMethodLabel(dynamic v) {
  final s = _optStr(v);
  if (s == null) return null;
  if (s.trim().toLowerCase() == 'split') return 'Split';
  return PaymentMethodX.fromLabel(s).label;
}

KitchenOrderTicket kotFromApi(Map<String, dynamic> j) => KitchenOrderTicket(
      id: _str(j['id']),
      outletId: _str(j['outlet_id']),
      kotNumber: _str(j['kot_number']),
      orderId: _str(j['order_id']),
      tableNumber: _optStr(j['table_number']),
      orderType: orderTypeFromApi(_str(j['order_type'])),
      waiterName: _optStr(j['waiter_name']),
      createdAt: _dtOrNow(j['created_at']),
      status: kotStatusFromApi(_str(j['status'])),
      items: (j['items'] as List? ?? [])
          .whereType<Map>()
          .map((i) {
            // Server truth: name/variant/is_veg are snapshotted onto the
            // ticket line at fire time (kot_items), so tickets survive menu
            // edits. The variant keeps Half/Full visible on the KDS and print.
            final variantName = _optStr(i['variant_name']);
            return OrderItem(
              id: _str(i['order_item_id']),
              menuItem: _menuItemForLookup(
                _str(i['order_item_id']),
                _str(i['name']),
                0,
                // Server truth: the veg flag is snapshotted onto the
                // ticket line at fire time (kot_items.is_veg).
                isVeg: i['is_veg'] == null || i['is_veg'] == true || i['is_veg'] == 1,
              ),
              selectedVariant: variantName != null && variantName.isNotEmpty
                  ? ProductVariant(id: 'kot-variant', name: variantName, price: 0)
                  : null,
              selectedModifiers: (i['modifiers'] as List? ?? const [])
                  .map((m) => ModifierItem(
                        id: 'kot-mod-$m',
                        name: m.toString(),
                        price: 0,
                        isSelected: true,
                      ))
                  .toList(),
              quantity: _int(i['quantity']),
              itemNote: _optStr(i['note']),
              isKOTSent: true,
            );
          })
          .toList(),
      specialInstructions: _optStr(j['note']),
    );

Shift shiftFromApi(Map<String, dynamic> j) => Shift(
      id: _str(j['id']),
      staffId: _str(j['staff_id']),
      staffName: _optStr(j['staff_name']),
      startedAt: _dtOrNow(j['started_at']),
      closedAt: _dt(j['closed_at']),
      openingCash: toRupees(_int(j['opening_paise'])),
      openingNotes: _optStr(j['opening_notes']),
      cashSales: toRupees(_int(j['cash_sales_paise'])),
      upiSales: toRupees(_int(j['upi_sales_paise'])),
      cardSales: toRupees(_int(j['card_sales_paise'])),
      refundsCash: toRupees(_int(j['refunds_cash_paise'])),
      refundsDigital: toRupees(_int(j['refunds_digital_paise'])),
      expenses: toRupees(_int(j['expenses_paise'])),
      cashIn: toRupees(_int(j['cash_in_paise'])),
      cashOut: toRupees(_int(j['cash_out_paise'])),
      actualCashClosed: j['counted_paise'] == null
          ? null
          : toRupees(_int(j['counted_paise'])),
      closingNotes: _optStr(j['closing_notes']),
      isClosed: _str(j['status']) == 'closed',
    );

Expense expenseFromApi(Map<String, dynamic> j) => Expense(
      id: _str(j['id']),
      title: _str(j['title']),
      category: expenseCategoryFromApi(_str(j['category'])),
      amount: toRupees(_int(j['amount_paise'])),
      date: _dtOrNow(j['ts']),
      paymentMethod: _str(j['method'], 'Cash'),
      vendor: _optStr(j['vendor']),
      reference: _optStr(j['reference']),
      description: _optStr(j['note']),
    );

Customer customerFromApi(Map<String, dynamic> j) => Customer(
      id: _str(j['id']),
      name: _str(j['name']),
      phone: _str(j['phone']),
      email: _optStr(j['email']),
      address: _optStr(j['address']),
      visits: _int(j['visits']),
      lifetimeSpend: toRupees(_int(j['lifetime_spend_paise'])),
      outstandingCredit: toRupees(_int(j['outstanding_paise'])),
      lastVisit: _dt(j['last_visit']),
    );

InventoryItem inventoryItemFromApi(Map<String, dynamic> j) => InventoryItem(
      id: _str(j['id']),
      name: _str(j['name']),
      availableStock: _double(j['stock']),
      minStock: _double(j['min_stock']),
      unit: _str(j['unit'], 'KG'),
      costPerUnit: toRupees(_int(j['cost_paise'])),
      // Purchase provenance (W5) — server persists and echoes these.
      batchNo: _optStr(j['batch_no']),
      rackNo: _optStr(j['rack_no']),
      purchasedAt: _dt(j['purchased_at']),
    );

Supplier supplierFromApi(Map<String, dynamic> j) => Supplier(
      id: _str(j['id']),
      name: _str(j['name']),
      mobile: _str(j['mobile']),
      email: _optStr(j['email']),
      category: _str(j['category'], 'General'),
      outstanding: toRupees(_int(j['outstanding_paise'])),
    );

PurchaseRecord purchaseFromApi(Map<String, dynamic> j) => PurchaseRecord(
      id: _str(j['id']),
      invoiceNumber: _str(j['invoice_no']),
      supplierName: _str(j['supplier_name']),
      date: _dtOrNow(j['ts']),
      totalAmount: toRupees(_int(j['total_paise'])),
      paymentStatus: _str(j['status']) == 'pending' ? 'Pending' : 'Paid',
      itemsSummary: _str(j['summary']),
    );

// ---- Server-truth ledgers (attendance / supplier payments / cash moves) ----

/// Server attendance row → local model (clock_out null = still on duty).
AttendanceEntry attendanceFromApi(Map<String, dynamic> j) => AttendanceEntry(
      id: _str(j['id']),
      staffId: _str(j['staff_id']),
      staffName: _optStr(j['staff_name']),
      clockIn: _dtOrNow(j['clock_in']),
      clockOut: _dt(j['clock_out']),
    );

/// Supplier payout: server speaks paise; method arrives snake_case.
SupplierPayment supplierPaymentFromApi(Map<String, dynamic> j) => SupplierPayment(
      id: _str(j['id']),
      supplierId: _str(j['supplier_id']),
      supplierName: _str(j['supplier_name']),
      amount: toRupees(_int(j['amount_paise'])),
      method: supplierMethodFromApi(_str(j['method'])),
      paidAt: _dtOrNow(j['ts']),
      reference: _optStr(j['reference']),
      staffName: _optStr(j['staff_name']),
    );

String supplierMethodFromApi(String s) {
  switch (s) {
    case 'upi':
      return 'UPI';
    case 'bank_transfer':
      return 'Bank Transfer';
    default:
      return 'Cash';
  }
}

String supplierMethodToApi(String label) {
  switch (label) {
    case 'UPI':
      return 'upi';
    case 'Bank Transfer':
      return 'bank_transfer';
    default:
      return 'cash';
  }
}

/// Cash-move ledger row (server truth across all shifts).
CashTransaction cashMoveFromApi(Map<String, dynamic> j) => CashTransaction(
      id: _str(j['id']),
      type: _str(j['type']) == 'cash_in' ? CashFlowType.cashIn : CashFlowType.cashOut,
      amount: toRupees(_int(j['amount_paise'])),
      reason: _str(j['reason']),
      reference: _optStr(j['reference']),
      timestamp: _dtOrNow(j['ts']),
      staffName: _optStr(j['staff_name']),
    );

DashboardStats dashboardReportFromApi(Map<String, dynamic> j) => DashboardStats(
      sales: toRupees(_int(j['sales_paise'])),
      orderCount: _int(j['order_count']),
      aov: toRupees(_int(j['aov_paise'])),
      expenses: toRupees(_int(j['expenses_paise'])),
      cashDrawer: toRupees(_int(j['cash_drawer_paise'])),
      pendingKots: _int(j['pending_kots']),
      salesByType: _paiseMapToRupees(j['sales_by_type']),
      salesByTender: _paiseMapToRupees(j['sales_by_tender']),
      topCategories: (j['top_categories'] as List? ?? [])
          .whereType<Map>()
          .map((c) => CategorySales(
                category: _str(c['category']),
                revenue: toRupees(_int(c['revenue_paise'])),
                quantity: _int(c['quantity']),
              ))
          .toList(),
      refunds: toRupees(_int(j['refunds_paise'])),
      netSales: j['net_sales_paise'] == null ? null : toRupees(_int(j['net_sales_paise'])),
      topItems: (j['top_items'] as List? ?? [])
          .whereType<Map>()
          .map((c) => CategorySales(
                category: _str(c['name']),
                revenue: toRupees(_int(c['revenue_paise'])),
                quantity: _int(c['quantity']),
              ))
          .toList(),
      staffSales: (j['staff_sales'] as List? ?? [])
          .whereType<Map>()
          .map((c) => StaffSales(
                staffName: _str(c['staff_name']).isEmpty ? 'Unassigned' : _str(c['staff_name']),
                orderCount: _int(c['order_count']),
                revenue: toRupees(_int(c['revenue_paise'])),
              ))
          .toList(),
      expensesByCategory: _paiseMapToRupees(j['expenses_by_category']),
    );

Map<String, double> _paiseMapToRupees(dynamic v) {
  if (v is! Map) return const {};
  return v.map((k, value) => MapEntry(k.toString(), toRupees(_int(value))));
}

List<String> _strList(dynamic v) =>
    (v is List) ? v.map((e) => e.toString()).toList() : const <String>[];

/// Payload helpers for the menu admin editor (variants + modifier groups).
// Ids are sent so the server updates existing variants/modifiers in place
// (an order line keeps pointing at the same variant); new ones get an id
// from the server.
List<Map<String, dynamic>> menuVariantsToApi(List<ProductVariant> variants) =>
    variants
        .map((v) => {
              if (v.id.isNotEmpty) 'id': v.id,
              'name': v.name,
              'price_paise': toPaise(v.price),
            })
        .toList();

List<Map<String, dynamic>> menuModifierGroupsToApi(List<ModifierGroup> groups) =>
    groups
        .map((g) => {
              if (g.id.isNotEmpty) 'id': g.id,
              'name': g.name,
              'is_multi_select': g.isMultiSelect,
              'is_required': g.isRequired,
              'sort': 0,
              'items': g.items
                  .map((m) => {
                        if (m.id.isNotEmpty) 'id': m.id,
                        'name': m.name,
                        'price_paise': toPaise(m.price),
                      })
                  .toList(),
            })
        .toList();

RestaurantSettings settingsFromApi(Map<String, dynamic> j) {
  final base = RestaurantSettings();
  return base.copyWith(
    restaurantName: _str(j['restaurant_name']),
    gstPercentage: _double(j['gst_percent']),
    isGstInclusive: j['is_gst_inclusive'] == true,
    defaultServiceChargePercent: _double(j['service_percent']),
    defaultPackagingCharge: toRupees(_int(j['packaging_paise'])),
    defaultDeliveryCharge: toRupees(_int(j['delivery_paise'])),
    autoPrintKOT: j['auto_print_kot'] != false,
    allowReprint: j['allow_reprint'] != false,
    billingPrinter: _str(j['billing_printer']),
    kitchenPrinter: _str(j['kitchen_printer']),
    barPrinter: _str(j['bar_printer']),
    sections: _strList(j['sections']),
    upiId: _str(j['upi_id']),
    upiName: _str(j['upi_name']),
    upiQrImage: _str(j['upi_qr_image']),
  );
}

Map<String, dynamic> settingsToApi(RestaurantSettings s) => {
      'restaurant_name': s.restaurantName,
      'gst_percent': s.gstPercentage,
      'is_gst_inclusive': s.isGstInclusive,
      'service_percent': s.defaultServiceChargePercent,
      'packaging_paise': toPaise(s.defaultPackagingCharge),
      'delivery_paise': toPaise(s.defaultDeliveryCharge),
      'auto_print_kot': s.autoPrintKOT,
      'allow_reprint': s.allowReprint,
      'billing_printer': s.billingPrinter,
      'kitchen_printer': s.kitchenPrinter,
      'bar_printer': s.barPrinter,
      'sections': s.sections,
      'upi_id': s.upiId,
      'upi_name': s.upiName,
      'upi_qr_image': s.upiQrImage,
    };

Map<String, dynamic>? denominationsToApi(CashDenomination? d) {
  if (d == null) return null;
  return {
    'd500': d.count500,
    'd200': d.count200,
    'd100': d.count100,
    'd50': d.count50,
    'd20': d.count20,
    'd10': d.count10,
    'coins_paise': toPaise(d.coins),
  };
}

// ---- Subscription (Settings card; paise converted at this edge only) ----

SubscriptionStatus subscriptionStatusFromApi(Map<String, dynamic> j) =>
    SubscriptionStatus(
      planCode: _str(j['plan_code']),
      planName: _str(j['plan_name']),
      status: _str(j['status']),
      gatewayStatus: _str(j['gateway_status']),
      periodEnd: _dt(j['period_end']),
      priceRupees: toRupees(_int(j['price_paise'])),
      trialEndsAt: _dt(j['trial_ends_at']),
      trialDaysLeft: _int(j['trial_days_left']),
      firstChargeAt: _dt(j['first_charge_at']),
    );

RazorpaySubscriptionStart razorpayStartFromApi(Map<String, dynamic> j) =>
    RazorpaySubscriptionStart(
      subscriptionId: _str(j['subscription_id']),
      keyId: _str(j['key_id']),
      planCode: _str(j['plan_code']),
      planName: _str(j['plan_name']),
      amountPaise: _int(j['amount_paise']),
      currency: _str(j['currency']),
      trial: j['trial'] == true,
      trialEndsAt: _dt(j['trial_ends_at']),
      firstChargeAt: _dt(j['first_charge_at']),
    );

RegisterOrgResult registerOrgResultFromApi(Map<String, dynamic> j) {
  final org = j['org'] is Map ? (j['org'] as Map).cast<String, dynamic>() : <String, dynamic>{};
  final sub = j['subscription'] is Map ? (j['subscription'] as Map).cast<String, dynamic>() : <String, dynamic>{};
  return RegisterOrgResult(
    orgCode: _str(j['org_code']),
    orgId: _str(org['id']),
    orgName: _str(org['name']),
    adminPin: _str(j['admin_pin']),
    trialEndsAt: _dt(sub['trial_ends_at']),
  );
}

RazorpayManualOrder razorpayManualOrderFromApi(Map<String, dynamic> j) =>
    RazorpayManualOrder(
      orderId: _str(j['order_id']),
      keyId: _str(j['key_id']),
      amountPaise: _int(j['amount_paise']),
      currency: _str(j['currency']),
      planName: _str(j['plan_name']),
    );
