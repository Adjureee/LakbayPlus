import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_admin/screens/settings_screen.dart';
import 'package:lakbay_admin/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('SettingsScreen loads, updates monthly interval, and runs sync', (
    tester,
  ) async {
    final requests = <http.Request>[];
    var intervalDays = 30;
    String? lastRunAt;

    final api = ApiService(
      tokenProvider: () async => 'admin-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/admin/catalog-sync' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'sync_interval_days': intervalDays,
              'serpapi_enabled': true,
              'osm_enabled': true,
              'max_calls_per_run': 45,
              'max_price_delta_pct': 50,
              'serpapi_configured': true,
              'serpapi_monthly_call_budget': 200,
              'last_run_at': lastRunAt,
              'next_due_at': lastRunAt == null ? null : '2027-01-03T18:00:00Z',
              'last_run_status': lastRunAt == null ? null : 'completed',
              'last_run_summary': null,
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/admin/catalog-sync' &&
            request.method == 'PATCH') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          intervalDays = (body['sync_interval_days'] as num).toInt();
          return http.Response(
            jsonEncode({
              'sync_interval_days': intervalDays,
              'serpapi_enabled': body['serpapi_enabled'] ?? true,
              'osm_enabled': body['osm_enabled'] ?? true,
              'max_calls_per_run': 45,
              'max_price_delta_pct': body['max_price_delta_pct'] ?? 50,
              'serpapi_configured': true,
              'serpapi_monthly_call_budget': 200,
              'last_run_at': lastRunAt,
              'next_due_at': null,
              'last_run_status': null,
              'last_run_summary': null,
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/admin/catalog-sync/run' &&
            request.method == 'POST') {
          lastRunAt = '2026-12-04T18:00:00Z';
          return http.Response(
            jsonEncode({
              'status': 'completed',
              'message': 'SerpApi: 42 calls (10 updated, 0 flagged); OSM: 5 checks (2 updated).',
              'started_at': lastRunAt,
              'next_due_at': '2027-01-03T18:00:00Z',
              'serpapi_configured': true,
              'serpapi_calls_made': 42,
              'osm_queries_made': 5,
              'stays_updated': 10,
              'osm_updated': 2,
              'skipped_fresh': 0,
              'low_confidence_skipped': [],
              'flagged_anomalies': [],
              'updated_items': [],
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      }),
    );
    addTearDown(api.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsScreen(api: api)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SerpApi Ready (250/mo free cap)'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('sync_interval_14')));
    await tester.tap(find.byKey(const ValueKey('sync_interval_14')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('save_sync_policy_btn')));
    await tester.pumpAndSettle();
    expect(intervalDays, 14);

    await tester.ensureVisible(
      find.byKey(const ValueKey('run_scheduled_sync_btn')),
    );
    await tester.tap(find.byKey(const ValueKey('run_scheduled_sync_btn')));
    await tester.pumpAndSettle();
    expect(
      requests.any((r) => r.url.path == '/api/v1/admin/catalog-sync/run'),
      isTrue,
    );
    expect(find.textContaining('SerpApi: 42 calls'), findsOneWidget);
  });

  testWidgets('SettingsScreen lets admin apply, edit, and dismiss flagged anomalies', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final calls = <Map<String, dynamic>>[];
    var anomalies = <Map<String, dynamic>>[
      {
        'destination_id': 12,
        'name': 'Spike Resort Samal',
        'old_price': '2000.00',
        'new_price': '9900.00',
        'delta_pct': 395.0,
        'reason': 'Price swing exceeds 50% guard threshold.',
      },
      {
        'destination_id': 18,
        'name': 'Davao Peak Lodge',
        'old_price': '1500.00',
        'new_price': '4200.00',
        'delta_pct': 180.0,
        'reason': 'Price swing exceeds 50% guard threshold.',
      },
    ];

    Map<String, dynamic> statusPayload() => {
      'sync_interval_days': 30,
      'serpapi_enabled': true,
      'osm_enabled': true,
      'max_calls_per_run': 45,
      'max_price_delta_pct': 50,
      'serpapi_configured': true,
      'serpapi_monthly_call_budget': 200,
      'last_run_at': '2026-12-04T18:00:00Z',
      'next_due_at': '2027-01-03T18:00:00Z',
      'last_run_status': 'completed',
      'last_run_summary': {
        'status': 'completed',
        'message': 'SerpApi: 42 calls (10 updated, 2 flagged).',
        'flagged_anomalies': anomalies,
      },
    };

    final api = ApiService(
      tokenProvider: () async => 'admin-token',
      client: MockClient((request) async {
        if (request.url.path == '/api/v1/admin/catalog-sync' &&
            request.method == 'GET') {
          return http.Response(jsonEncode(statusPayload()), 200);
        }
        if (request.url.path.startsWith('/api/v1/admin/catalog-sync/anomalies/') &&
            request.method == 'POST') {
          final destId = int.parse(request.url.pathSegments.last);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          calls.add({'destination_id': destId, ...body});
          anomalies = anomalies
              .where((row) => row['destination_id'] != destId)
              .toList();
          return http.Response(jsonEncode(statusPayload()), 200);
        }
        return http.Response('Not Found', 404);
      }),
    );
    addTearDown(api.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsScreen(api: api)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Spike Resort Samal'), findsOneWidget);
    expect(find.text('Davao Peak Lodge'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('edit_anomaly_12')));
    await tester.tap(find.byKey(const ValueKey('edit_anomaly_12')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('anomaly_custom_price_input')),
      '4500',
    );
    await tester.tap(find.byKey(const ValueKey('save_custom_anomaly_price_btn')));
    await tester.pumpAndSettle();

    expect(calls.last['destination_id'], 12);
    expect(calls.last['action'], 'apply');
    expect(calls.last['override_price'], 4500.0);
    expect(find.text('Spike Resort Samal'), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('dismiss_anomaly_18')));
    await tester.tap(find.byKey(const ValueKey('dismiss_anomaly_18')));
    await tester.pumpAndSettle();

    expect(calls.last['destination_id'], 18);
    expect(calls.last['action'], 'dismiss');
    expect(find.text('Davao Peak Lodge'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
