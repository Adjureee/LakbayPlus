// Discover's Top 5 asks the server again when the traveler's vibes change, even if a
// request for the old vibes is still out. Before, the old request blocked the new
// one, its reply was then dropped as stale, and the list stayed on the local ranking.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/explore_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('a vibe change while Top 5 is loading still asks for the new vibes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'lakbay_traveler_state_v1': jsonEncode({
        'hasCompletedOnboarding': true,
        'authSession': const LakbayAuthSession(
          accessToken: 'token-123',
          refreshToken: 'refresh-123',
          userId: 7,
          fullName: 'Maya Cruz',
          email: 'maya@example.com',
          role: 'traveler',
        ).toJson(),
      }),
    });

    final top5Requests = <List<dynamic>>[];
    final replies = <Completer<http.Response>>[];
    final client = MockClient((req) {
      if (req.url.path.endsWith('/recommendations/top-places')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        top5Requests.add((body['interests'] as List<dynamic>?) ?? const []);
        final reply = Completer<http.Response>();
        replies.add(reply);
        return reply.future;
      }
      if (req.url.path.endsWith('/destinations/facets')) {
        return Future.value(http.Response('{"groups":[]}', 200));
      }
      if (req.url.path.endsWith('/destinations')) {
        return Future.value(http.Response('[]', 200));
      }
      return Future.value(http.Response('{}', 200));
    });
    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(
        baseUrlOverride: 'https://api.lakbay.test/api/v1',
        client: client,
      ),
    );
    await tester.runAsync(() => repo.initialize());
    addTearDown(repo.dispose);
    expect(repo.isSignedIn, isTrue);

    await tester.pumpWidget(MaterialApp(home: ExploreScreen(repo: repo)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('view-toggle-map')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('map-filter-top5')));
    await tester.pump();
    await tester.pump();
    expect(top5Requests, hasLength(1), reason: 'Top 5 for the current vibes');

    // The vibes change while that first request is still out.
    repo.toggleVibe('beaches');
    await tester.pump();
    await tester.pump();

    // The first reply arrives late and is for the old vibes.
    replies.first.complete(http.Response(
      jsonEncode({
        'items': [
          {'rank': 1, 'destination_id': 1, 'name': 'Old pick'},
        ],
      }),
      200,
    ));
    await tester.pump();
    await tester.pump();

    expect(top5Requests, hasLength(2), reason: 'Top 5 was not asked for the new vibes');
    expect(top5Requests.last, ['beaches']);

    for (final reply in replies.where((r) => !r.isCompleted)) {
      reply.complete(http.Response('{"items":[]}', 200));
    }
    await tester.pump();
  });
}
