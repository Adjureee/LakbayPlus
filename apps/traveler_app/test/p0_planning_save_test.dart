// Three gaps from the audit walkthrough: a 3-day request must not come back as a 1-day trip,
// saving a trip twice must not make two copies, and a saved trip must say it is saved.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _place(int id, String name, double lat, double lng) => {
      'destination_id': id,
      'name': name,
      'category': 'beach',
      'district': 'Davao del Norte',
      'lat': lat,
      'lng': lng,
      'estimated_cost': '200.00',
      'stay_duration_type': 'half_day',
    };

// The first place is on Samal Island. Four more are within 60 km of it, four are far away.
final _catalog = [
  _place(77, 'Hagimit Falls', 7.071, 125.735),
  _place(1, 'Near One', 7.10, 125.70),
  _place(2, 'Near Two', 7.05, 125.65),
  _place(3, 'Near Three', 7.20, 125.80),
  _place(4, 'Near Four', 7.00, 125.60),
  _place(5, 'Far One', 6.20, 126.60),
  _place(6, 'Far Two', 6.10, 126.70),
  _place(7, 'Far Three', 6.00, 126.80),
  _place(8, 'Far Four', 5.90, 126.90),
  _place(9, 'Far Five', 5.80, 127.00),
  _place(10, 'Far Six', 5.70, 127.10),
  _place(11, 'Far Seven', 5.60, 127.20),
];

// One visit a day, as many days as there are places (at most [days]): the server never
// pads a trip with empty days.
Map<String, dynamic> _timeline(int days, List<int> ids) => {
      'days': [
        for (var d = 0; d < days; d++)
          {
            'day': d + 1,
            'date': '2026-12-${10 + d}',
            'items': [
              {
                'kind': 'visit',
                'day': d + 1,
                'starts_at': '08:00:00',
                'ends_at': '11:30:00',
                'duration_minutes': 210,
                'time_basis': 'estimated',
                'duration_basis': 'recorded',
                'label': 'Hagimit Falls',
                'destination_id': ids[d],
                'travel': null,
                'costs': [],
                'booking': null,
                'notes': [],
              },
            ],
          },
      ],
      'conflicts': [],
      'unverified': [],
      'checks': [],
      'budget': {'subtotal': '200.00', 'fit': 'within_budget'},
      'feasible': true,
      'assumptions': [],
    };

class _Server {
  _Server({this.catalog = const []});

  /// How many days the timeline covers for this many places and requested days.
  int Function(int places, int days) daysFor = (places, days) => places < days ? places : days;

  /// The places the chat reply says the traveler picked, when it should say any.
  List<int> chatDestinationIds = const [];

  String chatIntent = 'show_places';

  final List<Map<String, dynamic>> catalog;
  List<Map<String, dynamic>> cloudTrips = const [];
  bool tripCreateFails = false;
  final calls = <({String method, String path, Map<String, dynamic> body})>[];

  int get tripCreates =>
      calls.where((c) => c.method == 'POST' && c.path == '/trips').length;

  MockClient get client => MockClient((req) async {
        final path = req.url.path.replaceFirst('/api/v1', '');
        final body = req.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(req.body) as Map<String, dynamic>;
        calls.add((method: req.method, path: path, body: body));
        if (path == '/destinations/facets') {
          return http.Response('{"groups":[]}', 200);
        }
        if (path == '/destinations') return http.Response(jsonEncode(catalog), 200);
        if (path == '/ai/chat') {
          return http.Response(
            jsonEncode({
              'chat_response': 'Picked up details.',
              'model_id': 'mock',
              'ai_generation_run_id': 1,
              'planning': {
                'input_revision': 1,
                'intent': chatIntent,
                'suggested_replies': [],
                'state_updates': {},
                'update_status': 'applied',
                'preview': {
                  'state': {
                    ...(body['planning_state'] as Map<String, dynamic>),
                    'day_count': 3,
                    if (chatDestinationIds.isNotEmpty) 'destination_ids': chatDestinationIds,
                    'traveler_count': 2,
                    'total_budget': '6000.00',
                    'budget_scope': 'whole_trip',
                  },
                },
                'recommendations': [catalog.first],
              },
            }),
            200,
          );
        }
        if (path == '/planning/timeline') {
          final state = body['state'] as Map<String, dynamic>;
          final ids = (state['destination_ids'] as List? ?? const []).cast<int>();
          final days = daysFor(ids.length, (state['day_count'] as num?)?.toInt() ?? 1);
          return http.Response(
            jsonEncode({
              'timeline': _timeline(days, ids.isEmpty ? [77] : [for (var i = 0; i < days; i++) ids[i % ids.length]]),
              'changes': [],
            }),
            200,
          );
        }
        if (path == '/trips' && req.method == 'POST') {
          return tripCreateFails
              ? http.Response('{"error":"timeout"}', 504)
              : http.Response(jsonEncode({'trip_id': 501}), 201);
        }
        if (path == '/trips' && req.method == 'GET') {
          return http.Response(jsonEncode(cloudTrips), 200);
        }
        return http.Response('{}', 200);
      });
}

Future<TravelRepository> _signedInRepo(_Server server) async {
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
  final repo = TravelRepository(
    apiCatalog: LakbayApiCatalogService(
      baseUrlOverride: 'https://api.lakbay.test/api/v1',
      client: server.client,
    ),
    locationService: LocationService(
      customFetcher: () async =>
          const LocationResult(granted: false, statusMessage: 'Declined'),
    ),
  );
  await repo.initialize();
  return repo;
}

/// A chat where the traveler asked for 3 days and picked only Hagimit Falls.
Future<TravelRepository> _repoWithOnePick(_Server server) async {
  final repo = await _signedInRepo(server);
  await repo.sendChatMessage('3 days for 2, 6000 pesos');
  final hagimit = repo.allTrips.firstWhere((p) => p.apiDestinationId == 77);
  repo.toggleChatPick(hagimit);
  return repo;
}

ItineraryTrip _unsavedTrip(TravelRepository repo, {List<int> ids = const [77]}) =>
    repo
        .generateCustomTrip(destination: 'Samal Island', daysCount: 1, vibe: 'Beach')
        .copyWith(title: 'Samal Day Trip', backendDestinationIds: ids);

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  group('a trip of several days is not built from a single place', () {
    test('places near the pick are added to cover the days, and the reply says so', () async {
      final server = _Server(catalog: _catalog);
      final repo = await _repoWithOnePick(server);
      expect(repo.chatPickCount, 1);

      await repo.planWithPicks();

      // The planner fits about three places a day: the pick plus eight more.
      final sent = server.calls.lastWhere((c) => c.path == '/planning/timeline').body;
      final ids = ((sent['state'] as Map)['destination_ids'] as List).cast<int>();
      expect(ids.length, 9);
      expect(ids.first, 77);
      expect(ids, containsAll([1, 2, 3, 4]), reason: 'the places near the pick come first');
      expect(repo.chatPickCount, 9);
      final text = repo.chatMessages.last.text;
      expect(text, startsWith('To cover your 3 days I added'));
      expect(text, contains('You can change them in Revise.'));
      expect(text, contains('and 6 more'));
    });

    test('a Beaches trip is filled with beaches before nearby places of another kind', () async {
      // Museums sit near the pick; the beaches are far. Interest "beaches" must
      // still match places tagged "beach" and come first.
      final catalog = [
        for (final p in _catalog)
          {
            ...p,
            'category': switch (p['destination_id'] as int) {
              77 => 'waterfall',
              1 || 2 || 3 || 4 => 'museum',
              _ => 'beach',
            },
          },
      ];
      final server = _Server(catalog: catalog);
      final repo = await _repoWithOnePick(server);
      repo.toggleVibe('beaches');

      await repo.planWithPicks();

      final sent = server.calls.lastWhere((c) => c.path == '/planning/timeline').body;
      final ids = ((sent['state'] as Map)['destination_ids'] as List).cast<int>();
      expect(ids.first, 77);
      expect(ids.sublist(1, 8), unorderedEquals([5, 6, 7, 8, 9, 10, 11]),
          reason: 'all seven beaches before any museum');
      expect(ids, hasLength(9), reason: 'one museum only once the beaches ran out');
    });

    test('a trip with a place for every day is left as the traveler picked it', () async {
      final server = _Server(catalog: _catalog);
      final repo = await _repoWithOnePick(server);
      for (final id in [1, 2]) {
        repo.toggleChatPick(repo.allTrips.firstWhere((p) => p.apiDestinationId == id));
      }

      await repo.planWithPicks();

      final sent = server.calls.lastWhere((c) => c.path == '/planning/timeline').body;
      expect(((sent['state'] as Map)['destination_ids'] as List), [77, 1, 2]);
      expect(repo.chatMessages.last.text, isNot(contains('I added')));
    });

    // The server never pads a trip with empty days: a few places can fit in fewer days than
    // asked, and the plan used to be left short.
    test('a plan that comes back short is built again with more places until it fits', () async {
      final server = _Server(catalog: _catalog)
        ..daysFor = (places, days) => (((places - 1) / 4).ceil()).clamp(1, days);
      final repo = await _repoWithOnePick(server);

      await repo.planWithPicks();

      final builds = server.calls.where((c) => c.path == '/planning/timeline').toList();
      List<int> idsOf(int i) =>
          ((builds[i].body['state'] as Map)['destination_ids'] as List).cast<int>();
      expect(idsOf(0), hasLength(9), reason: 'three a day, then it came back with 2 days');
      expect(idsOf(builds.length - 1), hasLength(10));
      expect(repo.chatPickCount, 10);
      final text = repo.chatMessages.last.text;
      expect(text, startsWith('To cover your 3 days I added'));
      expect(text, isNot(contains('You asked for 3 days')));
    });

    test('a plan asked for in chat, as in onboarding, is topped up the same way', () async {
      final server = _Server(catalog: _catalog)
        ..chatIntent = 'plan_trip'
        ..chatDestinationIds = [77, 1, 2, 3]
        ..daysFor = (places, days) => (((places - 1) / 3).ceil()).clamp(1, days);
      final repo = await _signedInRepo(server);

      await repo.sendChatMessage('3 days for 2, 6000 pesos', isOnboarding: true);

      final builds = server.calls.where((c) => c.path == '/planning/timeline').toList();
      final first = ((builds.first.body['state'] as Map)['destination_ids'] as List);
      final last = ((builds.last.body['state'] as Map)['destination_ids'] as List);
      expect(first, hasLength(4), reason: 'the places the AI named: 1 day');
      expect(last, hasLength(10));
      expect(repo.chatMessages.last.text, contains('To cover your 3 days I added'));
    });

    test('when it still cannot fill the days, the reply says so once', () async {
      final server = _Server(catalog: _catalog)..daysFor = (places, days) => 1;
      final repo = await _repoWithOnePick(server);

      await repo.planWithPicks();

      final text = repo.chatMessages.last.text;
      expect(text, contains('You asked for 3 days, but these places fill 1'));
      expect('You asked for 3 days'.allMatches(text), hasLength(1));
    });

    test('with no catalog to choose from nothing is invented', () async {
      final server = _Server(catalog: [_catalog.first]);
      final repo = await _repoWithOnePick(server);

      await repo.planWithPicks();

      final sent = server.calls.lastWhere((c) => c.path == '/planning/timeline').body;
      expect(((sent['state'] as Map)['destination_ids'] as List), [77]);
      expect(repo.chatMessages.last.text, contains('You asked for 3 days'));
    });
  });

  group('saving a trip twice does not make two copies', () {
    test('a save that timed out is linked, not created again', () async {
      final server = _Server(catalog: _catalog)..tripCreateFails = true;
      final repo = await _signedInRepo(server);
      final trip = _unsavedTrip(repo);

      repo.saveTripToMyTrips(trip);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.tripCreates, 1);
      expect(repo.savedTrips.single.backendTripId, isNull);

      // The server did keep the first one; only its answer was lost.
      server
        ..tripCreateFails = false
        ..cloudTrips = [
          {
            'trip_id': 900,
            'title': 'Samal Day Trip',
            'destination_ids': trip.effectiveBackendDestinationIds,
            'status': 'planned',
          },
        ];
      final saved = await repo.ensureTripInAccount(trip);

      expect(saved.backendTripId, 900);
      expect(server.tripCreates, 1, reason: 'no second copy was created');
      expect(repo.savedTrips, hasLength(1));
    });

    test('syncing links the matching local trip instead of adding a copy', () async {
      final server = _Server(catalog: _catalog);
      final repo = await _signedInRepo(server);
      final trip = _unsavedTrip(repo);
      repo.saveTripToMyTrips(trip); // the create fails: no id yet
      server
        ..tripCreateFails = true
        ..cloudTrips = [
          {
            'trip_id': 900,
            'title': 'Samal Day Trip',
            'destination_ids': trip.effectiveBackendDestinationIds,
            'status': 'planned',
          },
        ];
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await repo.syncTripsFromBackend();

      expect(repo.savedTrips, hasLength(1));
      expect(repo.savedTrips.single.backendTripId, 900);
    });

    test('a different trip in the account is still added', () async {
      final server = _Server(catalog: _catalog)..tripCreateFails = true;
      final repo = await _signedInRepo(server);
      repo.saveTripToMyTrips(_unsavedTrip(repo));
      server.cloudTrips = [
        {
          'trip_id': 901,
          'title': 'Mati Surf Weekend',
          'destination_ids': [5],
          'status': 'planned',
        },
      ];
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await repo.syncTripsFromBackend();

      expect(repo.savedTrips, hasLength(2));
    });

    test('when the account cannot be reached the trip says so and stays unlinked', () async {
      final server = _Server(catalog: _catalog)..tripCreateFails = true;
      final repo = await _signedInRepo(server);
      final trip = _unsavedTrip(repo);

      final saved = await repo.ensureTripInAccount(trip);

      expect(saved.backendTripId, isNull);
      expect(repo.savedTrips, hasLength(1));
    });
  });

  group('the chat card says when the trip is saved', () {
    testWidgets('Save trip becomes Saved and cannot be tapped again', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 2400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final server = _Server(catalog: _catalog);
      final repo = await tester.runAsync(() async {
        final r = await _repoWithOnePick(server);
        await r.planWithPicks();
        return r;
      });
      await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo!)));
      await tester.pump(const Duration(milliseconds: 300));

      Finder button() => find.byKey(const ValueKey('trip-save'));
      expect(find.descendant(of: button(), matching: find.text('Save trip')), findsOneWidget);

      await tester.ensureVisible(button());
      await tester.tap(button());
      await tester.pump(const Duration(milliseconds: 300));

      expect(repo.savedTrips, hasLength(1));
      expect(find.descendant(of: button(), matching: find.text('Saved')), findsOneWidget);
      expect(find.descendant(of: button(), matching: find.text('Save trip')), findsNothing);
      expect(tester.widget<ButtonStyleButton>(button()).onPressed, isNull);
    });
  });
}
