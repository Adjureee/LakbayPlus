import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/timeline_models.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/models/weather_models.dart';
import 'package:lakbay_travel/screens/explore_screen.dart';
import 'package:lakbay_travel/screens/my_trips_screen.dart';
import 'package:lakbay_travel/screens/onboarding_screen.dart';
import 'package:lakbay_travel/screens/profile_screen.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/screens/trip_route_map_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/route_optimizer.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/services/trip_pdf.dart';
import 'package:lakbay_travel/widgets/explore/destination_overview_sheet.dart';
import 'package:lakbay_travel/widgets/explore/explore_map_split_view.dart';
import 'package:lakbay_travel/widgets/timeline_widgets.dart';
import 'package:lakbay_travel/widgets/trip/commuter_route_guide_card.dart';
import 'package:lakbay_travel/widgets/trip_management_sheets.dart';
import 'package:lakbay_travel/widgets/weather_forecast_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

ItineraryTrip _sampleTrip({
  int? backendTripId,
  DateTime? startDate,
  double? budgetPhp,
  List<ItineraryDay>? days,
}) {
  return ItineraryTrip(
    id: backendTripId != null ? 'cloud_$backendTripId' : 'draft_1',
    title: 'Davao Highlights',
    destination: 'Davao City',
    daysCount: (days?.length ?? 2),
    centerLat: 7.07,
    centerLng: 125.61,
    heroAsset: 'assets/home_backdrops/01-samal-island.jpg',
    vibeTag: 'Nature',
    overviewText: 'Evidence-grounded Davao stops.',
    bestMonths: 'Dec – May',
    avgTemp: '',
    expertName: 'Lakbay+ AI',
    expertTip: 'Check ferry schedules.',
    startDate: startDate,
    backendTripId: backendTripId,
    backendDestinationIds: const [12, 14],
    backendBudgetPhp: budgetPhp,
    days: days ??
        const [
          ItineraryDay(
            dayNumber: 1,
            cityTitle: 'Davao City',
            summary: 'Morning heritage & park stops',
            lat: 7.0722,
            lng: 125.6095,
            stops: [
              ItineraryStop(
                time: '09:00 AM',
                title: "People's Park Davao",
                description: 'Central city green space.',
                category: 'park',
                costEstimateUsd: 0.0,
                lat: 7.0722,
                lng: 125.6095,
                destinationId: 12,
                timeBasis: 'opening_hours',
                durationBasis: 'recorded',
                durationMinutes: 90,
              ),
              ItineraryStop(
                time: '11:00 AM',
                title: 'Philippine Eagle Center',
                description: 'Conservation sanctuary.',
                category: 'nature',
                costEstimateUsd: 10.0, // PHP 570 attraction fee (never shown as commute fare!)
                lat: 7.1852,
                lng: 125.4152,
                destinationId: 14,
                travelFromPrevMinutes: 55,
                travelFromPrevKm: 32.0,
              ),
            ],
          ),
          ItineraryDay(
            dayNumber: 2,
            cityTitle: 'Samal Island',
            summary: 'Island coast day',
            lat: 7.0710,
            lng: 125.7350,
            stops: [
              ItineraryStop(
                time: '10:00 AM',
                title: 'Hagimit Falls',
                description: 'Terraced pools.',
                category: 'waterfall',
                costEstimateUsd: 1.75,
                lat: 7.0710,
                lng: 125.7350,
                destinationId: 15,
              ),
            ],
          ),
        ],
    flights: const [],
    hotels: const [],
  );
}

Future<TravelRepository> _initRepo(
  WidgetTester tester, {
  http.Client? client,
  Map<String, dynamic>? savedState,
}) async {
  SharedPreferences.setMockInitialValues({
    if (savedState != null) 'lakbay_traveler_state_v1': jsonEncode(savedState),
  });
  final repo = TravelRepository(
    apiCatalog: LakbayApiCatalogService(
      baseUrlOverride:
          client == null ? '' : 'https://api.lakbay.test/api/v1',
      client: client,
    ),
  );
  await tester.runAsync(() => repo.initialize());
  return repo;
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('WS1 & WS9 — Itinerary HCI, Live Timeline & Reduced Motion', () {
    testWidgets('TripDetailScreen starts on Overview -> Day by day -> Stays & Transit without duplicate map or Inspect', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = await _initRepo(tester);
      final trip = _sampleTrip();

      await tester.pumpWidget(
        MaterialApp(home: TripDetailScreen(trip: trip, repo: repo)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final tabs = tester.widgetList<Tab>(find.byType(Tab)).map((t) => ((t.child! as FittedBox).child! as Text).data).toList();
      expect(tabs, ['Overview', 'Day by day', 'Stays & Transit']);
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
      expect(find.text('Play Tour'), findsNothing);
      expect(find.text('Inspect'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TimelineScreen observes repo.lastTimeline via ListenableBuilder and renders Open Trip + unverified', (tester) async {
      final repo = await _initRepo(tester);
      final initialTimeline = TimelineData.fromJson({
        'days': [
          {
            'day': 1,
            'date': '2026-12-10',
            'items': [
              {
                'kind': 'visit',
                'day': 1,
                'starts_at': '09:00',
                'ends_at': '10:30',
                'duration_minutes': 90,
                'time_basis': 'opening_hours',
                'duration_basis': 'recorded',
                'label': "People's Park Davao",
                'destination_id': 12,
                'costs': const [],
                'notes': const [],
              }
            ],
          }
        ],
        'conflicts': const [],
        'checks': const [],
        'budget': const {'status': 'unknown', 'known_total': 0, 'daily': []},
        'feasible': true,
        'unverified': ['Ferry schedule after 17:00 unconfirmed.'],
        'assumptions': const [],
        'pins': const [],
      });

      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: TimelineScreen(
            timeline: initialTimeline,
            repo: repo,
            onOpenTrip: () => opened = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('timeline-unverified-card')), findsNothing);
      expect(find.byKey(const ValueKey('timeline-checks')), findsOneWidget);
      expect(find.textContaining('Ferry schedule after 17:00 unconfirmed.'), findsOneWidget);
      expect(find.text('Inspect'), findsNothing);
      expect(find.text('Open Trip'), findsOneWidget);
      await tester.tap(find.text('Open Trip'));
      expect(opened, isTrue);
    });

    testWidgets('OnboardingScreen & MyTripsScreen settle under MediaQuery disableAnimations', (tester) async {
      final repo = await _initRepo(tester);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: OnboardingScreen(repo: repo),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: MyTripsScreen(repo: repo, initialTab: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No saved places yet'), findsOneWidget);
    });
  });

  group('WS2 — CommuterRouteGuideCard & DestinationOverviewSheet', () {
    testWidgets('CommuterRouteGuideCard never prints attraction fee as commute fare', (tester) async {
      final repo = await _initRepo(
        tester,
        client: MockClient((req) async {
          if (req.url.path == '/api/v1/destinations/14/commute') {
            return http.Response(
              jsonEncode({
                'routes': [
                  {
                    'commute_route_id': 501,
                    'destination_id': 14,
                    'start_area': 'Davao City',
                    'total_minutes': 50,
                    'minutes_complete': true,
                    'total_fare_per_person_php': 95.0,
                    'fare_complete': true,
                    'transfers': 1,
                    'steps': [
                      {
                        'vehicle': 'jeepney',
                        'from_place': 'Bankerohan Terminal',
                        'to_place': 'Calinan Center',
                        'minutes': 35,
                        'fare_php': 65.0,
                      },
                      {
                        'vehicle': 'tricycle',
                        'from_place': 'Calinan Center',
                        'to_place': 'Malagos Gate',
                        'minutes': 15,
                        'fare_php': 30.0,
                      },
                    ],
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/transportation')) {
            return http.Response('[]', 200);
          }
          return http.Response('{}', 200);
        }),
      );
      final trip = _sampleTrip();
      await tester.runAsync(() => repo.loadLiveDetailsForTrip(trip));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CommuterRouteGuideCard(
                trip: trip,
                repo: repo,
                onOpenFullDirections: () {},
                onAddExpense: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Attraction cost is PHP 570 ($10 * 57), commute fare is PHP 95 (never 570!).
      expect(find.textContaining('95'), findsWidgets);
      expect(find.textContaining('570'), findsNothing);
    });

    testWidgets('DestinationOverviewSheet shows Getting There & Commute, Heart toggle, and short stay 1–2 hrs', (tester) async {
      final repo = await _initRepo(tester);
      const place = ExploreTrip(
        locale: 'en',
        id: 'api_12',
        apiDestinationId: 12,
        title: "People's Park Davao",
        district: 'Davao City',
        tag: 'park',
        thumbnailUrl: '',
        lat: 7.0722,
        lng: 125.6095,
        stayDurationType: 'short',
        howToGetThere: 'Take any Bankerohan or Claveria PUJ to Palma Gil St.',
        estimatedTravelTime: '15–20 min from downtown',
        transportAccessibility: 'jeepney / taxi',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDestinationOverviewSheet(
                  ctx,
                  place: place,
                  repo: repo,
                  onAddToTrip: () {},
                  onPlanWithAi: () {},
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.textContaining('1–2 hrs'), findsWidgets);
      expect(find.byKey(const ValueKey('overview-heart-api_12')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('overview-heart-api_12')));
      await tester.pumpAndSettle();
      expect(repo.isTripInBucketList('api_12'), isTrue);

      await tester.drag(find.byType(Scrollable).last, const Offset(0, -350));
      await tester.pumpAndSettle();
      expect(find.text('Getting There & Commute'), findsOneWidget);
      expect(find.textContaining('Bankerohan or Claveria PUJ'), findsOneWidget);
    });
  });

  group('WS3 — Route Map HUD, Unique Keys & Leg Cards', () {
    testWidgets('TripRouteMapScreen uses unique traffic-toggle-chip, hides Day chips with HUD, and drops Full Timeline accordion', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = await _initRepo(tester);
      final trip = _sampleTrip();

      await tester.pumpWidget(
        MaterialApp(home: TripRouteMapScreen(trip: trip, repo: repo)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const ValueKey('map-layers-btn')), findsOneWidget);
      expect(find.textContaining('Full 2-Day Route Timeline'), findsNothing);
      expect(find.byKey(const ValueKey('day-filter-all')), findsOneWidget);
      expect(find.byKey(const ValueKey('active-stop-callout')), findsOneWidget);

      // Open Map Layers sheet -> Traffic toggle chip lives cleanly inside.
      await tester.tap(find.byKey(const ValueKey('map-layers-btn')));
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const ValueKey('traffic-toggle-chip')), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Hide HUD via overflow menu -> day chips disappear cleanly and Show controls appears.
      await tester.tap(find.byKey(const ValueKey('route-overflow-menu-btn')));
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.byKey(const ValueKey('toggle-hud-btn')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('day-filter-all')), findsNothing);
      expect(find.text('Show controls'), findsOneWidget);
    });
  });

  group('WS4 — Open-Meteo WMO 0..99, Date Set & Weather Display', () {
    test('Weather forecast endpoint preserves Open-Meteo WMO codes 0..99 intact', () async {
      final catalog = LakbayApiCatalogService(
        baseUrlOverride: 'https://api.lakbay.test/api/v1',
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'days': [
                {'date': '2026-12-06', 'condition': {'code': 0, 'main': 'Clear sky'}, 'temp_min_c': 25, 'temp_max_c': 32},
                {'date': '2026-12-07', 'condition': {'code': 61, 'main': 'Light rain'}, 'temp_min_c': 24, 'temp_max_c': 29},
                {'date': '2026-12-08', 'condition': {'code': 95, 'main': 'Thunderstorm'}, 'temp_min_c': 23, 'temp_max_c': 28},
              ],
            }),
            200,
          );
        }),
      );
      final forecast = await catalog.getWeatherForecast('tok', lat: 7.07, lng: 125.61, days: 3);
      expect(forecast.map((d) => d.wmoCode).toList(), [0, 61, 95]);
    });

    test('setTripStartDate matches exact calendar day without DST shift and stores condition/temp', () async {
      final today = DateTime.now();
      final d1Str =
          '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
      final d2 = DateTime(today.year, today.month, today.day + 1);
      final d2Str =
          '${d2.year.toString().padLeft(4, '0')}-${d2.month.toString().padLeft(2, '0')}-${d2.day.toString().padLeft(2, '0')}';

      final client = MockClient((req) async {
        if (req.url.path.contains('/weather/forecast')) {
          return http.Response(
            jsonEncode({
              'days': [
                {'date': d1Str, 'condition': {'code': 2, 'main': 'Partly cloudy'}, 'temp_min_c': 26, 'temp_max_c': 32},
                {'date': d2Str, 'condition': {'code': 61, 'main': 'Light rain'}, 'temp_min_c': 24, 'temp_max_c': 30},
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(
          baseUrlOverride: 'https://api.lakbay.test/api/v1',
          client: client,
        ),
      );
      SharedPreferences.setMockInitialValues({});
      await repo.initialize();

      final trip = _sampleTrip();
      final updated = await repo.setTripStartDate(trip, DateTime(today.year, today.month, today.day));
      expect(updated.days[0].wmoWeatherCode, 2);
      expect(updated.days[1].wmoWeatherCode, 61);
      expect(updated.avgTempC, isNotNull);

      repo.setTemperatureUnit('F');
      expect(updated.formattedAvgTemp('F'), contains('°F'));
    });

    testWidgets('WeatherForecastCard renders matching trip dates clearly', (tester) async {
      final today = DateTime(2026, 12, 10);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WeatherForecastCard(
              forecast: WeatherForecastBundle(
                days: [
                  WeatherDayForecast(
                    date: today,
                    tempMinC: 25,
                    tempMaxC: 31,
                    tempAvgC: 28,
                    wmoCode: 2,
                    condition: 'Partly cloudy',
                  ),
                ],
              ),
              temperatureUnit: 'C',
              locationLabel: 'Davao City',
              tripStartDate: today,
              tripEndDate: today,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Weather · Davao City'), findsOneWidget);
      expect(find.textContaining('31°C'), findsOneWidget);
    });
  });

  group('WS5 & WS6 — Budget, Balances, PDF & Collab', () {
    testWidgets('Budget & PDF sheet hides Child Share when 0 kids, shows balances & category totals, and paired PDF buttons', (tester) async {
      final repo = await _initRepo(
        tester,
        savedState: {
          'hasCompletedOnboarding': true,
          'savedTrips': [_sampleTrip(backendTripId: 9, budgetPhp: 8000).toJson()],
          'authSession': {
            'accessToken': 'tok',
            'refreshToken': 'ref',
            'userId': 11,
            'email': 'marco@lakbay.ph',
            'fullName': 'Owner Marco',
          },
        },
        client: MockClient((req) async {
          if (req.url.path == '/api/v1/trips/9/members') {
            return http.Response(
              jsonEncode([
                {'trip_member_id': 1, 'trip_id': 9, 'user_id': 11, 'full_name': 'Owner Marco', 'email': 'marco@lakbay.ph', 'role': 'owner', 'status': 'active'},
                {'trip_member_id': 2, 'trip_id': 9, 'user_id': 22, 'full_name': 'Claire Tan', 'email': 'claire@lakbay.ph', 'role': 'member', 'status': 'active'},
              ]),
              200,
            );
          }
          if (req.url.path == '/api/v1/trips/9/expenses') {
            return http.Response(
              jsonEncode([
                {'trip_expense_id': 1, 'trip_id': 9, 'paid_by_trip_member_id': 1, 'paid_by_full_name': 'Owner Marco', 'category': 'food', 'title': 'Seafood Lunch', 'amount': '1200.00', 'expense_date': '2026-12-10', 'status': 'active'},
              ]),
              200,
            );
          }
          if (req.url.path == '/api/v1/trips/9/expenses/summary') {
            return http.Response(
              jsonEncode({
                'trip_id': 9,
                'total_budget': '8000.00',
                'total_spent': '1200.00',
                'remaining_budget': '6800.00',
                'percent_used': 15.0,
                'budget_alert_level': 'ok',
                'adult_count': 2,
                'child_count': 0,
                'adult_share': '600.00',
                'child_share': '0.00',
                'category_breakdown': [
                  {'category': 'food', 'total': '1200.00'},
                ],
                'member_balances': [
                  {'trip_member_id': 1, 'user_id': 11, 'full_name': 'Owner Marco', 'paid_total': '1200.00', 'share_total': '600.00', 'net_balance': '600.00'},
                  {'trip_member_id': 2, 'trip_id': 9, 'user_id': 22, 'full_name': 'Claire Tan', 'paid_total': '0.00', 'share_total': '600.00', 'net_balance': '-600.00'},
                ],
              }),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showTripBudgetAndPdfSheet(
                  ctx,
                  repo: repo,
                  trip: _sampleTrip(backendTripId: 9, budgetPhp: 8000),
                ),
                child: const Text('Open Budget'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Budget'));
      await tester.pumpAndSettle();

      expect(find.text('Itinerary PDF'), findsOneWidget);
      expect(find.text('Expense Report'), findsOneWidget);
      expect(find.text('Child Share'), findsNothing);
      final budgetScrollable = find
          .descendant(
            of: find.byType(DraggableScrollableSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Who Owes Whom'),
        150,
        scrollable: budgetScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Spending by Category'), findsOneWidget);
      expect(find.text('Who Owes Whom'), findsOneWidget);
      expect(find.textContaining('Is owed'), findsOneWidget);
      expect(find.textContaining('Owes'), findsWidgets);
    });

    test('TripPdfBuilder renders valid PDF bytes with live expenses and Fahrenheit unit', () async {
      final trip = _sampleTrip(budgetPhp: 5000).copyWith(avgTemp: '30°C', avgTempC: 30.0);
      final bytes = await TripPdfBuilder.build(
        trip,
        phpPerUsd: 57.0,
        temperatureUnit: 'F',
        expenses: [
          TripExpenseItem.fromJson({
            'trip_expense_id': 1,
            'trip_id': 9,
            'paid_by_trip_member_id': 1,
            'paid_by_full_name': 'Marco',
            'category': 'transport',
            'title': 'Ferry ticket',
            'amount': '350.00',
            'expense_date': '2026-12-10',
            'status': 'active',
          }),
        ],
        expenseSummary: TripExpenseSummary.fromJson({
          'trip_id': 9,
          'total_budget': '5000.00',
          'total_spent': '350.00',
          'remaining_budget': '4650.00',
          'percent_used': 7.0,
          'budget_alert_level': 'ok',
          'adult_count': 2,
          'child_count': 0,
          'adult_share': '175.00',
          'child_share': '0.00',
          'member_balances': [
            {'trip_member_id': 1, 'user_id': 11, 'full_name': 'Marco', 'paid_total': '350.00', 'share_total': '175.00', 'net_balance': '175.00'},
          ],
        }),
      );
      expect(bytes, isA<Uint8List>());
      expect(bytes.length, greaterThan(500));
      expect(String.fromCharCodes(bytes.sublist(0, 4)), '%PDF');
    });

    testWidgets('Collab sheet maps in_progress -> ongoing and shows Save Trip to Collaborate on draft trips', (tester) async {
      final repo = await _initRepo(
        tester,
        savedState: {
          'hasCompletedOnboarding': true,
          'authSession': {
            'accessToken': 'tok',
            'refreshToken': 'ref',
            'userId': 11,
            'email': 'marco@lakbay.ph',
            'fullName': 'Owner Marco',
          },
        },
        client: MockClient((_) async => http.Response('[]', 200)),
      );
      final item = TripTaskItem.fromJson({
        'trip_task_id': 10,
        'trip_id': 9,
        'title': 'Check tide schedule',
        'status': 'in_progress',
      });
      expect(item.status, 'ongoing');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showTripCollaborationSheet(
                  ctx,
                  repo: repo,
                  trip: _sampleTrip(backendTripId: null),
                ),
                child: const Text('Open Collab'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Collab'));
      await tester.pumpAndSettle();

      expect(find.text('Save Trip to Collaborate'), findsOneWidget);
      expect(find.text('Ongoing'), findsOneWidget);
    });
  });

  group('WS7 & WS8 — Realtime Settings, Discover Top 5, Heart = Saved & Full Map', () {
    testWidgets('Settings changes persist and format currency / gate notifications immediately', (tester) async {
      final repo = await _initRepo(tester);
      expect(repo.formatCurrencyAmount(570), contains('₱570'));


      repo.setBuilderPace(TripPace.relaxed);
      repo.setLocale('tl');
      repo.setNotificationsEnabled(false);

      expect(repo.builderPace, TripPace.relaxed);
      expect(repo.locale, 'tl');
      expect(repo.priceDropAlertsEnabled, isFalse);
      expect(repo.unreadNotificationCount, 0);
    });

    testWidgets('ExploreScreen Heart saves destination -> MyTrips Saved Places & Profile count sync live', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = await _initRepo(tester);

      await tester.pumpWidget(MaterialApp(home: ExploreScreen(repo: repo)));
      await tester.pumpAndSettle();

      final heartFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('discover-grid-heart-'),
      );
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -450));
      await tester.pumpAndSettle();
      expect(heartFinder, findsWidgets);

      final firstHeartKey = (tester.widget(heartFinder.first).key! as ValueKey<String>).value;
      final savedPlaceId = firstHeartKey.replaceFirst('discover-grid-heart-', '');
      await tester.ensureVisible(heartFinder.first);
      await tester.tap(heartFinder.first);
      await tester.pumpAndSettle();

      expect(repo.savedPlacesCount, 1);
      expect(repo.savedPlaces.first.id, savedPlaceId);
      final savedTitle = repo.savedPlaces.first.title;

      // MyTrips Saved Places tab displays the hearted place and removes it when unhearted.
      await tester.pumpWidget(MaterialApp(home: MyTripsScreen(repo: repo, initialTab: 1)));
      await tester.pumpAndSettle();
      expect(find.text(savedTitle), findsWidgets);

      await tester.tap(find.byKey(ValueKey('saved-place-heart-$savedPlaceId')));
      await tester.pumpAndSettle();
      expect(repo.savedPlacesCount, 0);
      expect(find.text('No saved places yet'), findsOneWidget);

      // ProfileScreen renders Saved places row reactively.
      await tester.pumpWidget(MaterialApp(home: ProfileScreen(repo: repo)));
      await tester.pumpAndSettle();
      expect(find.text('Saved places'), findsOneWidget);
      expect(find.text('0'), findsWidgets);
    });

    testWidgets('Mobile Discover Map renders floating filter strip, Top 5, Saved, Heart & zoom controls', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = await _initRepo(tester);
      final places = repo.allTrips.take(3).toList();
      var top5Toggled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExploreMapSplitView(
              repo: repo,
              places: places,
              selectedPlace: places.first,
              onSelectPlace: (_) {},
              onOpenPlace: (_) {},
              onToggleSavePlace: (p) => repo.toggleBucketListTrip(p.id),
              showTop5Active: false,
              onToggleTop5: () => top5Toggled = true,
              savedOnlyActive: false,
              onToggleSavedOnly: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('map-filter-top5')), findsOneWidget);
      expect(find.byKey(const ValueKey('map-filter-saved')), findsOneWidget);
      expect(find.textContaining('List ('), findsOneWidget);
      expect(find.byTooltip('Map Layers'), findsOneWidget);
      expect(find.byTooltip('Fit Route Stops'), findsOneWidget);
      expect(find.byTooltip('Zoom In'), findsOneWidget);
      expect(find.byKey(ValueKey('map-card-heart-${places.first.id}')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('map-filter-top5')));
      expect(top5Toggled, isTrue);
    });
  });
}
