import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/chat/trip_summary_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'Timeline chat itinerary preserves startDate, travelMode, route legs, and auto-loads 16-day guest weather',
    () async {
      final now = DateTime.now();
      final targetStart = DateTime(now.year, now.month, now.day).add(const Duration(days: 7));
      final startIso =
          '${targetStart.year.toString().padLeft(4, '0')}-${targetStart.month.toString().padLeft(2, '0')}-${targetStart.day.toString().padLeft(2, '0')}';
      final day2 = targetStart.add(const Duration(days: 1));
      final day2Iso =
          '${day2.year.toString().padLeft(4, '0')}-${day2.month.toString().padLeft(2, '0')}-${day2.day.toString().padLeft(2, '0')}';

      final requestedPaths = <String>[];
      final client = MockClient((request) async {
        final path = request.url.path.replaceFirst('/api/v1', '');
        requestedPaths.add('${request.method} $path?${request.url.query}');
        if (path == '/destinations/facets') {
          return http.Response(jsonEncode({'total_places': 2, 'groups': []}), 200);
        }
        if (path == '/destinations') {
          return http.Response(
            jsonEncode([
              {
                'destination_id': 1,
                'name': "People's Park",
                'category': 'park',
                'district': 'Davao City',
                'location': 'Davao City',
                'lat': 7.0715,
                'lng': 125.6083,
                'estimated_cost': 0,
              },
              {
                'destination_id': 2,
                'name': 'Eden Nature Park',
                'category': 'nature park',
                'district': 'Toril',
                'location': 'Toril, Davao City',
                'lat': 7.0321,
                'lng': 125.4391,
                'estimated_cost': 650,
              },
            ]),
            200,
          );
        }
        if (path == '/ai/chat' || path == '/ai/chat/guest') {
          return http.Response(
            jsonEncode({
              'chat_response': 'Here is your 2-day Davao plan.',
              'model_id': 'mock',
              'planning': {
                'intent': 'plan_trip',
                'input_revision': 2,
                'preview': {
                  'state': {
                    'destination_ids': [1, 2],
                    'day_count': 2,
                    'traveler_count': 2,
                    'total_budget': '6000',
                    'travel_start_date': startIso,
                    'selected_transport_option_ids': ['mode:personal_vehicle'],
                  },
                },
                'conversation': {'missing_details': [], 'optional_details': []},
                'suggested_replies': [],
              },
            }),
            200,
          );
        }
        if (path == '/planning/timeline') {
          return http.Response(
            jsonEncode({
              'timeline': {
                'feasible': true,
                'days': [
                  {
                    'day': 1,
                    'date': startIso,
                    'items': [
                      {
                        'kind': 'depart',
                        'label': 'Leave downtown Davao',
                        'duration_minutes': 0,
                        'time_basis': 'confirmed',
                      },
                      {
                        'kind': 'travel',
                        'label': "Drive to People's Park",
                        'duration_minutes': 14,
                        'time_basis': 'supported',
                        'travel': {
                          'from_label': 'Downtown',
                          'to_label': "People's Park",
                          'minutes': 14,
                          'basis': 'supported',
                        },
                      },
                      {
                        'kind': 'visit',
                        'label': "People's Park",
                        'destination_id': 1,
                        'starts_at': '09:00',
                        'duration_minutes': 90,
                        'time_basis': 'confirmed',
                        'costs': [],
                      },
                    ],
                  },
                  {
                    'day': 2,
                    'date': day2Iso,
                    'items': [
                      {
                        'kind': 'travel',
                        'label': 'Drive to Eden Nature Park',
                        'duration_minutes': 48,
                        'time_basis': 'supported',
                        'travel': {
                          'from_label': "People's Park",
                          'to_label': 'Eden Nature Park',
                          'minutes': 48,
                          'basis': 'supported',
                        },
                      },
                      {
                        'kind': 'visit',
                        'label': 'Eden Nature Park',
                        'destination_id': 2,
                        'starts_at': '09:30',
                        'duration_minutes': 180,
                        'time_basis': 'confirmed',
                        'costs': [],
                      },
                    ],
                  },
                ],
                'conflicts': [],
                'checks': [],
                'budget': {
                  'subtotal': 1300,
                  'known': [],
                  'unknown': [],
                  'fit': 'within',
                },
                'unverified': [],
                'assumptions': [],
                'pins': [],
              },
            }),
            200,
          );
        }
        if (path == '/routes/plan/guest') {
          return http.Response(
            jsonEncode({
              'route_provider': 'osrm',
              'is_estimated': false,
              'total_distance_km': 32.4,
              'total_duration_minutes': 62,
              'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
              'legs': [
                {
                  'from_destination_id': 1,
                  'to_destination_id': 2,
                  'from_name': "People's Park",
                  'to_name': 'Eden Nature Park',
                  'distance_km': 28.0,
                  'duration_minutes': 48,
                  'is_estimated': false,
                },
              ],
              'segments': [],
              'warnings': [],
              'sea_crossings': [],
            }),
            200,
          );
        }
        if (path == '/weather/current') {
          return http.Response(
            jsonEncode({
              'provider': 'open-meteo',
              'temp_c': 30.0,
              'condition': {'code': 800, 'main': 'Clear', 'description': 'clear sky'},
            }),
            200,
          );
        }
        if (path == '/weather/forecast') {
          return http.Response(
            jsonEncode({
              'provider': 'open-meteo',
              'current': {
                'temp_c': 30.0,
                'feels_like_c': 33.0,
                'humidity_percent': 72,
                'wind_speed_mps': 2.5,
                'condition': {'code': 800, 'main': 'Clear', 'description': 'clear sky'},
              },
              'days': [
                {
                  'date': startIso,
                  'temp_avg_c': 28.0,
                  'temp_min_c': 24.0,
                  'temp_max_c': 31.0,
                  'rain_chance_percent': 20,
                  'condition': {'code': 801, 'main': 'Clouds', 'description': 'partly cloudy'},
                },
                {
                  'date': day2Iso,
                  'temp_avg_c': 25.0,
                  'temp_min_c': 21.0,
                  'temp_max_c': 28.0,
                  'rain_chance_percent': 45,
                  'condition': {'code': 500, 'main': 'Rain', 'description': 'light rain'},
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(
          baseUrlOverride: 'https://lakbay.test/api/v1',
          client: client,
        ),
        locationService: LocationService(
          customFetcher: () async =>
              const LocationResult(granted: false, statusMessage: 'Declined'),
        ),
      );
      await repo.initialize();

      // Signed-out / guest traveler plans a trip with start date set in AI Chat.
      expect(repo.isSignedIn, isFalse);
      await repo.sendChatMessage('Plan my 2-day Davao trip starting next week');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final tripMsg = repo.chatMessages.last;
      final trip = tripMsg.attachedTrip;
      expect(trip, isNotNull);
      expect(trip!.startDate, DateTime(targetStart.year, targetStart.month, targetStart.day));
      expect(trip.preferredTravelMode, 'driving');
      expect(trip.routeDurationMinutes, 62);
      expect(trip.days[0].stops.first.travelFromPrevMinutes, 14);
      expect(trip.days[1].stops.first.travelFromPrevMinutes, 48);
      expect(trip.days[1].transportDuration, contains('48 min'));
      expect(trip.avgTemp, contains('30'));
      expect(trip.days[0].tempCelsius, 28);
      expect(trip.days[1].tempCelsius, 25);
      expect(
        requestedPaths.any((p) => p.contains('/weather/forecast') && p.contains('days=16')),
        isTrue,
      );
    },
  );

  testWidgets('TripSummaryCard and TripDetailScreen display consistent route time & guest weather', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    final futureStart = DateTime(now.year, now.month, now.day).add(const Duration(days: 8));
    final futureIso =
        '${futureStart.year.toString().padLeft(4, '0')}-${futureStart.month.toString().padLeft(2, '0')}-${futureStart.day.toString().padLeft(2, '0')}';

    final client = MockClient((request) async {
      final path = request.url.path.replaceFirst('/api/v1', '');
      if (path == '/weather/current') {
        return http.Response(
          jsonEncode({
            'provider': 'open-meteo',
            'temp_c': 29.0,
            'condition': {'code': 800, 'main': 'Clear', 'description': 'clear sky'},
          }),
          200,
        );
      }
      if (path == '/weather/forecast') {
        return http.Response(
          jsonEncode({
            'provider': 'open-meteo',
            'current': {
              'temp_c': 29.0,
              'condition': {'code': 800, 'main': 'Clear', 'description': 'clear sky'},
            },
            'days': [
              {
                'date': futureIso,
                'temp_avg_c': 27.0,
                'temp_min_c': 23.0,
                'temp_max_c': 30.0,
                'rain_chance_percent': 15,
                'condition': {'code': 800, 'main': 'Clear', 'description': 'clear sky'},
              },
            ],
          }),
          200,
        );
      }
      if (path == '/routes/plan/guest') {
        return http.Response(
          jsonEncode({
            'route_provider': 'osrm',
            'is_estimated': false,
            'total_distance_km': 28.0,
            'total_duration_minutes': 48,
            'legs': [
              {
                'from_destination_id': 1,
                'to_destination_id': 2,
                'from_name': 'Stop 1',
                'to_name': 'Stop 2',
                'distance_km': 28.0,
                'duration_minutes': 48,
                'is_estimated': false,
              },
            ],
            'segments': [],
            'warnings': [],
            'sea_crossings': [],
          }),
          200,
        );
      }
      return http.Response('[]', 200);
    });

    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(
        baseUrlOverride: 'https://lakbay.test/api/v1',
        client: client,
      ),
      locationService: LocationService(
        customFetcher: () async =>
            const LocationResult(granted: false, statusMessage: 'Declined'),
      ),
    );
    await tester.runAsync(() => repo.initialize());

    const baseTrip = ItineraryTrip(
      id: 't1',
      title: 'Davao Highlight Loop',
      destination: 'Davao City',
      daysCount: 2,
      centerLat: 7.07,
      centerLng: 125.61,
      heroAsset: '',
      vibeTag: 'Nature',
      overviewText: 'Grounded test trip.',
      bestMonths: 'Dec-May',
      avgTemp: '29°C • Clear',
      wmoWeatherCode: 0,
      routeDurationMinutes: 48,
      routeDistanceKm: 28.0,
      preferredTravelMode: 'driving',
      backendDestinationIds: [1, 2],
      flights: [],
      hotels: [],
      expertName: 'Lakbay+',
      expertTip: '',
      days: [
        ItineraryDay(
          dayNumber: 1,
          cityTitle: 'Day 1',
          summary: 'First stop',
          lat: 7.07,
          lng: 125.61,
          stops: [
            ItineraryStop(
              time: '09:00',
              title: 'Stop 1',
              description: 'Park',
              category: 'park',
              costEstimateUsd: 0,
              lat: 7.07,
              lng: 125.61,
              destinationId: 1,
            ),
          ],
        ),
        ItineraryDay(
          dayNumber: 2,
          cityTitle: 'Day 2',
          summary: 'Second stop',
          lat: 7.03,
          lng: 125.44,
          transportFromPrevious: TransportMode.car,
          transportDuration: '48 min',
          stops: [
            ItineraryStop(
              time: '09:30',
              title: 'Stop 2',
              description: 'Mountain park',
              category: 'nature park',
              costEstimateUsd: 10,
              lat: 7.03,
              lng: 125.44,
              destinationId: 2,
              travelFromPrevMinutes: 48,
            ),
          ],
        ),
      ],
    );

    final datedTrip = baseTrip.copyWith(startDate: futureStart);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripSummaryCard(
            trip: datedTrip,
            estimateLabel: 'Est. ₱650 • Daily Route',
            onOpen: () {},
            onViewMap: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('48 min travel'), findsOneWidget);
    expect(find.text('29°C • Clear'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: TripDetailScreen(trip: datedTrip, repo: repo),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Top KPI strip immediately displays '29°C • Clear' without a sign-in wall.
    expect(find.textContaining('29°C'), findsWidgets);
    expect(find.textContaining('Sign in to view live Davao Region weather'), findsNothing);

    // Switch to Overview tab cleanly before scrolling and confirm forecast renders.
    await tester.tap(find.text('Overview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Sign in to view live Davao Region weather'), findsNothing);

    // Switch to Day-by-day and scroll to Day 2 so the inter-day transfer chip ('48 min') renders.
    await tester.tap(find.text('Day by day'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.scrollUntilVisible(
      find.textContaining('48 min'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('48 min'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
