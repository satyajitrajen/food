class CounterTicket {
  const CounterTicket({
    required this.orderId,
    required this.token,
    required this.createdAt,
    required this.status,
  });

  final String orderId;
  final String token;
  final DateTime createdAt;
  final String status;

  factory CounterTicket.fromJson(Map<String, dynamic> j) => CounterTicket(
        orderId: j['order_id']?.toString() ?? '',
        token: j['token']?.toString() ?? '',
        createdAt: DateTime.parse(j['created_at'].toString()),
        status: j['status']?.toString() ?? '',
      );

  Duration ageAt(DateTime now) {
    final age = now.difference(createdAt);
    return age.isNegative ? Duration.zero : age;
  }

  String get statusLabel => switch (status) {
        'preparing' => 'Preparing',
        'awaiting_payment' => 'Awaiting payment',
        'needs_ready' => 'Needs Ready',
        'ready' => 'Ready',
        'collected' => 'Collected',
        _ => status,
      };
}
