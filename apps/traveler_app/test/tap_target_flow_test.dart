// The tap-target check of tap_target_test.dart, run on the states the audit walkthrough found
// small controls in: a plan card in the chat, the plan-details sheet, the collaborate sheet
// and the offline banner.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/screens/yes_ai_onboarding_flow.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/theme/lakbay_theme.dart';
import 'package:lakbay_travel/widgets/planner/trip_preflight_sheet.dart';
import 'package:lakbay_travel/widgets/trip_management_sheets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _timeline() => {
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
      'budget': {'subtotal': '200.00', 'fit': 'undetermined', 'complete': true},
      'feasible': true,
      'assumptions': [],
    };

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
        return http.Response(jsonEncode({'timeline': _timeline(), 'changes': []}), 200);
      }
      return http.Response('{}', 200);
    });

Future<TravelRepository> _signedInRepo() async {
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
      client: _server(),
    ),
    locationService: LocationService(
      customFetcher: () async =>
          const LocationResult(granted: false, statusMessage: 'Declined'),
    ),
  );
  await repo.initialize();
  return repo;
}

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> expectBigEnough(WidgetTester tester, {double width = 360}) async {
    final handle = tester.ensureSemantics();
    final result = await androidTapTargetGuideline.evaluate(tester);
    final problems = (result.reason ?? '')
        .split('\n')
        .where((l) => l.contains('expected tap target size'))
        .toList();
    handle.dispose();
    expect(problems, isEmpty, reason: problems.join('\n'));
  }

  void phone(WidgetTester tester, {double width = 360, double height = 900}) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.reset);
  }

  testWidgets('a plan card in the chat', (tester) async {
    phone(tester);
    final repo = (await tester.runAsync(() async {
      final r = await _signedInRepo();
      await r.sendChatMessage('1 day for 2, 6000 pesos');
      r.toggleChatPick(r.allTrips.firstWhere((p) => p.apiDestinationId == 77));
      await r.planWithPicks();
      return r;
    }))!;
    await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
    await tester.pump(const Duration(milliseconds: 400));
    // Scroll the card's buttons onto the screen: only what is on screen is measured.
    await tester.ensureVisible(find.byKey(const ValueKey('timeline-revise')));
    await tester.pump(const Duration(milliseconds: 300));

    await expectBigEnough(tester);
  });

  testWidgets('the plan-details sheet', (tester) async {
    phone(tester);
    final repo = (await tester.runAsync(() async {
      final r = await _signedInRepo();
      await r.sendChatMessage('1 day for 2, 6000 pesos');
      r.toggleChatPick(r.allTrips.firstWhere((p) => p.apiDestinationId == 77));
      return r;
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showTripPreflightSheet(context, repo: repo),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 500));

    await expectBigEnough(tester);
  });

  testWidgets('the collaborate sheet for a trip not saved yet', (tester) async {
    phone(tester);
    final repo = (await tester.runAsync(_signedInRepo))!;
    final trip = repo.generateCustomTrip(
      destination: 'Eden Nature Park',
      daysCount: 2,
      vibe: 'Nature',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showTripCollaborationSheet(context, repo: repo, trip: trip),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 500));

    await expectBigEnough(tester);
  });

  // Flutter shrinks controls on web and desktop unless the theme says otherwise, and the
  // audit ran in a desktop browser.
  testWidgets('chips and buttons stay 48 px high on a desktop or web platform', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: LakbayTheme.lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              ChoiceChip(label: const Text('Relaxed pace'), selected: false, onSelected: (_) {}),
              ActionChip(label: const Text('Choose start date'), onPressed: () {}),
              TextButton(onPressed: () {}, child: const Text('Skip')),
              IconButton(tooltip: 'Back', onPressed: () {}, icon: const Icon(Icons.close)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    await expectBigEnough(tester);
  });

  testWidgets('the home chat landing with its category chips', (tester) async {
    phone(tester);
    SharedPreferences.setMockInitialValues({
      'lakbay_traveler_state_v1': jsonEncode({
        'hasCompletedOnboarding': true,
        'categoryFacets': [
          {'key': 'hotel', 'label': 'Hotel'},
          {'key': 'beach', 'label': 'Beach'},
          {'key': 'museum', 'label': 'Museum'},
        ],
      }),
    });
    final repo = TravelRepository();
    await tester.runAsync(() => repo.initialize());
    expect(repo.categoryFacets, isNotEmpty);
    await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Browse by category'), findsOneWidget);
    // The guideline skips chips inside a sideways list, so measure them directly.
    for (final label in ['Hotel', 'Beach', 'Museum']) {
      final size = tester.getSize(find.widgetWithText(ActionChip, label));
      expect(size.height, greaterThanOrEqualTo(48), reason: '$label chip');
    }

    await expectBigEnough(tester);
  });

  testWidgets('the starting-place link on the onboarding plan screen', (tester) async {
    phone(tester);
    final repo = (await tester.runAsync(() async {
      final r = await _signedInRepo();
      await r.sendChatMessage('3 days for 2, 9000 pesos');
      return r;
    }))!;
    await tester.pumpWidget(
      MaterialApp(home: YesAiOnboardingFlow(repo: repo, onBackToDecision: () {})),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final link = find.ancestor(
      of: find.text('Set starting place').first,
      matching: find.byType(InkWell),
    );
    expect(link, findsWidgets);
    expect(tester.getSize(link.last).height, greaterThanOrEqualTo(48));
  });
}
