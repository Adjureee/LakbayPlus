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
}
