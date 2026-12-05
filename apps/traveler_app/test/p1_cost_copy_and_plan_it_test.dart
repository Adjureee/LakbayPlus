// Two gaps from the audit walkthrough: the cost line under a plan contradicted the trip's own
// "Est." total, and "Plan it" on an empty box did nothing the traveler could see.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/core/timeline_labels.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _timeline({required String known, required String estimated}) {
  final subtotal = (double.parse(known) + double.parse(estimated)).toStringAsFixed(2);
  return {
    'days': [
      {
        'day': 1,
        'date': '2026-11-20',
        'items': [
          {
            'kind': 'visit',
            'label': 'Hagimit Falls',
            'destination_id': 77,
            'starts_at': '09:00:00',
            'ends_at': '11:00:00',
            'duration_minutes': 120,
            'time_basis': 'confirmed',
            'duration_basis': 'recorded',
            'costs': [],
            'notes': [],
          },
        ],
      },
    ],
    'conflicts': [],
    'unverified': [],
    'checks': [],
    'budget': {
      'known_total': known,
      'estimated_total': estimated,
      'unknown': [],
      'subtotal': subtotal,
      'complete': true,
      'fit': 'undetermined',
      'notes': [],
    },
    'feasible': true,
    'assumptions': [],
  };
}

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

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  group('the cost line agrees with the trip total', () {
    test('estimates count: nothing recorded but 3,600 of estimates reads as 3,600', () {
      expect(
        timelineCostLine(subtotal: 3600, unknownCount: 0),
        'Prices and estimates add up to ₱3,600.',
      );
    });

    test('unknown costs are named, singular and plural', () {
      expect(
        timelineCostLine(subtotal: 200, unknownCount: 1),
        'Prices and estimates add up to ₱200. Not the full cost: 1 cost is unknown.',
      );
      expect(
        timelineCostLine(subtotal: 200, unknownCount: 2),
        contains('2 costs are unknown'),
      );
    });

    test('nothing priced says so, and nothing at all says nothing', () {
      expect(
        timelineCostLine(subtotal: 0, unknownCount: 2),
        'No costs are listed for these places yet. 2 costs are unknown.',
      );
      expect(timelineCostLine(subtotal: 0, unknownCount: 0), isNull);
    });
  });

  group('the budget the traveler stated goes with the trip', () {
    test('a trip planned from a 6,000-peso brief is not "Budget: Not set"', () async {
      final client = MockClient((req) async {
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
                    'day_count': 1,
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
        if (path == '/planning/timeline') {
          return http.Response(
            jsonEncode({
              'timeline': _timeline(known: '0.00', estimated: '3600.00'),
              'changes': [],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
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
      final repo = _repo(client);
      await repo.initialize();
      await repo.sendChatMessage('1 day, 6000 pesos for 2');
      repo.toggleChatPick(repo.allTrips.firstWhere((p) => p.apiDestinationId == 77));

      await repo.planWithPicks();

      final trip = repo.chatMessages.last.attachedTrip!;
      expect(trip.backendBudgetPhp, 6000);
      expect(trip.hasCostEstimate, isTrue);
    });
  });

  group('"Plan it" with nothing typed', () {
    testWidgets('tells the traveler what to do, and the note goes once they type', (
      tester,
    ) async {
      final repo = _repo(MockClient((_) async => http.Response('{}', 200)));
      await tester.runAsync(() => repo.initialize());
      await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
      await tester.pump();

      const hint = ValueKey('plan-empty-hint');
      expect(find.byKey(hint), findsNothing);

      await tester.tap(find.text('Plan it'));
      await tester.pump();
      expect(find.byKey(hint), findsOneWidget);
      expect(repo.chatMessages, isEmpty, reason: 'nothing was sent');

      await tester.enterText(find.byType(TextField).first, 'Samal');
      await tester.pump();
      expect(find.byKey(hint), findsNothing);
    });
  });
}
