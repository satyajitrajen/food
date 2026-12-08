import 'dart:math';

enum OrderIntentKind {
  payment('order.pay'),
  refund('order.refund'),
  kot('kot.fire');

  const OrderIntentKind(this.opType);
  final String opType;
}

typedef OrderIntentScope = ({String orgId, String outletId, String actorId});

/// This journal entry can only check/fence an outcome. It never contains or
/// reconstructs a write body, payment details, or an approval PIN.
class OrderIntent {
  final String key;
  final OrderIntentKind kind;
  final OrderIntentScope scope;
  final String orderId;

  OrderIntent(this.key, this.kind, this.scope, this.orderId);

  factory OrderIntent.create(
    OrderIntentKind kind,
    OrderIntentScope scope,
    String orderId,
  ) {
    final random = Random.secure();
    final token = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return OrderIntent('intent-v1-$token', kind, scope, orderId);
  }

  Map<String, String> toJson() => {
    'key': key,
    'kind': kind.name,
    'org_id': scope.orgId,
    'outlet_id': scope.outletId,
    'actor_id': scope.actorId,
    'order_id': orderId,
  };

  factory OrderIntent.fromJson(Map<String, dynamic> json) => OrderIntent(
    json['key'] as String,
    OrderIntentKind.values.byName(json['kind'] as String),
    (
      orgId: json['org_id'] as String,
      outletId: json['outlet_id'] as String,
      actorId: json['actor_id'] as String,
    ),
    json['order_id'] as String,
  );
}

enum OrderIntentStatus { applied, notApplied, unknown }

class OrderIntentResult {
  final OrderIntentStatus status;
  final Map<String, dynamic>? data;
  final String? message;

  const OrderIntentResult.applied(Map<String, dynamic> this.data)
    : status = OrderIntentStatus.applied,
      message = null;
  const OrderIntentResult.notApplied(String this.message)
    : status = OrderIntentStatus.notApplied,
      data = null;
  const OrderIntentResult.unknown([this.message = unknownMessage])
    : status = OrderIntentStatus.unknown,
      data = null;

  static const unknownMessage =
      'The server did not confirm the outcome. Check status before trying again.';
}
