import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/timeline_models.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/explore_screen.dart';
import 'package:lakbay_travel/screens/friends_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/notification_routing.dart';
import 'package:lakbay_travel/services/push_notification_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/theme/lakbay_theme.dart';
import 'package:lakbay_travel/widgets/notifications_sheet.dart';
import 'package:lakbay_travel/widgets/planner/trip_preflight_sheet.dart';
import 'package:lakbay_travel/widgets/social/traveler_profile_sheet.dart';
import 'package:lakbay_travel/widgets/timeline_widgets.dart';
import 'package:lakbay_travel/widgets/trip_management_sheets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Typography & Flagship Theme', () {
    test('App and LakbayTheme consistently bind FigGrotesk typography', () {
      final theme = LakbayTheme.lightTheme;
      expect(theme.textTheme.bodyMedium?.fontFamily, 'FigGrotesk');
      expect(theme.textTheme.headlineMedium?.fontFamily, 'FigGrotesk');
      expect(theme.textTheme.titleLarge?.fontFamily, 'FigGrotesk');
    });
  });

  group('Pre-generation Preflight & Spine Timeline', () {
    testWidgets('TripPreflightSheet resolves choices cleanly into TravelRepository', (tester) async {
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/destinations') {
          return http.Response(
            jsonEncode([
              {
                'destination_id': 15,
                'name': 'Bemwa Farm',
                'location': 'Buda, Marilog',
                'district': 'Marilog',
                'category': 'nature',
                'latitude': 7.45,
                'longitude': 125.25,
                'status': 'active',
              },
            ]),
            200,
          );
        }
        if (request.url.path == '/api/v1/ai/chat') {
          return http.Response(
            jsonEncode({
              'ai_generation_run_id': 42,
              'chat_response': 'Got it! Ready to confirm details for Bemwa Farm.',
              'model_id': 'llama-test',
              'results': const [],
              'retrieved_context': const [],
              'planning': {
                'input_revision': 1,
                'intent': 'plan_trip',
                'missing_details': const ['travel_start_date'],
                'optional_details': const [],
                'suggested_replies': const [],
                'recommendations': const [],
                'preview': {
                  'state': {
                    'destination_ids': [15],
                    'day_count': 2,
                    'traveler_count': 2,
                    'total_budget': '4500',
                    'budget_scope': 'whole_trip',
                  },
                  'destinations': [
                    {
                      'destination_id': 15,
                      'name': 'Bemwa Farm',
                      'district': 'Marilog',
                    },
                  ],
                },
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode(const []), 200);
      });
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'authSession': {
            'accessToken': 'tok_pre',
            'refreshToken': 'ref_pre',
            'userId': 1,
            'email': 'alex@lakbay.ph',
            'fullName': 'Alex Cruz',
          },
        }),
      });
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(
          baseUrlOverride: 'https://api.lakbay.test/api/v1',
          client: client,
        ),
      );
      await tester.runAsync(() async {
        await repo.initialize();
        await repo.sendChatMessage('2 days at Bemwa Farm for 2 people budget 4500');
      });
      expect(repo.hasCorePlanningSlots, isTrue);
      expect(repo.needsTripPreflight, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showTripPreflightSheet(context, repo: repo),
                child: const Text('Open Preflight'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Preflight'));
      await tester.pumpAndSettle();

      expect(find.text('Confirm Your Plan Details'), findsOneWidget);
      await tester.ensureVisible(find.text('Relaxed pace'));
      await tester.tap(find.text('Relaxed pace'));
      await tester.pumpAndSettle();
      // The route and travel choices are below the date and pace choices: scroll to them.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preflight-oneway')),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const ValueKey('preflight-oneway')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preflight-mode-transit')),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const ValueKey('preflight-mode-transit')));
      await tester.pumpAndSettle();

      final confirmBtn = find.byKey(const ValueKey('preflight-confirm-btn'));
      await tester.ensureVisible(confirmBtn);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      final state = repo.planningStateView;
      expect(state['return_to_origin'], isFalse);
      expect((state['route_preferences'] as Map)['travel_mode'], 'public_transport');
      expect(state['pace'], 'relaxed');
      expect(state['cost_allowances'], isA<List>());
      expect(repo.needsTripPreflight, isFalse);
    });

    testWidgets('Spine TimelineScreen aligns weather banner and consolidates unconfirmed details', (tester) async {
      const sampleTrip = ItineraryTrip(
        id: 't_1',
        title: 'Davao Highland Loop',
        destination: 'Buda',
        daysCount: 1,
        centerLat: 7.45,
        centerLng: 125.25,
        heroAsset: 'assets/home_backdrops/09-marilog-bemwa.jpg',
        vibeTag: 'Highlands',
        overviewText: 'Crisp mountain loop.',
        bestMonths: 'Dec - May',
        avgTemp: '23C',
        avgTempC: 23,
        weatherCondition: 'Rain',
        wmoWeatherCode: 61,
        expertName: 'Lakbay+ AI',
        expertTip: 'Bring a light jacket.',
        days: [
          ItineraryDay(
            dayNumber: 1,
            cityTitle: 'Day 1 · Highlands',
            summary: 'Cool ridge stops',
            lat: 7.45,
            lng: 125.25,
            tempCelsius: 19,
            wmoWeatherCode: 61,
            stops: [],
          ),
        ],
        flights: [],
        hotels: [],
      );
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'savedTrips': [sampleTrip.toJson()],
        }),
      });
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      );
      await tester.runAsync(() => repo.initialize());

      final timeline = TimelineData.fromJson({
        'days': [
          {
            'day': 1,
            'date': '2026-12-13',
            'items': [
              {
                'kind': 'depart',
                'label': 'Leave New Visayas, Panabo, Davao del Norte, Philippines',
                'starts_at': '08:00',
                'ends_at': '08:00',
                'duration_minutes': 0,
                'time_basis': 'calculated',
                'duration_basis': 'calculated',
                'costs': [],
                'notes': [],
              },
              {
                'kind': 'visit',
                'label': 'Bemwa Farm',
                'starts_at': '09:52',
                'ends_at': '12:07',
                'duration_minutes': 135,
                'time_basis': 'opening_hours',
                'duration_basis': 'recorded',
                'destination_id': 15,
                'costs': [
                  {
                    'category': 'entrance',
                    'amount': '50.00',
                    'basis': 'catalog_fee',
                  }
                ],
                'notes': [],
              },
            ],
          }
        ],
        'conflicts': [],
        'checks': [
          {
            'id': 'travel_times',
            'status': 'cannot_verify',
            'message': '2 travel leg(s) are estimated from straight-line distance, not a route.',
            'destination_ids': [],
          },
          {
            'id': 'opening_hours',
            'status': 'passed',
            'message': 'Every visit fits its recorded opening hours.',
            'destination_ids': [15],
          },
        ],
        'budget': {
          'status': 'unknown',
          'known_total': 50,
          'daily': [],
          'missing': [],
        },
        'feasible': true,
        'unverified': [
          '2 travel leg(s) are estimated from straight-line distance, not a route.',
        ],
        'assumptions': ['Lunch at 12:00 is a planning default.'],
        'pins': [],
      });

      await tester.pumpWidget(
        MaterialApp(
          home: TimelineScreen(
            timeline: timeline,
            trip: sampleTrip,
            repo: repo,
            onOpenTrip: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unified forecast banner reflects Day 1 forecast rather than conflicting 23°C.
      expect(find.byKey(const ValueKey('timeline-weather-banner')), findsOneWidget);
      expect(find.textContaining('19°C'), findsWidgets);
      expect(find.textContaining('23°C'), findsNothing);

      // No duplicate top Unverified details card; consolidated cleanly into Checks.
      expect(find.byKey(const ValueKey('timeline-unverified-card')), findsNothing);
      expect(find.byKey(const ValueKey('timeline-checks')), findsOneWidget);
      expect(find.textContaining('Unconfirmed details (1)'), findsOneWidget);

      // Concise node label + single collapsed Planning defaults accordion.
      expect(find.textContaining('Leave New Visayas'), findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('timeline-defaults-accordion')), findsOneWidget);
      expect(find.textContaining('Lunch at 12:00'), findsNothing);

      // Scroll down & expand Planning defaults accordion.
      await tester.ensureVisible(
        find.byKey(const ValueKey('timeline-defaults-accordion')),
      );
      await tester.tap(
        find.byKey(const ValueKey('timeline-defaults-accordion')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Lunch at 12:00'), findsOneWidget);
    });
  });

  group('Discover Map Fullscreen Button', () {
    testWidgets('Tapping discover-map-fullscreen-btn expands map and hides header + nav bar', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'authSession': {
            'accessToken': 'tok_fs',
            'refreshToken': 'ref_fs',
            'userId': 1,
            'email': 'u@lakbay.ph',
            'fullName': 'Alex Cruz',
          },
        }),
      });
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      );
      await tester.runAsync(() => repo.initialize());
      repo.setActiveNavIndex(1); // Discover tab

      await tester.pumpWidget(
        MaterialApp(home: ExploreScreen(repo: repo)),
      );
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey('view-toggle-map')));
      await tester.pump(const Duration(milliseconds: 500));

      final fsBtn = find.byKey(const ValueKey('discover-map-fullscreen-btn'));
      expect(fsBtn, findsOneWidget);
      expect(find.byKey(const ValueKey('discover-map-search-field')), findsOneWidget);
      expect(find.byKey(const ValueKey('discover-map-list-toggle')), findsOneWidget);
      expect(find.text('Discover'), findsNothing); // Collapsed 2-row header in mobile map mode
      expect(repo.discoverMapFullScreen, isFalse);

      await tester.tap(fsBtn);
      await tester.pump(const Duration(milliseconds: 400));

      expect(repo.discoverMapFullScreen, isTrue);
      expect(find.byKey(const ValueKey('discover-map-search-field')), findsNothing);
      expect(find.byKey(const ValueKey('discover-map-list-toggle')), findsNothing);

      await tester.tap(fsBtn);
      await tester.pump(const Duration(milliseconds: 400));
      expect(repo.discoverMapFullScreen, isFalse);
      expect(find.byKey(const ValueKey('discover-map-search-field')), findsOneWidget);
      expect(find.byKey(const ValueKey('discover-map-list-toggle')), findsOneWidget);
    });
  });

  group('Facebook-Style Friends, Public Profile, Notifications & Collab Quick-Invite', () {
    testWidgets('FriendsScreen, TravelerPublicProfileSheet, NotificationsSheet & Quick-invite work end to end', (tester) async {
      final friendsList = <Map<String, dynamic>>[
        {
          'friendship_id': 11,
          'user_id': 202,
          'full_name': 'Bea Santos',
          'username': 'beasantos',
          'avatar_url': null,
          'cover_url': null,
          'headline': 'Reef explorer',
          'location': 'Samal Island',
          'mutual_friends_count': 2,
          'shared_trips_count': 1,
        },
      ];
      final incomingRequests = <Map<String, dynamic>>[
        {
          'friendship_id': 21,
          'direction': 'incoming',
          'other_user': {
            'user_id': 203,
            'full_name': 'Carlo Mendoza',
            'username': 'carlo_m',
            'avatar_url': null,
            'cover_url': null,
            'headline': 'Mountain biker',
            'location': 'Buda',
          },
          'mutual_friends_count': 1,
          'created_at': DateTime.now().toIso8601String(),
        },
      ];
      final notifications = <Map<String, dynamic>>[
        {
          'notification_id': 501,
          'actor_user_id': 203,
          'actor_full_name': 'Carlo Mendoza',
          'trip_id': null,
          'trip_title': null,
          'event_type': 'friend_request',
          'title': 'New friend request',
          'message': 'Carlo Mendoza sent you a friend request.',
          'entity_type': 'friendship',
          'entity_id': 21,
          'metadata': {'friendship_id': 21},
          'is_read': false,
          'created_at': DateTime.now().toIso8601String(),
        },
      ];
      String? invitedUsername;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/friends') {
          return http.Response(jsonEncode(friendsList), 200);
        }
        if (path == '/api/v1/friends/requests' && request.method == 'GET') {
          final dir = request.url.queryParameters['direction'];
          return http.Response(
            jsonEncode(dir == 'outgoing' ? const [] : incomingRequests),
            200,
          );
        }
        if (path == '/api/v1/friends/search') {
          return http.Response(
            jsonEncode([
              {
                'user_id': 204,
                'username': 'dina_davao',
                'full_name': 'Dina Reyes',
                'avatar_url': null,
                'headline': 'Foodie',
                'location': 'Davao City',
                'friendship_status': 'none',
                'friendship_id': null,
                'mutual_friends_count': 0,
              },
            ]),
            200,
          );
        }
        if (path == '/api/v1/friends/requests/21/accept' &&
            request.method == 'POST') {
          final accepted = {
            'friendship_id': 21,
            'user_id': 203,
            'full_name': 'Carlo Mendoza',
            'username': 'carlo_m',
            'avatar_url': null,
            'cover_url': null,
            'headline': 'Mountain biker',
            'location': 'Buda',
            'mutual_friends_count': 1,
            'shared_trips_count': 0,
          };
          incomingRequests.clear();
          friendsList.add(accepted);
          return http.Response(jsonEncode(accepted), 200);
        }
        if (path == '/api/v1/users/204/profile') {
          return http.Response(
            jsonEncode({
              'user_id': 204,
              'full_name': 'Dina Reyes',
              'username': 'dina_davao',
              'avatar_url': null,
              'cover_url': null,
              'headline': 'Foodie',
              'location': 'Davao City',
              'friendship_status': 'none',
              'friendship_id': null,
              'friends_count': 14,
              'mutual_friends_count': 3,
              'shared_trips_count': 0,
            }),
            200,
          );
        }
        if (path == '/api/v1/friends/204/mutual') {
          return http.Response(jsonEncode(const []), 200);
        }
        if (path == '/api/v1/friends/requests' && request.method == 'POST') {
          return http.Response(
            jsonEncode({
              'friendship_id': 99,
              'direction': 'outgoing',
              'other_user': {
                'user_id': 204,
                'full_name': 'Dina Reyes',
                'username': 'dina_davao',
                'avatar_url': null,
                'cover_url': null,
              },
              'mutual_friends_count': 0,
              'created_at': DateTime.now().toIso8601String(),
            }),
            201,
          );
        }
        if (path == '/api/v1/notifications') {
          return http.Response(jsonEncode(notifications), 200);
        }
        if (path == '/api/v1/notifications/unread-count') {
          return http.Response(jsonEncode({'unread_count': 1}), 200);
        }
        if (path == '/api/v1/trips/invitations') {
          return http.Response(jsonEncode(const []), 200);
        }
        if (path == '/api/v1/trips/101/members' && request.method == 'GET') {
          return http.Response(
            jsonEncode([
              {
                'trip_member_id': 1,
                'trip_id': 101,
                'user_id': 1,
                'full_name': 'Alex Cruz',
                'username': 'alexc',
                'email': 'alex@lakbay.ph',
                'role': 'owner',
                'status': 'active',
              }
            ]),
            200,
          );
        }
        if (path == '/api/v1/trips/101/members' && request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          invitedUsername = body['username']?.toString();
          return http.Response(
            jsonEncode({
              'trip_member_id': 2,
              'trip_id': 101,
              'user_id': 202,
              'full_name': 'Bea Santos',
              'username': invitedUsername ?? 'beasantos',
              'email': '',
              'role': 'member',
              'status': 'invited',
            }),
            201,
          );
        }
        if (path == '/api/v1/trips/101/tasks') {
          return http.Response(jsonEncode(const []), 200);
        }
        if (path == '/api/v1/users/me') {
          return http.Response(
            jsonEncode({'user_id': 1, 'username': 'alexc'}),
            200,
          );
        }
        return http.Response(jsonEncode(const []), 200);
      });

      const sharedTrip = ItineraryTrip(
        id: 'cloud_101',
        backendTripId: 101,
        title: 'Samal Friends Getaway',
        destination: 'Samal Island',
        daysCount: 2,
        centerLat: 7.05,
        centerLng: 125.71,
        heroAsset: 'assets/home_backdrops/01-samal-island.jpg',
        vibeTag: 'Beaches',
        overviewText: 'Weekend with friends.',
        bestMonths: 'Dec - May',
        avgTemp: '29C',
        expertName: 'Lakbay+ AI',
        expertTip: 'Bring reefs shoes.',
        days: [],
        flights: [],
        hotels: [],
      );

      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'savedTrips': [sharedTrip.toJson()],
          'authSession': {
            'accessToken': 'tok_social',
            'refreshToken': 'ref_social',
            'userId': 1,
            'email': 'alex@lakbay.ph',
            'fullName': 'Alex Cruz',
          },
        }),
      });
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(
          baseUrlOverride: 'https://api.lakbay.test/api/v1',
          client: client,
        ),
      );
      await tester.runAsync(() => repo.initialize());

      // 1. NotificationsSheet shows Friends chip & inline friend request Accept CTA.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showNotificationsSheet(context, repo),
                child: const Text('Open Bell'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Bell'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('notif-filter-friends')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('notif-filter-ai')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('notif-friend-accept-21')),
        findsOneWidget,
      );
      Navigator.of(
        tester.element(find.byKey(const ValueKey('notif-filter-friends'))),
      ).pop();
      await tester.pumpAndSettle();

      // 2. FriendsScreen switches to Requests & accepts incoming request.
      await tester.pumpWidget(
        MaterialApp(home: FriendsScreen(repo: repo, initialTab: 1)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('friend-accept-21')));
      await tester.pumpAndSettle();
      expect(repo.friends.any((f) => f.userId == 203), isTrue);

      // 3. TravelerPublicProfileSheet sends friend request & updates button state.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TravelerPublicProfileSheet(repo: repo, userId: 204),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dina Reyes'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('profile-add-friend-btn')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('profile-add-friend-btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('profile-cancel-request-btn')),
        findsOneWidget,
      );

      // 4. _TripCollaborationSheet shows Quick-invite friends strip and invites Bea.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showTripCollaborationSheet(
                  context,
                  repo: repo,
                  trip: sharedTrip,
                ),
                child: const Text('Collab'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Collab'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('collab-quick-invite-friends')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('quick-invite-202')));
      await tester.pumpAndSettle();
      expect(invitedUsername, 'beasantos');
    });
  });

  group('Background AI Completion Notifications & Run Recovery', () {
    test('PushOpenRequest & resolveNotificationTarget handle friends and AI runs', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      );

      final aiReq = PushOpenRequest.fromPushData({
        'event_type': 'ai_itinerary_ready',
        'entity_type': 'ai_run',
        'entity_id': '77',
        'notification_id': '900',
      });
      expect(aiReq, isNotNull);
      expect(aiReq!.entityType, 'ai_run');
      expect(aiReq.entityId, 77);

      final aiTarget = await resolveNotificationTarget(
        repo,
        eventType: aiReq.eventType,
        tripId: aiReq.tripId,
        entityType: aiReq.entityType,
        entityId: aiReq.entityId,
      );
      expect(aiTarget?.openAiChat, isTrue);
      expect(aiTarget?.aiRunId, 77);

      final friendTarget = await resolveNotificationTarget(
        repo,
        eventType: 'friend_request',
        tripId: null,
        actorUserId: 305,
      );
      expect(friendTarget?.openFriends, isTrue);
      expect(friendTarget?.profileUserId, 305);
    });

    test('sendChatMessage triggers local notification when away & recoverCompletedAiRuns hydrates closed-app results without duplicates', () async {
      final shownLocals = <({String title, String body, Map<String, dynamic> data})>[];
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/ai/chat') {
          return http.Response(
            jsonEncode({
              'ai_generation_run_id': 55,
              'chat_response': 'Samal beaches look great for 2 days.',
              'model_id': 'llama-test',
              'results': const [],
              'retrieved_context': const [],
              'planning': {
                'input_revision': 1,
                'intent': 'question',
                'missing_details': const [],
                'optional_details': const [],
                'suggested_replies': const [],
                'recommendations': const [],
              },
            }),
            200,
          );
        }
        if (path == '/api/v1/ai/runs/77') {
          return http.Response(
            jsonEncode({
              'ai_generation_run_id': 77,
              'request_purpose': 'chat',
              'status': 'succeeded',
              'result_payload': {
                'ai_generation_run_id': 77,
                'chat_response': 'Recovered from closed app run 77.',
                'model_id': 'llama-test',
                'results': const [],
                'retrieved_context': const [],
                'planning': null,
              },
              'created_at': DateTime.now().toIso8601String(),
              'updated_at': DateTime.now().toIso8601String(),
            }),
            200,
          );
        }
        if (path == '/api/v1/ai/runs/recent-ready') {
          return http.Response(
            jsonEncode([
              {
                'ai_generation_run_id': 78,
                'request_purpose': 'chat',
                'status': 'succeeded',
                'result_payload': {
                  'ai_generation_run_id': 78,
                  'chat_response': 'Recent ready run 78.',
                  'model_id': 'llama-test',
                  'results': const [],
                  'retrieved_context': const [],
                  'planning': null,
                },
                'created_at': DateTime.now().toIso8601String(),
                'updated_at': DateTime.now().toIso8601String(),
              },
            ]),
            200,
          );
        }
        if (path == '/api/v1/notifications') {
          return http.Response(
            jsonEncode([
              {
                'notification_id': 888,
                'event_type': 'ai_chat_ready',
                'title': 'Lakbay AI finished replying',
                'message': 'Recent ready run 78.',
                'entity_type': 'ai_run',
                'entity_id': 78,
                'metadata': {'ai_generation_run_id': 78},
                'is_read': false,
                'created_at': DateTime.now().toIso8601String(),
              },
            ]),
            200,
          );
        }
        if (path == '/api/v1/notifications/unread-count') {
          return http.Response(jsonEncode({'unread_count': 1}), 200);
        }
        return http.Response(jsonEncode(const []), 200);
      });

      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'authSession': {
            'accessToken': 'tok_ai',
            'refreshToken': 'ref_ai',
            'userId': 1,
            'email': 'alex@lakbay.ph',
            'fullName': 'Alex Cruz',
          },
        }),
      });
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(
          baseUrlOverride: 'https://api.lakbay.test/api/v1',
          client: client,
        ),
        pushService: PushNotificationService(
          localNotifier: ({
            required int id,
            required String title,
            required String body,
            required Map<String, dynamic> data,
          }) async {
            shownLocals.add((title: title, body: body, data: data));
          },
        ),
      );
      await repo.initialize();

      // Resume / shell mount recovers unread run 78 automatically once!
      expect(await repo.recoverCompletedAiRuns(), 1);
      expect(
        repo.chatMessages.any((m) => m.text.contains('Recent ready run 78.')),
        isTrue,
      );
      expect(await repo.recoverCompletedAiRuns(), 0);

      // User backgrounds app while chat request runs.
      repo.setAppForegroundState(false);
      await repo.sendChatMessage('What beaches on Samal?');
      expect(shownLocals, hasLength(1));
      expect(shownLocals.first.title, 'Lakbay AI finished replying');
      expect(shownLocals.first.data['entity_id'], '55');

      // Direct run hydration from notification tap.
      final firstHydrate = await repo.hydrateAiRunById(77);
      expect(firstHydrate, isTrue);
      expect(
        repo.chatMessages.any((m) => m.text.contains('Recovered from closed app run 77.')),
        isTrue,
      );
      // Idempotent guard: second hydration does not duplicate.
      expect(await repo.hydrateAiRunById(77), isFalse);
    });
  });
}
