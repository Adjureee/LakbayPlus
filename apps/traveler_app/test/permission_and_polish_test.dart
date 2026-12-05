import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/timeline_models.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/push_notification_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/notifications_sheet.dart';
import 'package:lakbay_travel/widgets/permissions/permission_prompt_modal.dart';
import 'package:lakbay_travel/widgets/timeline_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> timelineJson({
    bool allVerified = true,
    List<String> unknownCosts = const ['Food (no allowance set)'],
    List<String> unverified = const [],
  }) {
    return {
      'days': [
        {
          'day': 1,
          'date': '2026-12-07',
          'items': [
            {
              'kind': 'depart',
              'day': 1,
              'label': 'Leave New Visayas, Panabo, Davao del Norte, Philippines',
              'starts_at': '08:00:00',
              'duration_minutes': 0,
              'time_basis': 'confirmed',
              'duration_basis': 'calculated',
              'basis': 'confirmed',
              'notes': <String>[],
              'costs': <Map<String, dynamic>>[],
            },
            {
              'kind': 'visit',
              'day': 1,
              'destination_id': 1,
              'label': 'Eden Nature Park',
              'starts_at': '10:11:00',
              'ends_at': '14:41:00',
              'duration_minutes': 270,
              'time_basis': 'calculated',
              'duration_basis': 'recorded',
              'basis': 'estimated',
              'notes': <String>[],
              'costs': <Map<String, dynamic>>[],
            },
            {
              'kind': 'travel',
              'day': 1,
              'label': 'Return to New Visayas, Panabo, Davao del Norte, Philippines',
              'starts_at': '14:41:00',
              'ends_at': '16:54:00',
              'duration_minutes': 133,
              'time_basis': 'calculated',
              'duration_basis': 'calculated',
              'basis': 'estimated',
              'notes': <String>[],
              'costs': <Map<String, dynamic>>[],
            },
            {
              'kind': 'return',
              'day': 1,
              'label': 'Back at New Visayas, Panabo, Davao del Norte, Philippines',
              'starts_at': '16:54:00',
              'duration_minutes': 0,
              'time_basis': 'calculated',
              'duration_basis': 'calculated',
              'basis': 'estimated',
              'notes': <String>[],
              'costs': <Map<String, dynamic>>[],
            },
          ],
        },
      ],
      'conflicts': const [],
      'checks': [
        for (var i = 1; i <= 9; i++)
          {
            'id': 'check_$i',
            'status': !allVerified && i == 9 ? 'cannot_verify' : 'passed',
            'message': !allVerified && i == 9
                ? '1 travel leg(s) are estimated from straight-line distance, not a route.'
                : 'Passed check $i',
          },
      ],
      'budget': {
        'known_total': 300,
        'estimated_total': 0,
        'subtotal': 300,
        'complete': unknownCosts.isEmpty,
        'fit': 'undetermined',
        'unknown': unknownCosts,
        'unbased': <String>[],
        'to_complete': <String>[],
        'notes': <String>[],
      },
      'feasible': true,
      'unverified': unverified,
      'assumptions': const [],
      'pins': const [],
    };
  }

  group('Header origin & timeline truncation + banner consistency', () {
    testWidgets('long 4-part origin trims cleanly in header pill without mid-word ellipsis', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository();
      await tester.runAsync(repo.initialize);
      repo.setManualOrigin(
        label: 'New Visayas, Panabo, Davao del Norte, Philippines',
        lat: 7.308,
        lng: 125.684,
      );

      expect(repo.originHeaderName, 'New Visayas, Panabo');
      await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
      await tester.pump();

      expect(find.text('Start: New Visayas, Panabo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('timeline warning banner clears when 9/9 checks verify and trims Return to label', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository();
      await tester.runAsync(repo.initialize);

      final verifiedTimeline = TimelineData.fromJson(
        timelineJson(allVerified: true, unknownCosts: const ['Food (no allowance set)']),
      );
      await tester.pumpWidget(
        MaterialApp(home: TimelineScreen(timeline: verifiedTimeline, repo: repo)),
      );
      await tester.pumpAndSettle();

      expect(find.text('9/9 verified'), findsOneWidget);
      expect(find.byKey(const ValueKey('timeline-solve-preflight-bar')), findsNothing);
      expect(find.text('Return to New Visayas, Panabo'), findsOneWidget);
      expect(find.text('Leave New Visayas, Panabo'), findsOneWidget);
      expect(find.text('Back at New Visayas, Panabo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('timeline banner surfaces exact unconfirmed detail when verification is incomplete', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository();
      await tester.runAsync(repo.initialize);

      final incomplete = TimelineData.fromJson(
        timelineJson(
          allVerified: false,
          unverified: const ['1 travel leg(s) are estimated from straight-line distance, not a route.'],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(home: TimelineScreen(timeline: incomplete, repo: repo)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('timeline-solve-preflight-bar')), findsOneWidget);
      expect(find.textContaining('route mode'), findsOneWidget);
    });

    testWidgets('recommendation carousel cards compact catalog price line and visit copy without clipping', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final rec = TopPlaceRecommendation.fromJson({
        'rank': 1,
        'destination_id': 1,
        'name': 'Eden Nature Park',
        'district': 'Davao City',
        'category': 'nature resort',
        'score': 0.95,
        'reasons': const [
          'About ₱1,500 per person (catalog estimate).',
          'Matches nature attractions.',
        ],
      });
      final session = ChatSession(
        id: 'c_rec',
        title: 'Places',
        groupLabel: 'Today',
        isTrip: false,
        createdAt: DateTime(2026, 12, 5),
        messages: [
          ChatMessage(
            id: 'm1',
            isUser: true,
            text: 'What places do you recommend?',
            timestamp: DateTime(2026, 12, 5, 13, 3),
          ),
          ChatMessage(
            id: 'm2',
            isUser: false,
            text: 'Here is Eden Nature Park from our catalog. What kind of places do you enjoy?',
            timestamp: DateTime(2026, 12, 5, 13, 3),
            recommendedPlaces: [rec],
          ),
        ],
      );
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'chatSessions': [session.toJson()],
          'activeChatId': 'c_rec',
        }),
      });
      final repo = TravelRepository();
      await tester.runAsync(repo.initialize);

      await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Est. ₱1,500 / person'), findsOneWidget);
      expect(find.textContaining('(catalog estimate)'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Location & Notification Permission Modals', () {
    testWidgets('Location modal offers Enable, manual fallback, and respects Not now cooldown', (
      tester,
    ) async {
      var openedAppSettings = 0;
      var manualSelected = 0;
      var outcome = LocationPermissionOutcome.denied;

      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository(
        locationService: LocationService(
          customPermissionChecker: () async => outcome,
          customOpenAppSettings: () async {
            openedAppSettings++;
            return true;
          },
          customFetcher: () async => const LocationResult(
            granted: false,
            statusMessage: 'Location permission denied forever.',
            permissionOutcome: LocationPermissionOutcome.deniedForever,
          ),
        ),
      );
      await tester.runAsync(repo.initialize);

      PermissionPromptAction? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showLocationPermissionModal(
                    context,
                    repo: repo,
                    onUseManualLocation: () => manualSelected++,
                  );
                },
                child: const Text('Prompt Location'),
              ),
            ),
          ),
        ),
      );

      // 1. Not now sets cooldown.
      await tester.tap(find.text('Prompt Location'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('location-permission-modal')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('permission-location-not-now-btn')));
      await tester.pumpAndSettle();
      expect(result, PermissionPromptAction.dismissed);
      expect(repo.canPromptLocationPermission, isFalse);

      // Next automatic call skips while cooldown active.
      await tester.tap(find.text('Prompt Location'));
      await tester.pumpAndSettle();
      expect(result, PermissionPromptAction.skippedCooldown);
      expect(find.byKey(const ValueKey('location-permission-modal')), findsNothing);

      // 2. Manual fallback works when cooldown cleared.
      repo.resetPermissionPromptCooldowns();
      await tester.tap(find.text('Prompt Location'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('permission-manual-location-btn')));
      await tester.pumpAndSettle();
      expect(manualSelected, 1);
      expect(result, PermissionPromptAction.useManualLocation);

      // 3. Permanently denied -> opens OS settings cleanly.
      outcome = LocationPermissionOutcome.deniedForever;
      await tester.tap(find.text('Prompt Location'));
      await tester.pumpAndSettle();
      expect(find.text('Open App Settings'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('permission-enable-location-btn')));
      await tester.pumpAndSettle();
      expect(openedAppSettings, 1);
      expect(result, PermissionPromptAction.openedSettings);
    });

    testWidgets('Notification modal enables OS permission, persists cooldown, and integrates inbox banner', (
      tester,
    ) async {
      var osEnabled = false;
      var openedNotifSettings = 0;
      var requestCalls = 0;

      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'priceDropAlertsEnabled': false,
        }),
      });
      final repo = TravelRepository(
        pushService: PushNotificationService(
          permissionChecker: () async => osEnabled,
          permissionRequester: () async {
            requestCalls++;
            osEnabled = true;
            return true;
          },
          notificationSettingsOpener: () async {
            openedNotifSettings++;
            return true;
          },
        ),
      );
      await tester.runAsync(repo.initialize);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showNotificationsSheet(context, repo),
                child: const Text('Open Bell'),
              ),
            ),
          ),
        ),
      );

      // Opening bell while OS notifications are off shows the Notification modal.
      await tester.tap(find.text('Open Bell'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notification-permission-modal')), findsOneWidget);

      // Dismiss with Not now -> hides modal and keeps inline Turn on banner inside inbox.
      await tester.tap(find.byKey(const ValueKey('permission-notifications-not-now-btn')));
      await tester.pumpAndSettle();
      expect(repo.canPromptNotificationPermission, isFalse);
      expect(find.byKey(const ValueKey('notifications-permission-banner')), findsOneWidget);

      // Tapping Turn on forces the modal and Enable Notifications grants permission.
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notification-permission-modal')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('permission-enable-notifications-btn')));
      await tester.pumpAndSettle();

      expect(requestCalls, 1);
      expect(repo.priceDropAlertsEnabled, isTrue);
      expect(openedNotifSettings, 0);
      expect(find.byKey(const ValueKey('notifications-permission-banner')), findsNothing);
    });
  });
}
