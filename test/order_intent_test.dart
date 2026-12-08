import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/api/api_client.dart';
import 'package:food_pos/core/sync/order_intent.dart';
import 'package:food_pos/core/sync/outbox.dart';
import 'package:food_pos/core/sync/sync_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const scope = (orgId: 'org', outletId: 'outlet', actorId: 'cashier');
const otherActor = (orgId: 'org', outletId: 'outlet', actorId: 'manager');
const order = 'ord';
const refund = OrderIntentKind.refund;
const payment = OrderIntentKind.payment;

http.Response json(Object data, [int code = 200]) =>
    http.Response(jsonEncode(data), code);

Future<SyncEngine> engine(
  MockClientHandler handle, {
  void Function(String, Map<String, dynamic>, Map<String, dynamic>?)? onAck,
}) async {
  final api = ApiClient(
    baseUrl: 'http://test',
    client: MockClient((req) async {
      if (req.url.path == '/healthz') return json({});
      return handle(req);
    }),
  );
  final sync = SyncEngine(api: api, store: OutboxStore(), onAck: onAck);
  for (final (kind, path) in [(refund, 'refund'), (payment, 'pay')]) {
    sync.register(kind.opType, (payload) async {
      final data = await api.request(
        'POST',
        '/api/v1/orders/${payload['order_id']}/$path/submit',
        idempotencyKey: payload['__key'].toString(),
        body: payload,
      );
      return data is Map ? data.cast<String, dynamic>() : null;
    });
  }
  await sync.initialize();
  await sync.probe();
  return sync;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'lost refund acknowledgement journals no body and checks the same key after restart',
    () async {
      String? key;
      var submissions = 0;
      final first = await engine((req) async {
        submissions++;
        key = req.headers['idempotency-key'];
        expect(req.url.path, endsWith('/refund/submit'));
        expect(key, matches(r'^intent-v1-[0-9a-f]{32}$'));
        expect(jsonDecode(req.body)['manager_pin'], '987654');
        throw http.ClientException('response lost after refund commit');
      });
      final sent = await first.submitOrderIntent(refund, scope, order, {
        'manager_pin': '987654',
        'amount_paise': 250,
        'reason': 'Private note',
      }, () => true);
      expect(sent.status, OrderIntentStatus.unknown);
      expect(first.hasOrderIntent(refund, scope, order), isTrue);
      expect(first.pending, 0);

      final prefs = await SharedPreferences.getInstance();
      final journal = prefs.getString(
        prefs.getKeys().singleWhere((k) => k.contains('order-intent')),
      )!;
      expect(journal, contains(key!));
      expect(journal, isNot(contains('987654')));
      expect(journal, isNot(contains('Private note')));
      expect(journal, isNot(contains('amount_paise')));
      expect(await OutboxStore().load(), isEmpty);
      first.dispose();

      final acks = <String>[];
      var checks = 0;
      final restarted = await engine(
        (req) async {
          checks++;
          expect(req.url.path, endsWith('/refund/resolve'));
          expect(req.body, isEmpty);
          expect(req.headers['idempotency-key'], key);
          return json({
            'status': 'applied',
            'data': {'id': order, 'outlet_id': 'outlet', 'refunded_paise': 250},
          });
        },
        onAck: (type, _, data) => acks.add('$type:${data?['refunded_paise']}'),
      );
      expect(checks, 0, reason: 'startup is not a request replay');
      expect(restarted.hasOrderIntent(refund, scope, order), isTrue);
      expect(
        (await restarted.submitOrderIntent(
          refund,
          scope,
          order,
          {},
          () => true,
        )).status,
        OrderIntentStatus.unknown,
      );
      expect(restarted.hasOrderIntent(refund, otherActor, order), isTrue);
      expect(
        (await restarted.recoverOrderIntent(
          refund,
          otherActor,
          order,
          () => true,
        )).status,
        OrderIntentStatus.unknown,
      );
      expect(checks, 0);
      expect(submissions, 1);
      final recovered = await restarted.recoverOrderIntent(
        refund,
        scope,
        order,
        () => true,
      );
      expect(recovered.status, OrderIntentStatus.applied);
      expect(acks, ['order.refund:250']);
      expect(checks, 1);
      expect(await OutboxStore().loadOrderIntents(), isEmpty);
      restarted.dispose();
    },
  );

  test(
    'unconfirmed payment remains blocked until server fences it; next attempt uses a new key',
    () async {
      final keys = <String?>[];
      var checked = 0;
      final sync = await engine((req) async {
        final key = req.headers['idempotency-key'];
        if (req.url.path.endsWith('/resolve')) {
          expect(key, keys.first);
          checked++;
          if (checked == 1) {
            return json({
              'error': {'code': 'gateway'},
            }, 502);
          }
          return json({'status': 'not_applied'});
        }
        keys.add(key);
        if (keys.length == 1) {
          return json({
            'error': {'code': 'gateway'},
          }, 502);
        }
        return json({
          'id': order,
          'outlet_id': 'outlet',
          'invoice_number': 'INV-42',
        });
      });
      final first = await sync.submitOrderIntent(
        payment,
        scope,
        order,
        {},
        () => true,
      );
      expect(first.status, OrderIntentStatus.unknown);
      expect(
        (await sync.recoverOrderIntent(
          payment,
          scope,
          order,
          () => true,
        )).status,
        OrderIntentStatus.unknown,
      );
      expect(sync.hasOrderIntent(payment, scope, order), isTrue);
      expect(
        (await sync.recoverOrderIntent(
          payment,
          scope,
          order,
          () => true,
        )).status,
        OrderIntentStatus.notApplied,
      );
      expect(sync.hasOrderIntent(payment, scope, order), isFalse);
      final second = await sync.submitOrderIntent(
        payment,
        scope,
        order,
        {},
        () => true,
      );
      expect(second.status, OrderIntentStatus.applied);
      expect(keys.toSet(), hasLength(2));
      sync.dispose();
    },
  );

  test('recovery cannot fence a submission still in flight', () async {
    final arrived = Completer<void>();
    final response = Completer<http.Response>();
    final sync = await engine((req) {
      expect(req.url.path, endsWith('/submit'));
      arrived.complete();
      return response.future;
    });
    final pending = sync.submitOrderIntent(
      payment,
      scope,
      order,
      {},
      () => true,
    );
    await arrived.future;
    expect(sync.hasOrderIntent(payment, scope, order), isTrue);
    final check = await sync.recoverOrderIntent(
      payment,
      scope,
      order,
      () => true,
    );
    expect(check.status, OrderIntentStatus.unknown);
    response.complete(
      json({
        'error': {'code': 'short_payment', 'message': 'Short'},
      }, 400),
    );
    expect((await pending).status, OrderIntentStatus.notApplied);
    expect(sync.hasOrderIntent(payment, scope, order), isFalse);
    sync.dispose();
  });
}
