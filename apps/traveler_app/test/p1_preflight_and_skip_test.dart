// Two gaps from the audit walkthrough: the plan-details sheet had no way to back out and said
// "1 place" for a 3-day trip, and the onboarding "Skip" dropped a new traveler on an account form.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/onboarding_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/planner/trip_preflight_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

TravelRepository _repo(MockClient client) => TravelRepository(
      apiCatalog: LakbayApiCatalogService(
        baseUrlOverride: 'https://api.lakbay.test/api/v1',
        client: client,
      ),
      locationService: LocationService(
        customFetcher: () async =>
            const LocationResult(granted: false, statusMessage: 'Declined'),
      ),
    );

MockClient _server() => MockClient((req) async {
      final path = req.url.path.replaceFirst('/api/v1', '');
      if (path == '/destinations/facets') return http.Response('{"groups":[]}', 200);
      if (path == '/destinations') {
        return http.Response(
          jsonEncode([
            {
              'destination_id': 77,
              'name': 'Hagimit Falls',
              'category': 'beach',
              'district': 'Davao del Norte',
              'lat': 7.071,
              'lng': 125.735,
              'estimated_cost': '200.00',
              'stay_duration_type': 'half_day',
            },
          ]),
          200,
        );
      }
      if (path == '/ai/chat') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'chat_response': 'Picked up details.',
            'model_id': 'mock',
            'ai_generation_run_id': 1,
            'planning': {
              'input_revision': 1,
              'intent': 'show_places',
              'suggested_replies': [],
              'state_updates': {},
              'update_status': 'applied',
              'preview': {
                'state': {
                  ...(body['planning_state'] as Map<String, dynamic>),
                  'day_count': 3,
                  'traveler_count': 2,
                  'total_budget': '6000.00',
                  'budget_scope': 'whole_trip',
                },
              },
              'recommendations': [],
            },
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  group('the plan-details sheet', () {
    Future<(TravelRepository, Future<bool> Function())> open(
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'authSession': const LakbayAuthSession(
            accessToken: 'token',
            refreshToken: 'refresh',
            userId: 1,
            fullName: 'Test Traveler',
            email: 't@example.com',
            role: 'traveler',
          ).toJson(),
        }),
      });
      final repo = _repo(_server());
      await tester.runAsync(() async {
        await repo.initialize();
        await repo.sendChatMessage('3 days for 2, 6000 pesos');
      });
      repo.toggleChatPick(repo.allTrips.firstWhere((p) => p.apiDestinationId == 77));

      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async =>
                    result = await showTripPreflightSheet(context, repo: repo),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      return (repo, () async => result ?? false);
    }

    testWidgets('Cancel closes it without confirming anything', (tester) async {
      final (repo, result) = await open(tester);
      final before = repo.needsTripPreflight;

      await tester.tap(find.byKey(const ValueKey('preflight-cancel-btn')));
      await tester.pumpAndSettle();

      expect(find.text('Confirm Your Plan Details'), findsNothing);
      expect(await result(), isFalse);
      expect(repo.needsTripPreflight, before, reason: 'nothing was applied');
    });

    testWidgets('one pick for three days is not shown as just "1 place"', (tester) async {
      await open(tester);

      expect(find.text('1 place picked, more added to fill 3 days'), findsOneWidget);
      expect(find.text('1 place'), findsNothing);
    });
  });

  group('onboarding "Skip"', () {
    testWidgets('lets a new traveler browse as a guest instead of an account form', (
      tester,
    ) async {
      final repo = _repo(_server());
      await tester.runAsync(() => repo.initialize());
      await tester.pumpWidget(MaterialApp(home: OnboardingScreen(repo: repo)));
      await tester.pump();
      await tester.tap(find.text('Get started'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Skip'));
      await tester.pump();

      expect(repo.hasCompletedOnboarding, isTrue);
      expect(repo.isGuestBrowsing, isTrue);
      expect(repo.isSignedIn, isFalse);
      expect(repo.locationSharingEnabled, isFalse);
    });
  });
}
