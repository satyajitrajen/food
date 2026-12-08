import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/api/api_client.dart';
import 'package:food_pos/core/format.dart';
import 'package:food_pos/core/share/report_pdf.dart';
import 'package:food_pos/providers/pos_provider.dart';
import 'package:food_pos/screens/reports/reports_screen.dart';
import 'package:food_pos/screens/shift/close_shift_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Future<PosProvider> _signIn(MockClientHandler server) async {
  SharedPreferences.setMockInitialValues({});
  final provider = PosProvider(
    apiEnabled: true,
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) {
        if (req.url.path == '/healthz') {
          return Future.value(_json({'status': 'ok'}));
        }
        if (req.url.path == '/api/v1/auth/login') {
          return Future.value(
            _json({
              'access_token': 'a',
              'refresh_token': 'r',
              'staff': {
                'id': 'admin-test',
                'name': 'Test Admin',
                'role': 'admin',
                'is_active': true,
              },
            }),
          );
        }
        return server(req);
      }),
    ),
  );
  await provider.ready;
  expect(await provider.loginStaffById('admin-test', '1234'), isTrue);
  return provider;
}

Widget _app(PosProvider provider, Widget home) => ChangeNotifierProvider.value(
  value: provider,
  child: MaterialApp(home: home),
);

void main() {
  testWidgets(
    'filter requests are latest-wins and export the rendered snapshot',
    (tester) async {
      final oldTakeaway = Completer<http.Response>();
      final typeQueries = <String?>[];
      final snapshots = <ReportSnapshot>[];
      late PosProvider provider;
      await tester.runAsync(() async {
        provider = await _signIn((request) async {
          final query = request.url.queryParameters;
          if (request.url.path != '/api/v1/reports/dashboard' ||
              !query.containsKey('to')) {
            return _json({});
          }
          final type = query['order_type'];
          typeQueries.add(type);
          expect(query['from'], matches(r'^\d{4}-\d{2}-\d{2}$'));
          expect(query['to'], query['from']);
          if (type == 'takeaway') return oldTakeaway.future;
          if (type == 'dine_in') {
            // A legacy server ignores an unfamiliar query parameter.
            return _json({'order_count': 777, 'sales_paise': 777000});
          }
          if (type == 'delivery') {
            return _json({
              'order_type': 'delivery',
              'order_count': 125,
              'sales_paise': 1250000,
              'refunds_paise': 4500,
              'net_sales_paise': 1245500,
              'aov_paise': 10000,
              'sales_by_type': {'delivery': 1250000},
              'sales_by_tender': {'upi': 1250000},
            });
          }
          return _json({'order_count': 777, 'sales_paise': 777000});
        });
      });
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(
          provider,
          ReportsScreen(
            shareReport: (snapshot) async {
              snapshots.add(snapshot);
              return null;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('777'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Takeaway'));
      await tester.pump();
      expect(find.text('777'), findsNothing);
      final download = find.widgetWithIcon(IconButton, Icons.download_outlined);
      expect(tester.widget<IconButton>(download).onPressed, isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Delivery'));
      await tester.pumpAndSettle();
      expect(find.text('125'), findsOneWidget);
      oldTakeaway.complete(
        _json({'order_type': 'takeaway', 'order_count': 998}),
      );
      await tester.pumpAndSettle();
      expect(find.text('998'), findsNothing);
      expect(find.text('125'), findsOneWidget);

      await tester.tap(download);
      await tester.pump();
      final snapshot = snapshots.single;
      expect(snapshot.orderCount, 125);
      expect(snapshot.netSales, 12455);
      expect(snapshot.refunds, 45);
      expect(snapshot.typeLabel, 'Order type: Delivery');
      expect(snapshot.typeFiltered, isTrue);
      expect(snapshot.salesByType.single.label, 'Direct Delivery');
      expect(snapshot.salesByTender.single.amount, 12500);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Dine-In'));
      await tester.pumpAndSettle();
      expect(typeQueries, [null, 'takeaway', 'delivery', 'dine_in']);
      expect(
        find.textContaining('did not return this report selection'),
        findsOneWidget,
      );
      expect(find.text('777'), findsNothing);
      expect(tester.widget<IconButton>(download).onPressed, isNull);
    },
  );

  testWidgets(
    'shift dialog warns about fresh open tables and uses the close response if Z read fails',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Map<String, dynamic>? sentCount;
      late PosProvider provider;
      const open = {
        'id': 'sh-one',
        'started_at': '2026-10-10T09:00:00Z',
        'opening_paise': 50000,
        'status': 'open',
      };
      var tablesWereOpened = false;
      await tester.runAsync(() async {
        provider = await _signIn((request) async {
          if (request.url.path == '/api/v1/shifts/current') {
            return _json({'shift': open});
          }
          if (request.url.path == '/api/v1/tables') {
            return _json({
              'tables': tablesWereOpened
                  ? [
                      {'id': 'table-1', 'status': 'occupied'},
                      {'id': 'table-2', 'status': 'billing'},
                    ]
                  : [],
            });
          }
          if (request.url.path == '/api/v1/shifts/current/close') {
            sentCount = (jsonDecode(request.body) as Map)
                .cast<String, dynamic>();
            return _json({
              ...open,
              'outlet_id': request.url.queryParameters['outlet_id'],
              'closed_at': '2026-10-10T10:00:00Z',
              'counted_paise': 50000,
              'cash_sales_paise': 900,
              'status': 'closed',
            });
          }
          if (request.url.path.endsWith('/zreport')) {
            return _json({
              'error': {'code': 'internal', 'message': 'Unavailable'},
            }, 500);
          }
          return _json({});
        });
      });
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(provider, const CloseShiftScreen(shiftId: 'sh-one')),
      );
      await tester.pumpAndSettle();
      // The outlet's table list was free when the screen hydrated.
      tablesWereOpened = true;
      await tester.tap(find.byTooltip('One more ₹500'));
      await tester.pump();
      await tester.tap(find.text('Submit count'));
      // The form's progress indicator keeps ticking behind the confirmation.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('2 tables are still open'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Close shift'));
      await tester.pumpAndSettle();

      expect(sentCount?['shift_id'], 'sh-one');
      expect(sentCount?['counted_paise'], 50000);
      expect(
        find.textContaining('shift totals saved at close'),
        findsOneWidget,
      );
      expect(find.text(formatInr(509)), findsOneWidget);
      expect(find.text(formatInr(500)), findsAtLeastNWidgets(1));
      expect(
        find.text(formatDateTime(DateTime.parse('2026-10-10T10:00:00Z'))),
        findsOneWidget,
      );
      expect(provider.currentShift, isNull);
    },
  );

  test('legacy queued cash counts are never sent without a shift id', () async {
    SharedPreferences.setMockInitialValues({
      'foodpos.outbox.v1': jsonEncode([
        {
          'id': 'legacy-close',
          'type': 'shift.close',
          'payload': {'outlet_id': 'out-01', 'counted_paise': 500},
        },
      ]),
    });
    final writes = <http.Request>[];
    final provider = PosProvider(
      apiEnabled: true,
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((req) async {
          if (req.method != 'GET') writes.add(req);
          return _json({});
        }),
      ),
    );
    addTearDown(provider.dispose);
    await provider.ready;
    expect(writes.where((r) => r.url.path.endsWith('/close')), isEmpty);
    expect(
      provider.syncRejections.single.message,
      contains('Start a new count'),
    );
  });
}
