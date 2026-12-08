import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/api/api_client.dart';
import 'package:food_pos/core/printing/printing.dart';
import 'package:food_pos/core/sync/order_intent.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Printer implements PrinterAdapter {
  @override
  String get name => 'Test printer';
  final tickets = <String>[];

  @override
  Future<void> send(List<int> bytes) async =>
      tickets.add(String.fromCharCodes(bytes));
}

http.Response json(Object data, [int code = 200]) =>
    http.Response(jsonEncode(data), code);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final (lostResponse, cancelled, description) in [
    (false, false, 'first kitchen paper waits for acknowledgement and uses the server number'),
    (true, false, 'lost kitchen ack does not print; reprint uses the original server number'),
    (true, true, 'a since-cancelled kitchen ticket resolves without printing stale items'),
  ]) {
    test(
      description,
      () async {
        final printer = _Printer();
        final requestSeen = Completer<void>();
        final response = Completer<http.Response>();
        late String outlet;
        var fired = false;
        var submits = 0;
        String? key;
        Map<String, Object> order() => {
          'id': 'order',
          'outlet_id': outlet,
          'order_number': 'ORD-1',
          'type': 'takeaway',
          'status': fired ? 'preparing' : 'received',
          'items': [
            {
              'id': 'line',
              'name': 'Soup',
              'menu_item_id': 'soup',
              'quantity': 1,
              'unit_price_paise': 2500,
              'is_kot_sent': fired,
            },
          ],
        };
        Map<String, Object> ticket() => {
          'id': 'kot-server',
          'outlet_id': outlet,
          'order_id': 'order',
          'order_type': 'takeaway',
          'status': cancelled ? 'cancelled' : 'new',
          'kot_number': 'KOT #1234',
          'items': [
            if (!cancelled) {'order_item_id': 'line', 'name': 'Soup', 'quantity': 1},
          ],
        };
        final api = ApiClient(
          baseUrl: 'http://test',
          client: MockClient((req) async {
            switch (req.url.path) {
              case '/api/v1/auth/login':
                return json({
                  'staff': {
                    'id': 'st-1',
                    'name': 'Priya',
                    'role': 'manager',
                    'is_active': true,
                  },
                });
              case '/api/v1/orders/order/kot/submit':
                submits++;
                key = req.headers['idempotency-key'];
                requestSeen.complete();
                if (!lostResponse) return response.future;
                fired = true;
                throw http.ClientException('KOT committed; response lost');
              case '/api/v1/orders/order/kot/resolve':
                expect(req.headers['idempotency-key'], key);
                expect(req.body, isEmpty);
                return json({'status': 'applied', 'data': ticket()});
              default:
                return json({});
            }
          }),
        );
        final provider = PosProvider(
          apiEnabled: true,
          api: api,
          printer: printer,
        );
        addTearDown(provider.dispose);
        await provider.ready;
        expect(await provider.loginStaffById('st-1', '9999'), isTrue);
        outlet = provider.currentOutlet.id;
        provider.applyServerTruth('order.create', {}, order());
        provider.openRunningOrder(provider.orderById('order')!);

        final send = provider.submitKOT('order');
        await requestSeen.future;
        expect(printer.tickets, isEmpty);
        expect(provider.kots, isEmpty);
        expect(provider.activeOrder!.items.single.isKOTSent, isFalse);
        if (!lostResponse) {
          fired = true;
          response.complete(json(ticket(), 201));
        }
        var result = await send;
        if (lostResponse) {
          expect(result.status, OrderIntentStatus.unknown);
          expect(printer.tickets, isEmpty);
          expect(provider.hasPendingKot('order'), isTrue);
          result = await provider.submitKOT('order', checkStatus: true);
          expect(
            printer.tickets,
            isEmpty,
            reason: 'checking does not auto-print',
          );
        } else {
        await pumpEventQueue();
          expect(printer.tickets.single, contains('KOT #1234'));
          expect(printer.tickets.single, isNot(contains('REPRINT')));
        expect(provider.kotPrintMessage('kot-server'), contains('handed to the kitchen printer'));
        }
        expect(result.ticket!.kotNumber, 'KOT #1234');
        expect(provider.activeOrder!.items.single.isKOTSent, !cancelled);
        expect(provider.hasPendingKot('order'), isFalse);
        expect(await provider.reprintKot(result.ticket!), !cancelled);
        if (cancelled) {
          expect(printer.tickets, isEmpty);
        } else {
          expect(printer.tickets.last, contains('KOT #1234'));
          expect(printer.tickets.last, contains('REPRINT'));
        }
        expect(submits, 1);
      },
    );
  }
}
