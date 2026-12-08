import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/api/api_client.dart';
import 'package:food_pos/models/outlet_model.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/inventory/inventory_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum _Reply { success, refused, lost, malformed }

class _StockServer {
  double stock = 10;
  final log = <Map<String, dynamic>>[];
  final adjustmentRequests = <http.Request>[];
  Completer<void>? holdWrite;
  _Reply reply = _Reply.success;
  bool logAvailable = true;

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Map<String, dynamic> get item => {
    'id': 'inv-1',
    'outlet_id': 'out-1',
    'name': 'Rice',
    'unit': 'KG',
    'stock': stock,
    'min_stock': 2,
    'cost_paise': 5000,
  };

  Future<http.Response> call(http.Request request) async {
    switch (request.url.path) {
      case '/healthz':
        return json({'status': 'ok'});
      case '/api/v1/auth/login':
        return json({
          'token': 'a',
          'refresh_token': 'r',
          'staff': {'id': 'st-1', 'name': 'Priya', 'role': 'manager'},
        });
      case '/api/v1/inventory':
        return json({
          'inventory': [item],
        });
      case '/api/v1/inventory/adjustments':
        if (!logAvailable) return json({}, 503);
        return json({'adjustments': log});
      case '/api/v1/inventory/inv-1/adjust':
        adjustmentRequests.add(request);
        await holdWrite?.future;
        if (reply == _Reply.refused) {
          return json({
            'error': {
              'code': 'insufficient_stock',
              'message': 'Cannot remove more than the available stock',
            },
          }, 409);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final delta = body['delta'] as num;
        stock += delta;
        log.add({
          'item_name': 'Rice',
          'delta': delta,
          'reason': body['reason'],
          'staff_name': 'Priya',
        });
        if (reply == _Reply.lost) throw http.ClientException('response lost');
        if (reply == _Reply.malformed) return http.Response('not json', 200);
        return json(item);
      default:
        return json({});
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<PosProvider> signedIn(_StockServer server) async {
    final provider = PosProvider(
      apiEnabled: true,
      api: ApiClient(baseUrl: 'http://test', client: MockClient(server.call)),
    );
    addTearDown(provider.dispose);
    await provider.ready;
    provider.loadFixture(
      outlets: [Outlet(id: 'out-1', name: 'Test Outlet', terminal: 'Counter')],
    );
    expect(await provider.loginStaffById('st-1', '9999'), isTrue);
    provider.applyServerTruth('inventory.create', {}, server.item);
    return provider;
  }

  Future<void> render(WidgetTester tester, PosProvider provider) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: InventoryScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> submitIncrease(WidgetTester tester) async {
    await tester.tap(find.text('Adjust'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2.5');
    await tester.tap(find.text('Confirm Adjustment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Adjustment'));
    await tester.pumpAndSettle();
  }

  testWidgets('stock and success are unchanged until the server acknowledges', (
    tester,
  ) async {
    final server = _StockServer()..holdWrite = Completer<void>();
    final provider = (await tester.runAsync(() => signedIn(server)))!;
    await render(tester, provider);
    await submitIncrease(tester);

    expect(server.adjustmentRequests, hasLength(1));
    expect(
      server.adjustmentRequests.single.headers['idempotency-key'],
      isNotEmpty,
    );
    expect(provider.inventory.single.availableStock, 10);
    expect(provider.stockLog, isEmpty);
    expect(find.text('Saving…'), findsOneWidget);
    expect(find.textContaining('Updated stock'), findsNothing);

    server.holdWrite!.complete();
    await tester.pumpAndSettle();
    expect(provider.inventory.single.availableStock, 12.5);
    expect(find.text('✓ Updated stock for Rice'), findsOneWidget);
    final tab = find.text('Stock Log');
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(find.textContaining('Rice  +2.5'), findsOneWidget);
  });

  testWidgets('a lost response shows uncertainty and never a success notice', (
    tester,
  ) async {
    final server = _StockServer()..reply = _Reply.lost;
    final provider = (await tester.runAsync(() => signedIn(server)))!;
    await render(tester, provider);
    await submitIncrease(tester);

    expect(
      find.textContaining('Could not confirm the stock adjustment'),
      findsOneWidget,
    );
    expect(find.textContaining('Updated stock'), findsNothing);
    expect(find.text('Confirm Adjustment'), findsNothing);
    expect(server.adjustmentRequests, hasLength(1));
  });

  test('server rejection leaves no local stock or audit change', () async {
    final server = _StockServer()..reply = _Reply.refused;
    final provider = await signedIn(server);
    final error = await provider.adjustStock('inv-1', -3, 'Damage');

    expect(error, 'Cannot remove more than the available stock');
    expect(provider.inventory.single.availableStock, 10);
    expect(provider.stockLog, isEmpty);
    expect(await provider.fetchStockAdjustments(), isEmpty);
  });

  test(
    'a lost response could have committed; check server history before retrying',
    () async {
      final server = _StockServer()..reply = _Reply.lost;
      final provider = await signedIn(server);
      final notice = provider.saveErrors.first;
      final error = await provider.adjustStock('inv-1', 3, 'Purchase Arrival');

      expect(error, contains('Could not confirm'));
      expect(error, contains('Check the Stock Log'));
      expect(await notice, error);
      expect(provider.inventory.single.availableStock, 10);
      expect(provider.stockLog, isEmpty);
      expect(server.adjustmentRequests, hasLength(1));
      expect((await provider.fetchStockAdjustments())?.single['delta'], 3);
      expect(await provider.triggerSync(), isTrue);
      expect(provider.inventory.single.availableStock, 13);
      expect(server.adjustmentRequests, hasLength(1));
    },
  );

  test('malformed success response does not imply confirmation', () async {
    final server = _StockServer()..reply = _Reply.malformed;
    final provider = await signedIn(server);
    final error = await provider.adjustStock('inv-1', 3, 'Purchase Arrival');
    expect(error, contains('Could not confirm'));
    expect(provider.stockLog, isEmpty);
    expect(server.adjustmentRequests, hasLength(1));
  });

  testWidgets(
    'empty server history and unavailable history have distinct states',
    (tester) async {
      final server = _StockServer();
      final provider = (await tester.runAsync(() => signedIn(server)))!;
      await render(tester, provider);
      final tab = find.text('Stock Log');
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expect(find.text('No stock adjustments recorded yet'), findsOneWidget);
      expect(find.textContaining('offline'), findsNothing);

      server.logAvailable = false;
      await tester.drag(
        find.byType(ListView).hitTestable(),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      expect(find.text('Stock log unavailable.'), findsOneWidget);
      expect(find.text('No stock adjustments recorded yet'), findsNothing);

      server.logAvailable = true;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('No stock adjustments recorded yet'), findsOneWidget);
    },
  );
}
