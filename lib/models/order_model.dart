import 'menu_model.dart';

enum OrderType { dineIn, takeaway, delivery }

extension OrderTypeX on OrderType {
  String get label => switch (this) {
    OrderType.dineIn => 'Dine-in',
    OrderType.takeaway => 'Takeaway',
    OrderType.delivery => 'Delivery',
  };
}

enum OrderStatus {
  received,
  preparing,
  ready,
  served,
  billing,
  completed,
  cancelled,
  refunded,
}

/// `credit` = pay later, booked against a customer's ledger.
enum PaymentMethod { cash, upi, card, credit }

extension PaymentMethodX on PaymentMethod {
  String get label {
    switch (this) {
      case PaymentMethod.cash:
        return 'Cash';
      case PaymentMethod.upi:
        return 'UPI';
      case PaymentMethod.card:
        return 'Card';
      case PaymentMethod.credit:
        return 'Credit';
    }
  }

  /// Accepts UI labels ('UPI') and server values ('upi') alike.
  static PaymentMethod fromLabel(String? s) {
    switch ((s ?? '').trim().toLowerCase()) {
      case 'upi':
        return PaymentMethod.upi;
      case 'card':
        return PaymentMethod.card;
      case 'credit':
      case 'credit / pay later':
        return PaymentMethod.credit;
      default:
        return PaymentMethod.cash;
    }
  }
}

/// Rounds to 2 decimal places (single place for money rounding in Dart).
double roundMoney(double v) => (v * 100).roundToDouble() / 100;

/// One tender of a (possibly split) payment, e.g. Cash 200 + Card 500.
class PaymentLeg {
  final String method;
  final double amount;

  const PaymentLeg({required this.method, required this.amount});
}

class OrderItem {
  final String id;
  final MenuItem menuItem;
  ProductVariant? selectedVariant;
  List<ModifierItem> selectedModifiers;
  int quantity;
  String? itemNote;
  bool isKOTSent;
  bool isCancelled;
  String? cancelReason;

  /// Server prices for this line, independent of subsequent menu edits.
  final double? unitPriceSnapshot;
  final ({double amount, int quantity})? lineTotalSnapshot;

  OrderItem({
    required this.id,
    required this.menuItem,
    this.selectedVariant,
    this.selectedModifiers = const [],
    this.quantity = 1,
    this.itemNote,
    this.isKOTSent = false,
    this.isCancelled = false,
    this.cancelReason,
    this.unitPriceSnapshot,
    this.lineTotalSnapshot,
  });

  double get unitPrice {
    if (unitPriceSnapshot case final price?) return price;
    double base = selectedVariant != null
        ? selectedVariant!.price
        : menuItem.price;
    double mods = selectedModifiers
        .where((m) => m.isSelected)
        .fold(0.0, (sum, m) => sum + m.price);
    return roundMoney(base + mods);
  }

  double get totalPrice {
    final snapshot = lineTotalSnapshot;
    if (snapshot != null && snapshot.quantity == quantity) {
      return snapshot.amount;
    }
    return roundMoney(unitPrice * quantity);
  }

  String get displayName {
    if (selectedVariant != null) {
      return '${menuItem.name} (${selectedVariant!.name})';
    }
    return menuItem.name;
  }

  /// Chosen add-ons for receipts and bills ("+ Laccha Onions, + Extra Butter"),
  /// empty when none were picked.
  String get addOnsLabel => selectedModifiers
      .where((m) => m.isSelected)
      .map((m) => '+ ${m.name}')
      .join(', ');

  OrderItem copy({String? newId}) => OrderItem(
    id: newId ?? id,
    menuItem: menuItem.copy(),
    selectedVariant: selectedVariant?.copy(),
    selectedModifiers: selectedModifiers.map((m) => m.copy()).toList(),
    quantity: quantity,
    itemNote: itemNote,
    isKOTSent: isKOTSent,
    isCancelled: isCancelled,
    cancelReason: cancelReason,
    unitPriceSnapshot: unitPriceSnapshot,
    lineTotalSnapshot: lineTotalSnapshot,
  );
}

class RestaurantOrder {
  final String id;
  final String orderNumber; // e.g. 'ORD-1045'
  final OrderType orderType;
  String? tableId;
  String? tableNumber;
  final DateTime createdAt;
  OrderStatus status;
  String? customerName;
  String? customerPhone;
  String? deliveryAddress;
  String? deliveryNotes;
  String? waiterId;
  String? waiterName;
  int guestCount;
  String? orderNote;
  List<OrderItem> items;

  // Billing adjustments
  double discountPercent;
  double discountAmount;
  String? discountReason;
  double taxPercent; // e.g. 5.0%
  bool isTaxInclusive;
  double serviceCharge;
  double packagingCharge;
  double deliveryCharge;

  // Payment
  String? invoiceNumber;
  DateTime? paidAt;
  String? paymentMethod;
  double totalPaid;

  /// Card/UPI slip reference (backend payment_reference).
  String? paymentReference;

  /// One entry per tender; empty when unknown (e.g. list refetch).
  List<PaymentLeg> paymentSplits;

  /// Sum of refunds issued against this bill (partial refunds add up).
  double refundedAmount;

  /// Posted amounts, including any historical rounding or imported totals.
  /// Open orders are still calculated from the editable bill.
  final ({double? subtotal, double? discount, double? tax, double? total})?
  settledAmounts;

  RestaurantOrder({
    required this.id,
    required this.orderNumber,
    required this.orderType,
    this.tableId,
    this.tableNumber,
    required this.createdAt,
    this.status = OrderStatus.received,
    this.customerName,
    this.customerPhone,
    this.deliveryAddress,
    this.deliveryNotes,
    this.waiterId,
    this.waiterName,
    this.guestCount = 1,
    this.orderNote,
    required this.items,
    this.discountPercent = 0.0,
    this.discountAmount = 0.0,
    this.discountReason,
    this.taxPercent = 5.0,
    this.isTaxInclusive = false,
    this.serviceCharge = 0.0,
    this.packagingCharge = 0.0,
    this.deliveryCharge = 0.0,
    this.invoiceNumber,
    this.paidAt,
    this.paymentMethod,
    this.totalPaid = 0.0,
    this.paymentReference,
    this.paymentSplits = const [],
    this.refundedAmount = 0.0,
    this.settledAmounts,
  });

  List<OrderItem> get activeItems =>
      items.where((item) => !item.isCancelled).toList();

  List<OrderItem> get cancelledItems =>
      items.where((item) => item.isCancelled).toList();

  int get totalItemCount =>
      activeItems.fold(0, (sum, item) => sum + item.quantity);

  double get subtotal =>
      settledAmounts?.subtotal ??
      activeItems.fold(0.0, (sum, item) => sum + item.totalPrice);

  double get computedDiscount {
    if (settledAmounts?.discount case final discount?) return discount;
    final double raw;
    if (discountPercent > 0) {
      raw = (subtotal * discountPercent.clamp(0.0, 100.0)) / 100.0;
    } else {
      raw = discountAmount;
    }
    return roundMoney(raw.clamp(0.0, subtotal));
  }

  double get netTaxable =>
      roundMoney((subtotal - computedDiscount).clamp(0.0, double.infinity));

  /// GST base is the net amount plus service charge (service charge attracts
  /// GST under Indian restaurant convention).
  /// Inclusive pricing (FR-O3): the menu price already contains GST, so the
  /// tax is EXTRACTED (base·pct/(100+pct)) instead of added on top.
  double get computedTax =>
      settledAmounts?.tax ??
      (isTaxInclusive
          ? roundMoney(
              ((netTaxable + serviceCharge) * taxPercent) /
                  (100.0 + taxPercent),
            )
          : roundMoney(((netTaxable + serviceCharge) * taxPercent) / 100.0));

  // Split in paise. CGST gets an odd remainder; SGST gets the exact balance.
  int get _gstPaise => (computedTax * 100).round();
  int get _cgstPaise => (_gstPaise + 1) ~/ 2;
  double get cgst => _cgstPaise / 100;
  double get sgst => (_gstPaise - _cgstPaise) / 100;

  double get totalAdditionalCharges =>
      roundMoney(serviceCharge + packagingCharge + deliveryCharge);

  double get grandTotal =>
      settledAmounts?.total ??
      roundMoney(
        isTaxInclusive
            ? netTaxable + totalAdditionalCharges
            : netTaxable + computedTax + totalAdditionalCharges,
      );

  String get orderTypeLabel {
    switch (orderType) {
      case OrderType.dineIn:
        return 'Dine-In';
      case OrderType.takeaway:
        return 'Takeaway';
      case OrderType.delivery:
        return 'Delivery';
    }
  }

  String get statusLabel {
    switch (status) {
      case OrderStatus.received:
        return 'Received';
      case OrderStatus.preparing:
        return 'Preparing';
      case OrderStatus.ready:
        return 'Ready';
      case OrderStatus.served:
        return 'Served';
      case OrderStatus.billing:
        return 'Billing';
      case OrderStatus.completed:
        return 'Completed';
      case OrderStatus.cancelled:
        return 'Cancelled';
      case OrderStatus.refunded:
        return 'Refunded';
    }
  }

  bool get isClosed =>
      status == OrderStatus.completed ||
      status == OrderStatus.cancelled ||
      status == OrderStatus.refunded;

  /// True when a card tender carries a slip reference worth printing.
  bool get hasApprovalReference {
    final card = paymentSplits.isNotEmpty
        ? paymentSplits.any(
            (l) => PaymentMethodX.fromLabel(l.method) == PaymentMethod.card,
          )
        : PaymentMethodX.fromLabel(paymentMethod) == PaymentMethod.card;
    return card &&
        paymentReference != null &&
        paymentReference!.trim().isNotEmpty;
  }

  /// Deep copy — safe to snapshot for history/persistence.
  RestaurantOrder copy() => RestaurantOrder(
    id: id,
    orderNumber: orderNumber,
    orderType: orderType,
    tableId: tableId,
    tableNumber: tableNumber,
    createdAt: createdAt,
    status: status,
    customerName: customerName,
    customerPhone: customerPhone,
    deliveryAddress: deliveryAddress,
    deliveryNotes: deliveryNotes,
    waiterId: waiterId,
    waiterName: waiterName,
    guestCount: guestCount,
    orderNote: orderNote,
    items: items.map((i) => i.copy()).toList(),
    discountPercent: discountPercent,
    discountAmount: discountAmount,
    discountReason: discountReason,
    taxPercent: taxPercent,
    isTaxInclusive: isTaxInclusive,
    serviceCharge: serviceCharge,
    packagingCharge: packagingCharge,
    deliveryCharge: deliveryCharge,
    invoiceNumber: invoiceNumber,
    paidAt: paidAt,
    paymentMethod: paymentMethod,
    totalPaid: totalPaid,
    paymentReference: paymentReference,
    paymentSplits: List.of(paymentSplits),
    refundedAmount: refundedAmount,
    settledAmounts: settledAmounts,
  );
}
