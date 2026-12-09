// Every tappable control on the main screens is at least 48 x 48 logical pixels, so a
// thumb can hit it. Android's own guideline does the measuring.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/timeline_models.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/auth_screen.dart';
import 'package:lakbay_travel/screens/explore_screen.dart';
import 'package:lakbay_travel/screens/friends_screen.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/screens/memories_screen.dart';
import 'package:lakbay_travel/screens/my_trips_screen.dart';
import 'package:lakbay_travel/screens/onboarding_screen.dart';
import 'package:lakbay_travel/screens/password_reset_screen.dart';
import 'package:lakbay_travel/screens/profile_screen.dart';
import 'package:lakbay_travel/screens/settings_screen.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/screens/trip_route_map_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/destination_memories_gallery.dart';
import 'package:lakbay_travel/widgets/explore/destination_overview_sheet.dart';
import 'package:lakbay_travel/widgets/map/map_layers_sheet.dart';
import 'package:lakbay_travel/widgets/notifications_sheet.dart';
import 'package:lakbay_travel/widgets/origin_picker_sheet.dart';
import 'package:lakbay_travel/widgets/permissions/permission_prompt_modal.dart';
import 'package:lakbay_travel/widgets/planner/ai_option_comparison_sheet.dart';
import 'package:lakbay_travel/widgets/planner/ai_refine_diff_sheet.dart';
import 'package:lakbay_travel/widgets/planner/catalog_stop_picker_sheet.dart';
import 'package:lakbay_travel/widgets/planner/stop_editor_sheet.dart';
import 'package:lakbay_travel/widgets/planner/trip_timeline_drawer.dart';
import 'package:lakbay_travel/widgets/planner/trip_preflight_sheet.dart';
import 'package:lakbay_travel/widgets/social/traveler_profile_sheet.dart';
import 'package:lakbay_travel/widgets/timeline_widgets.dart';
import 'package:lakbay_travel/widgets/trip/trip_hero_actions.dart';
import 'package:lakbay_travel/widgets/trip_management_sheets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'e2e/e2e_harness.dart' show buildDavaoTimelineData, buildFiveDayDavaoSamalTrip;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// [width] is wider than a phone for screens whose long labels overflow in the
  /// test font, which is wider than the real one. Sizes are measured the same way.
  /// With [api], the traveler is signed in with one synced trip and every GET of a
  /// path in [api] answers with its value, so screens that are empty when signed out
  /// have rows to check. [state] adds saved app state, such as a chat to reopen.
  /// [location] stands in for the phone's location permission.
  Future<void> expectBigEnough(
    WidgetTester tester,
    Widget Function(TravelRepository repo) build, {
    double width = 360,
    Future<void> Function(WidgetTester tester, TravelRepository repo)? beforeCheck,
    bool Function(String reason)? ignoring,
    int atLeast = 1,
    Map<String, Object>? api,
    Map<String, Object>? state,
    LocationService? location,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    final TravelRepository repo;
    if (api == null && state == null) {
      repo = TravelRepository(locationService: location);
    } else {
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          if (api != null) ...{
            'savedTrips': [buildFiveDayDavaoSamalTrip(backendTripId: 77).toJson()],
            'authSession': {
              'accessToken': 'tok',
              'refreshToken': 'ref',
              'userId': 1,
              'email': 'ana@lakbay.test',
              'fullName': 'Ana Reyes',
            },
          },
          ...?state,
        }),
      });
      final client = MockClient((request) async {
        final body = request.method == 'GET' ? (api ?? const {})[request.url.path.replaceFirst('/api/v1', '')] : null;
        return http.Response(jsonEncode(body ?? const []), 200);
      });
      repo = TravelRepository(
        locationService: location,
        apiCatalog: LakbayApiCatalogService(
          baseUrlOverride: api == null ? '' : 'https://api.lakbay.test/api/v1',
          client: client,
        ),
      );
      await tester.runAsync(() => repo.initialize());
    }
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(home: build(repo)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await beforeCheck?.call(tester, repo);
    // A sheet or route is left out of the accessibility tree while it animates in, so
    // let it settle before measuring, or the check sees nothing.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Every control a finger can reach is one a screen reader can name, and the check
    // measured what it set out to (a check that finds nothing would always pass).
    var tappable = 0;
    final unnamed = <String>[];
    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.hasAction(SemanticsAction.tap) && !node.isInvisible) {
        tappable++;
        if (data.label.trim().isEmpty && data.tooltip.trim().isEmpty && data.value.trim().isEmpty) {
          unnamed.add('unnamed control at ${node.rect}');
        }
      }
      // A merged node is read out as one; its parts are not separate stops.
      if (node.mergeAllDescendantsIntoThisNode) return;
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
    expect(tappable, greaterThanOrEqualTo(atLeast), reason: 'the check measured too little');

    final result = await androidTapTargetGuideline.evaluate(tester);
    final problems = (result.reason ?? '')
        .split('\n')
        .where((l) => l.contains('expected tap target size'))
        .where((l) => ignoring == null || !ignoring(l))
        .toList()
      ..addAll(unnamed);
    handle.dispose();
    expect(problems, isEmpty, reason: problems.join('\n'));
  }

  testWidgets('home chat landing', (t) => expectBigEnough(t, (r) => HomeChatScreen(repo: r)));
  testWidgets('a chat with places, reply chips and a planned trip', (t) {
    return expectBigEnough(t, (r) => HomeChatScreen(repo: r), state: _chat(), atLeast: 10);
  });
  testWidgets('discover', (t) => expectBigEnough(t, (r) => ExploreScreen(repo: r)));
  testWidgets('discover map controls', (t) {
    return expectBigEnough(
      t,
      (r) => ExploreScreen(repo: r),
      // No exemption for chips: the map's filter strip is 48 px tall so they keep
      // their full tap target.
      atLeast: 10,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('view-toggle-map')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });
  testWidgets('friends', (t) => expectBigEnough(t, (r) => FriendsScreen(repo: r)));
  testWidgets('friends with a friend', (t) {
    return expectBigEnough(t, (r) => FriendsScreen(repo: r), api: _social, atLeast: 6);
  });
  testWidgets('friend requests', (t) {
    return expectBigEnough(t, (r) => FriendsScreen(repo: r, initialTab: 1), api: _social, atLeast: 6);
  });
  testWidgets('profile', (t) => expectBigEnough(t, (r) => ProfileScreen(repo: r)));
  testWidgets('memories', (t) => expectBigEnough(t, (r) => MemoriesScreen(repo: r)));
  testWidgets('memories with a photo', (t) {
    return expectBigEnough(t, (r) => MemoriesScreen(repo: r), api: _social, atLeast: 4);
  });
  testWidgets('onboarding', (t) => expectBigEnough(t, (r) => OnboardingScreen(repo: r)));
  testWidgets('password reset', (t) => expectBigEnough(t, (r) => PasswordResetScreen(api: r.apiCatalog)));
  testWidgets('settings', (t) => expectBigEnough(t, (r) => SettingsScreen(repo: r, showDiagnosticsOverride: false), width: 700));
  testWidgets('sign in', (t) => expectBigEnough(t, (r) => AuthScreen(repo: r, initialRegisterMode: false), width: 600));
  testWidgets('create account', (t) => expectBigEnough(t, (r) => AuthScreen(repo: r), width: 600));

  testWidgets('my trips with a trip', (t) {
    return expectBigEnough(t, (r) => MyTripsScreen(repo: r), beforeCheck: (tester, repo) async {
      repo.saveTripToMyTrips(
        repo.generateCustomTrip(destination: 'Eden Nature Park', daysCount: 1, vibe: 'Nature'),
      );
      await tester.pump(const Duration(milliseconds: 300));
    });
  });

  testWidgets('trip detail and its day-by-day tab', (t) {
    // A trip with days and stops, so the tab has its day headers and cards to measure.
    return expectBigEnough(
      t,
      (r) => TripDetailScreen(trip: buildFiveDayDavaoSamalTrip(backendTripId: null), repo: r),
      beforeCheck: (tester, repo) async {
        // The tab bar sits below the cover photo, so scroll to it first or the tap misses.
        await tester.ensureVisible(find.text('Day by day'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Day by day'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.text('Add stop'), findsWidgets);
      },
    );
  });

  testWidgets('an opened stop card on the day-by-day tab', (t) {
    // Pin, Edit and Remove only appear once a stop's details are open.
    return expectBigEnough(
      t,
      (r) => TripDetailScreen(trip: buildFiveDayDavaoSamalTrip(backendTripId: null), repo: r),
      beforeCheck: (tester, repo) async {
        await tester.ensureVisible(find.text('Day by day'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Day by day'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        tester
            .widget<IconButton>(
              find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Show details').first,
            )
            .onPressed!();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.ensureVisible(find.byTooltip('Edit stop').first);
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  testWidgets('route map controls', (t) {
    // The numbered stop badges are pins drawn on the map itself, not controls.
    return expectBigEnough(
      t,
      (r) => TripRouteMapScreen(
        trip: r.generateCustomTrip(destination: 'Eden Nature Park', daysCount: 2, vibe: 'Nature'),
        repo: r,
      ),
      ignoring: (reason) => RegExp(r'label: "D\d').hasMatch(reason),
    );
  });

  testWidgets('budget and PDF sheet', (t) {
    return expectBigEnough(
      t,
      (r) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => showTripBudgetAndPdfSheet(
                context,
                repo: r,
                trip: r.generateCustomTrip(destination: 'Eden Nature Park', daysCount: 2, vibe: 'Nature'),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      atLeast: 8,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });

  /// Opens the sheet [open] shows from a button, then checks it. [api] signs the
  /// traveler in, as for [expectBigEnough].
  Future<void> expectSheetBigEnough(
    WidgetTester tester,
    Future<void> Function(BuildContext context, TravelRepository repo) open, {
    required int atLeast,
    Future<void> Function(WidgetTester tester)? then,
    Map<String, Object>? api,
  }) {
    return expectBigEnough(
      tester,
      (r) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => open(context, r),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      atLeast: atLeast,
      // Initialized, so the bundled places are there to pick from.
      state: const {},
      api: api,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pump(const Duration(milliseconds: 500));
        await then?.call(tester);
      },
    );
  }

  testWidgets('stop editor', (t) {
    return expectSheetBigEnough(
      t,
      (context, _) => StopEditorSheet.show(
        context,
        stop: buildFiveDayDavaoSamalTrip(backendTripId: null).days.first.stops.first,
        currentDayIndex: 0,
        totalDays: 3,
        onMoveToDay: (_, _) {},
      ),
      atLeast: 15,
    );
  });
  testWidgets('catalog place picker', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => CatalogStopPickerSheet.show(
        context,
        catalog: repo.allTrips.take(5).toList(),
        dayNumber: 1,
        defaultLat: 7.07,
        defaultLng: 125.61,
        startTime: '09:00 AM',
      ),
      atLeast: 10,
    );
  });
  testWidgets('custom pin form', (t) {
    return expectSheetBigEnough(
      t,
      (context, _) => CatalogStopPickerSheet.show(
        context,
        catalog: const [],
        dayNumber: 1,
        defaultLat: 7.07,
        defaultLng: 125.61,
        startTime: '09:00 AM',
      ),
      atLeast: 4,
      then: (tester) async {
        await tester.tap(find.byType(Tab).last);
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });
  testWidgets('trip preflight sheet', (t) {
    return expectSheetBigEnough(t, (context, repo) => showTripPreflightSheet(context, repo: repo), atLeast: 10);
  });
  testWidgets('starting place picker', (t) {
    return expectSheetBigEnough(t, (context, repo) => showOriginPickerSheet(context, repo), atLeast: 5);
  });
  testWidgets('map layers sheet', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => showMapLayersSheet(
        context,
        repo: repo,
        showTrafficToggle: true,
        onTrafficChanged: (_) {},
        showStays: true,
        onToggleStays: (_) {},
        nearbyCount: 4,
        showNearby: true,
        onToggleNearby: (_) {},
      ),
      atLeast: 8,
    );
  });
  testWidgets('place overview sheet', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => showDestinationOverviewSheet(
        context,
        place: repo.allTrips.first,
        repo: repo,
        onAddToTrip: () {},
        onPlanWithAi: () {},
      ),
      atLeast: 4,
    );
  });

  testWidgets('comparing AI trip options', (t) {
    AiItineraryOptionDraft option(int n, String title) => AiItineraryOptionDraft(
          optionNumber: n,
          title: title,
          summary: 'Falls in the morning, beach after lunch.',
          estimatedTotalCostPhp: 4500,
          isOverBudget: n == 2,
          trip: buildFiveDayDavaoSamalTrip(backendTripId: null),
        );
    return expectSheetBigEnough(
      t,
      (context, _) => AiOptionComparisonSheet.show(
        context,
        options: [option(1, 'Nature first'), option(2, 'Beach and food')],
        onSelectOption: (_) {},
      ),
      atLeast: 3,
    );
  });
  testWidgets('refine with AI', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => AiRefineDiffSheet.show(
        context,
        repo: repo,
        trip: buildFiveDayDavaoSamalTrip(backendTripId: 77),
      ),
      api: const {},
      atLeast: 10,
    );
  });
  testWidgets('trip collaboration sheet', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => showTripCollaborationSheet(
        context,
        repo: repo,
        trip: buildFiveDayDavaoSamalTrip(backendTripId: 77),
      ),
      api: const {},
      atLeast: 10,
    );
  });
  testWidgets('trip review sheet', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => showTripReviewAndAssessmentSheet(
        context,
        repo: repo,
        trip: buildFiveDayDavaoSamalTrip(backendTripId: 77),
      ),
      api: const {},
      atLeast: 18,
    );
  });
  testWidgets('adding a trip photo', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => showAddTripMemorySheet(context, repo: repo, initialTrip: repo.savedTrips.first),
      api: const {},
      atLeast: 6,
    );
  });
  testWidgets('trip revision history', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => TripTimelineDrawer.show(context, repo: repo, backendTripId: 77),
      api: const {
        '/trips/77/timeline': {
          'revisions': [
            {'revision': 2, 'created_at': '2026-12-02T09:00:00Z', 'changes': ['Moved Hagimit Falls to day 2.']},
            {'revision': 1, 'created_at': '2026-12-01T09:00:00Z', 'changes': []},
          ],
        },
      },
      atLeast: 2,
    );
  });
  /// Another traveler's profile, opened from a friend list, as seen when [status] is
  /// the traveler's friendship with them. [atLeast] counts the sheet's buttons and its
  /// dismiss barrier, so a sheet still loading (barrier only) fails.
  Future<void> expectProfileBigEnough(WidgetTester tester, String status, {required int atLeast}) {
    return expectSheetBigEnough(
      tester,
      (context, repo) => showTravelerProfileModal(context, repo: repo, userId: 202),
      api: {
        '/users/202/profile': {
          'user_id': 202,
          ..._person,
          'friendship_status': status,
          'friendship_id': 31,
          'friends_count': 12,
          'mutual_friends_count': 1,
          'shared_trips_count': 0,
        },
        '/friends/202/mutual': const [
          {'user_id': 204, 'full_name': 'Carlo Diaz', 'username': 'carlod'},
        ],
      },
      atLeast: atLeast,
    );
  }

  testWidgets("a stranger's profile", (t) => expectProfileBigEnough(t, 'none', atLeast: 2));
  testWidgets('a profile that sent a friend request', (t) {
    return expectProfileBigEnough(t, 'incoming_pending', atLeast: 3);
  });
  testWidgets("a friend's profile", (t) => expectProfileBigEnough(t, 'friends', atLeast: 2));
  testWidgets('an opened trip photo', (t) {
    return expectBigEnough(
      t,
      (r) => MemoriesScreen(repo: r),
      api: _social,
      atLeast: 2,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.bySemanticsLabel('Open photo: Beach morning'));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });
  testWidgets("the chat itinerary's history", (t) {
    return expectSheetBigEnough(
      t,
      (context, _) => showTimelineHistorySheet(context, _RepoWithHistory()),
      atLeast: 3,
    );
  });
  testWidgets('revise the plan', (t) {
    return expectSheetBigEnough(
      t,
      (context, repo) => showReviseTimelineSheet(context, buildDavaoTimelineData(), repo),
      atLeast: 16,
    );
  });
  testWidgets("a trip's photos, full screen", (t) {
    return expectSheetBigEnough(
      t,
      (context, _) => showTripPhotos(context, const [
        TripPhoto(networkUrl: null, assetPath: 'assets/png/bg_davao_city.png', caption: 'Davao City'),
        TripPhoto(networkUrl: null, assetPath: 'assets/png/bg_davao_city.png', caption: 'Samal Island'),
      ]),
      atLeast: 2,
    );
  });

  /// Travelers' photos of a place, as on a place's overview.
  Widget placePhotos(TravelRepository repo) => Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: DestinationMemoriesGallery(repo: repo, destinationId: 5, destinationName: 'Hagimit Falls'),
        ),
      );
  final placePhotosApi = <String, Object>{
    '/destinations/5/memories': [
      for (var i = 1; i <= 5; i++)
        {
          'trip_memory_id': 900 + i,
          'destination_id': 5,
          'image_url': '',
          'caption': 'Falls morning $i',
          'created_at': '2026-12-01T09:00:00Z',
          'traveler_display_name': 'Bea Santos',
          'traveler_username': 'beasantos',
        },
    ],
  };
  testWidgets("travelers' photos of a place", (t) {
    return expectBigEnough(t, placePhotos, api: placePhotosApi, atLeast: 4);
  });
  testWidgets("a traveler's photo of a place, full screen", (t) {
    return expectBigEnough(
      t,
      placePhotos,
      api: placePhotosApi,
      atLeast: 3,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('memory-tile-0')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });
  /// The location prompt as it opens when the phone answers [outcome]; the wording and
  /// the main button change with it ("Open Location Settings" is the longest).
  Future<void> expectLocationPromptBigEnough(WidgetTester tester, LocationPermissionOutcome outcome) {
    return expectBigEnough(
      tester,
      (r) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => showLocationPermissionModal(context, repo: r, force: true),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      location: LocationService(customPermissionChecker: () async => outcome),
      atLeast: 4,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  }

  testWidgets('location prompt, permission not yet given', (t) {
    return expectLocationPromptBigEnough(t, LocationPermissionOutcome.denied);
  });
  testWidgets('location prompt, location turned off', (t) {
    return expectLocationPromptBigEnough(t, LocationPermissionOutcome.serviceDisabled);
  });
  testWidgets('notification prompt', (t) {
    return expectBigEnough(
      t,
      (r) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => showNotificationPermissionModal(context, repo: r, force: true),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      atLeast: 3,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });

  testWidgets('notifications sheet', (t) {
    return expectBigEnough(
      t,
      (r) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => showNotificationsSheet(context, r),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      atLeast: 6,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });
}

/// A traveler whose chat itinerary was saved twice.
class _RepoWithHistory extends TravelRepository {
  @override
  Future<List<TimelineRevisionSummary>?> loadTimelineHistory() async => [
        TimelineRevisionSummary(
          revision: 2,
          createdAt: DateTime(2026, 12, 2),
          changes: const ['Moved Hagimit Falls to day 2.'],
        ),
        TimelineRevisionSummary(revision: 1, createdAt: DateTime(2026, 12, 1)),
      ];
}

const _person = {
  'full_name': 'Bea Santos',
  'username': 'beasantos',
  'avatar_url': null,
  'cover_url': null,
  'headline': 'Reef explorer',
  'location': 'Samal Island',
};

/// What a signed-in traveler with a friend, a request each way and one trip photo sees.
const Map<String, Object> _social = {
  '/friends': [
    {'friendship_id': 11, 'user_id': 202, ..._person, 'mutual_friends_count': 2, 'shared_trips_count': 1},
  ],
  '/friends/requests': [
    {
      'friendship_id': 21,
      'direction': 'incoming',
      'other_user': {..._person, 'user_id': 203},
      'mutual_friends_count': 1,
      'created_at': '2026-12-01T09:00:00Z',
    },
  ],
  '/trips/77/memories': [
    {
      'trip_memory_id': 888,
      'trip_id': 77,
      'uploaded_by_full_name': 'Ana Reyes',
      'image_url': '',
      'caption': 'Beach morning',
      'location_tag': 'Samal Island',
      'like_count': 2,
      'comment_count': 0,
      'created_at': '2026-12-01T09:00:00Z',
    },
  ],
};

/// A saved chat: the traveler asked, a reply suggested a place, and the latest reply
/// planned a trip and offers answers to tap.
Map<String, Object> _chat() {
  final at = DateTime(2026, 12, 1, 9);
  final place = TopPlaceRecommendation.fromJson({
    'rank': 1,
    'destination_id': 5,
    'name': 'Hagimit Falls',
    'district': 'Island Garden City of Samal',
    'category': 'waterfall',
    'score': 0.9,
    'reasons': ['Matches nature.'],
    'travel_minutes': 34,
  });
  final session = ChatSession(
    id: 'c1',
    title: 'Samal weekend',
    groupLabel: 'Today',
    isTrip: true,
    createdAt: at,
    messages: [
      ChatMessage(id: 'a', isUser: true, text: 'Nature spots in Samal for 2 days', timestamp: at),
      ChatMessage(
        id: 'b',
        isUser: false,
        text: 'Here is a good start in Samal:',
        timestamp: at,
        recommendedPlaces: [place],
      ),
      ChatMessage(id: 'c', isUser: true, text: 'Plan it', timestamp: at),
      ChatMessage(
        id: 'd',
        isUser: false,
        text: 'Here is your trip.',
        timestamp: at,
        attachedTrip: buildFiveDayDavaoSamalTrip(backendTripId: null),
        // Only the latest reply offers answers to tap.
        suggestedReplies: const ['Add a beach', 'Make it 3 days'],
      ),
    ],
  );
  return {
    'chatSessions': [session.toJson()],
    'activeChatId': 'c1',
  };
}
