// Small P1 fixes from the audit: labels that fit, and text that says something true.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/core/lakbay_motion.dart';
import 'package:lakbay_travel/main.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/screens/my_trips_screen.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lakbay_travel/widgets/trip/trip_kpi_strip.dart';

RoutePlanOptimizationSummary _summary(double optimizedKm) => RoutePlanOptimizationSummary(
      orderMethod: 'nearest',
      costSource: 'osrm',
      baselineDistanceKm: optimizedKm,
      optimizedDistanceKm: optimizedKm,
      distanceSavedKm: 0,
      distanceSavedPercent: 0,
      baselineTransitMinutes: 0,
      optimizedTransitMinutes: 0,
      minutesSaved: 0,
    );

class _Tabs extends StatefulWidget {
  const _Tabs();
  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> with SingleTickerProviderStateMixin {
  late final controller = TabController(length: 3, vsync: this);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TripTabsHeader(
        controller: controller,
        labels: const ['Overview', 'Day by day', 'Stays & Transit'],
      ).build(context, 0, false);
}

void main() {
  test('a trip with nothing to drive does not claim "0 km total"', () {
    expect(_summary(0).savingsHeadline, 'No driving between stops');
    expect(_summary(42).savingsHeadline, 'Route optimized: 42 km total');
  });

  test('chat history groups chats by the day they were last used', () {
    final now = DateTime(2026, 12, 7, 9, 30);
    ChatSession chat(String id, DateTime created, {DateTime? lastMessage}) => ChatSession(
          id: id,
          title: id,
          groupLabel: 'Today', // what every chat was saved with
          isTrip: false,
          createdAt: created,
          messages: [
            if (lastMessage != null)
              ChatMessage(id: '$id-m', isUser: true, text: 'hi', timestamp: lastMessage),
          ],
        );
    final groups = groupChatSessionsByDay([
      chat('old but used this morning', DateTime(2026, 11, 1), lastMessage: DateTime(2026, 12, 7, 8)),
      chat('late last night', DateTime(2026, 12, 6, 23, 50)),
      chat('three days ago', DateTime(2026, 12, 4, 12)),
      chat('a month ago', DateTime(2026, 11, 5)),
      chat('just now', DateTime(2026, 12, 7, 9, 29)),
    ], now);

    expect([for (final g in groups) g.label],
        ['Today', 'Yesterday', 'Previous 7 days', 'Older']);
    expect([for (final s in groups[0].sessions) s.id],
        ['old but used this morning', 'just now']);
    expect([for (final s in groups[1].sessions) s.id], ['late last night']);
    expect([for (final s in groups[2].sessions) s.id], ['three days ago']);
    expect([for (final s in groups[3].sessions) s.id], ['a month ago']);
  });

  test('the order headline gives no second distance total and names its basis', () {
    const straightLine = RoutePlanOptimizationSummary(
      orderMethod: 'two_opt',
      costSource: 'haversine',
      baselineDistanceKm: 48,
      optimizedDistanceKm: 40,
      distanceSavedKm: 8,
      distanceSavedPercent: 16.7,
      baselineTransitMinutes: 0,
      optimizedTransitMinutes: 0,
      minutesSaved: 0,
    );
    expect(straightLine.orderHeadline, 'Visit order optimized: 17% shorter');
    expect(straightLine.orderHeadline, isNot(contains('km')));
    expect(straightLine.orderBasisLabel, 'Ordered by straight-line distance');
    expect(_summary(42).orderHeadline, 'No shorter visit order found');
    expect(_summary(42).orderBasisLabel, 'Ordered by road distance');
    expect(_summary(0).orderHeadline, 'No driving between stops');
  });

  testWidgets('trip tabs stay on one line and inside their column on a 360 px phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: _Tabs())));
    await tester.pumpAndSettle();

    for (final label in ['Overview', 'Day by day', 'Stays & Transit']) {
      // The text is scaled down to fit, so the box that holds it is what must fit.
      final box = find.ancestor(of: find.text(label), matching: find.byType(FittedBox));
      final size = tester.getSize(box.first);
      expect(size.width, lessThanOrEqualTo(120), reason: '$label is wider than its tab');
    }
  });

  testWidgets('the itinerary card keeps four clear actions and tucks the rest under More', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final seed = TravelRepository();
    final trip = seed.generateCustomTrip(destination: 'Samal Island', daysCount: 2, vibe: 'Beach');
    SharedPreferences.setMockInitialValues({
      'lakbay_traveler_state_v1': jsonEncode({
        'hasCompletedOnboarding': true,
        'activeChatId': 's1',
        'chatSessions': [
          {
            'id': 's1',
            'title': 'Samal',
            'createdAt': DateTime(2026, 12, 5).toIso8601String(),
            'messages': [
              {
                'id': 'a1',
                'isUser': false,
                'text': 'Here is your itinerary.',
                'timestamp': DateTime(2026, 12, 5).toIso8601String(),
                'attachedTrip': trip.toJson(),
                'timeline': {
                  'days': [
                    {'day': 1, 'date': null, 'items': <Map<String, dynamic>>[]},
                  ],
                  'checks': <Map<String, dynamic>>[],
                  'conflicts': <Map<String, dynamic>>[],
                  'places': <Map<String, dynamic>>[],
                  'budget': {'subtotal': '0.00', 'unknown': <String>[], 'missing_inputs': <String>[]},
                },
              },
            ],
          },
        ],
      }),
    });
    final repo = TravelRepository();
    await tester.runAsync(() => repo.initialize());
    await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('trip-summary-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('trip-summary-map')), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-revise')), findsOneWidget);
    expect(find.byKey(const ValueKey('trip-save')), findsOneWidget);
    expect(find.text('Save trip'), findsOneWidget);
    // The rest are not on the card until More is opened.
    expect(find.byKey(const ValueKey('timeline-view')), findsNothing);
    expect(find.byKey(const ValueKey('timeline-export-pdf')), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('timeline-more')));
    await tester.tap(find.byKey(const ValueKey('timeline-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timeline-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-export-pdf')), findsOneWidget);
  });

  group('one trip total everywhere', () {
    // Stored at 1,474.40 pesos. Rounding that to whole dollars and converting back
    // gave a different peso figure on each screen (26 USD = 1,482 pesos).
    ItineraryTrip tripAt1474(TravelRepository repo) => repo
        .generateCustomTrip(destination: 'Eden Nature Park', daysCount: 1, vibe: 'Nature')
        .copyWith(backendEstimatedCostPhp: 1474.4);

    test('the exact peso total wins over the rounded dollar figure', () {
      final repo = TravelRepository();
      final trip = tripAt1474(repo);
      expect(trip.totalEstimatedCostPhp(repo.phpPerUsd), 1474.4);
      expect(repo.formatTripTotal(trip), '₱1,474');
      expect(trip.totalEstimatedCostUsd * repo.phpPerUsd, isNot(1474.4));
    });

    test('a planned trip totals to the sum of its stops, not to whole dollars', () {
      final repo = TravelRepository();
      final base = repo
          .generateCustomTrip(destination: 'Eden Nature Park', daysCount: 1, vibe: 'Nature')
          .copyWith(flights: const [], hotels: const []);
      final rate = repo.phpPerUsd;
      // One stop at 1,500 pesos: 26.3 dollars, which used to round to 26 (about 1,482).
      final trip = base.copyWith(
        days: [
          ItineraryDay(
            dayNumber: 1,
            cityTitle: 'Davao City',
            summary: '',
            lat: 7.07,
            lng: 125.6,
            stops: [
              ItineraryStop(
                time: '09:00',
                title: 'Eden Nature Park',
                description: '',
                category: 'nature',
                costEstimateUsd: 1500 / rate,
                lat: 7.07,
                lng: 125.6,
              ),
            ],
          ),
        ],
      );
      final stopsPhp = trip.days
          .expand((d) => d.stops)
          .fold<double>(0, (sum, s) => sum + s.costEstimateUsd * rate);
      expect(trip.totalEstimatedCostPhp(rate), closeTo(stopsPhp, 0.01));
      expect(repo.formatTripTotal(trip), repo.formatCurrencyAmount(stopsPhp));
      expect(stopsPhp, closeTo(1500, 0.01));
    });

    group('a trip saved with the old whole-dollar total', () {
      ItineraryTrip oneStopTrip(TravelRepository repo, {required double stopPhp, double? savedTotalPhp}) {
        final rate = repo.phpPerUsd;
        return repo
            .generateCustomTrip(destination: 'Eden Nature Park', daysCount: 1, vibe: 'Nature')
            .copyWith(
              flights: const [],
              hotels: const [],
              backendEstimatedCostPhp: savedTotalPhp,
              days: [
                ItineraryDay(
                  dayNumber: 1,
                  cityTitle: 'Davao City',
                  summary: '',
                  lat: 7.07,
                  lng: 125.6,
                  stops: [
                    ItineraryStop(
                      time: '09:00',
                      title: 'Eden Nature Park',
                      description: '',
                      category: 'nature',
                      costEstimateUsd: stopPhp / rate,
                      lat: 7.07,
                      lng: 125.6,
                    ),
                  ],
                ),
              ],
            );
      }

      test('shows what its stops add up to, not the rounded figure it was saved with', () {
        final repo = TravelRepository();
        final rate = repo.phpPerUsd;
        // 1,500 pesos of stops was saved as 26 dollars: about 1,482 pesos.
        final trip = oneStopTrip(repo, stopPhp: 1500, savedTotalPhp: 26 * rate);

        expect(trip.totalEstimatedCostPhp(rate), closeTo(1500, 0.01));
        expect(repo.formatTripTotal(trip), repo.formatCurrencyAmount(1500));
      });

      test('keeps a server total that includes costs no stop shows', () {
        final repo = TravelRepository();
        final trip = oneStopTrip(repo, stopPhp: 1500, savedTotalPhp: 2000);

        expect(trip.totalEstimatedCostPhp(repo.phpPerUsd), 2000);
      });

      test('keeps an exact peso total that is not a whole number of dollars', () {
        final repo = TravelRepository();
        final trip = oneStopTrip(repo, stopPhp: 1500, savedTotalPhp: 1474.4);

        expect(trip.totalEstimatedCostPhp(repo.phpPerUsd), 1474.4);
      });

      test('a trip with no stop prices keeps its saved total', () {
        final repo = TravelRepository();
        final trip = oneStopTrip(repo, stopPhp: 0, savedTotalPhp: 26 * repo.phpPerUsd);

        expect(trip.totalEstimatedCostPhp(repo.phpPerUsd), 26 * repo.phpPerUsd);
      });
    });

    test('with no exact total, it falls back to dollars at the current rate', () {
      final repo = TravelRepository();
      final trip = repo.generateCustomTrip(destination: 'Eden', daysCount: 1, vibe: 'Nature');
      final usd = trip.totalEstimatedCostUsd;
      expect(
        trip.totalEstimatedCostPhp(repo.phpPerUsd),
        usd > 0 ? usd * repo.phpPerUsd : isNull,
      );
    });

    testWidgets('My Trips and the trip screen show the same peso total', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository();
      final trip = tripAt1474(repo);
      repo.saveTripToMyTrips(trip);

      await tester.pumpWidget(MaterialApp(home: MyTripsScreen(repo: repo)));
      await tester.pumpAndSettle();
      expect(find.textContaining('₱1,474'), findsWidgets);
      expect(find.textContaining('₱1,482'), findsNothing);

      await tester.pumpWidget(MaterialApp(home: TripDetailScreen(trip: trip, repo: repo)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('₱1,474'), findsWidgets);
      expect(find.textContaining('₱1,482'), findsNothing);
    });
  });

  group('offline banner', () {
    TravelRepository repoWith(MockClient client) => TravelRepository(
          apiCatalog: LakbayApiCatalogService(
            baseUrlOverride: 'https://api.lakbay.test/api/v1',
            client: client,
          ),
        );

    test('a request that cannot reach the server marks the app offline, and an answer clears it', () async {
      var online = false;
      var serverError = false;
      final repo = repoWith(MockClient((request) async {
        if (!online) throw http.ClientException('Failed to fetch');
        return http.Response(serverError ? 'bad gateway' : '[]', serverError ? 502 : 200);
      }));
      var notified = 0;
      repo.addListener(() => notified++);

      expect(repo.isOffline, isFalse);
      await repo.apiCatalog.fetchAllActiveDestinations();
      expect(repo.isOffline, isTrue);
      expect(notified, greaterThan(0));

      // Back on the network: any answer, even a server error, means it is reachable.
      online = true;
      serverError = true;
      await repo.apiCatalog.fetchAllActiveDestinations();
      expect(repo.isOffline, isFalse);
    });

    testWidgets('the banner appears when the connection drops mid-session and goes when it returns', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({'hasCompletedOnboarding': true, 'isGuestBrowsing': true}),
      });
      var online = true;
      final repo = repoWith(MockClient((request) async {
        if (!online) throw http.ClientException('Failed to fetch');
        if (request.url.path == '/api/v1/destinations') {
          // One place, so a loaded catalog is not mistaken for an empty (offline) one.
          return http.Response(
            jsonEncode([
              {
                'destination_id': 1,
                'name': 'Davao Spot',
                'district': 'Davao City',
                'category': 'Nature',
                'lat': 7.07,
                'lng': 125.61,
                'description': 'A place',
                'estimated_cost': 1200,
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      }));
      await tester.runAsync(() => repo.initialize());
      await tester.pumpWidget(LakbayTravelApp(repository: repo));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(MainNavigationShell), findsOneWidget);
      expect(find.textContaining('You are offline'), findsNothing);
      double pagesBottomPadding() => MediaQuery.paddingOf(
            tester.element(find.byType(FadeThroughIndexedStack)),
          ).bottom;
      final onlineBottom = pagesBottomPadding();
      expect(onlineBottom, greaterThan(0), reason: 'pages are told the nav height');

      online = false;
      await tester.runAsync(() => repo.apiCatalog.fetchAllActiveDestinations());
      await tester.pump();
      expect(find.textContaining('You are offline'), findsOneWidget);
      // The banner must not drop the nav's height, or map controls slide under it.
      expect(pagesBottomPadding(), onlineBottom);
      // Tapping it retries, so it is a full-size target.
      expect(tester.getSize(find.ancestor(of: find.textContaining('You are offline'), matching: find.byType(InkWell)).first).height, greaterThanOrEqualTo(48));

      online = true;
      await tester.runAsync(() async {
        await repo.apiCatalog.fetchAllActiveDestinations();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      expect(find.textContaining('You are offline'), findsNothing);
    });

    testWidgets('the banner clears by itself once a waking server answers, with no tap', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      // A sleeping server answers 503 (or times out) until it has started.
      var awake = false;
      var catalogCalls = 0;
      final repo = repoWith(MockClient((request) async {
        if (request.url.path == '/api/v1/destinations') {
          catalogCalls++;
          if (!awake) return http.Response('starting', 503);
          return http.Response(
            jsonEncode([
              {
                'destination_id': 1,
                'name': 'Davao Spot',
                'district': 'Davao City',
                'category': 'Nature',
                'lat': 7.07,
                'lng': 125.61,
                'description': 'A place',
                'estimated_cost': 1200,
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      }));
      addTearDown(repo.dispose);

      await repo.refreshFromApi();
      expect(repo.isOffline, isTrue);

      // Still asleep at the first retry: it keeps trying, waiting longer.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(catalogCalls, 2);
      expect(repo.isOffline, isTrue);

      awake = true;
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(catalogCalls, 3);
      expect(repo.isOffline, isFalse);

      // Once loaded, it stops retrying.
      await tester.pump(const Duration(minutes: 3));
      expect(catalogCalls, 3);
    });

    testWidgets('a catalog answer that waiting cannot fix (404) is not retried', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      var catalogCalls = 0;
      final repo = repoWith(MockClient((request) async {
        if (request.url.path == '/api/v1/destinations') catalogCalls++;
        return http.Response('{}', 404);
      }));
      addTearDown(repo.dispose);

      await repo.refreshFromApi();
      expect(repo.isOffline, isTrue);
      await tester.pump(const Duration(minutes: 3));
      expect(catalogCalls, 1);
    });
  });
}
