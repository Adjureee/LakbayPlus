// Regressions for the five P0 problems the Playwright audit found.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/main.dart';
import 'package:lakbay_travel/models/timeline_models.dart';
import 'package:lakbay_travel/screens/auth_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _signedIn = {
  'accessToken': 'tok_1',
  'refreshToken': 'ref_1',
  'userId': 1,
  'email': 'test@lakbay.ph',
  'fullName': 'Test User',
};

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
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('guest', () {
    testWidgets('"Continue as guest" opens the app, and a returning guest stays in it', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({'hasCompletedOnboarding': true}),
      });
      final repo = TravelRepository(apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''));
      await tester.runAsync(() => repo.initialize());
      await tester.pumpWidget(LakbayTravelApp(repository: repo));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(AuthScreen), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('auth-continue-guest')));
      await tester.tap(find.byKey(const ValueKey('auth-continue-guest')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(MainNavigationShell), findsOneWidget);
      expect(find.byType(AuthScreen), findsNothing);

      // Closing and reopening the app keeps the guest in the app.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      final again = TravelRepository(apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''));
      await tester.runAsync(() => again.initialize());
      expect(again.isGuestBrowsing, isTrue);
      expect(again.isSignedIn, isFalse);
    });

    test('signing in ends guest browsing', () async {
      final repo = TravelRepository(apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''));
      await repo.initialize();
      repo.continueAsGuest();
      expect(repo.isGuestBrowsing, isTrue);
      expect(repo.hasCompletedOnboarding, isTrue);
      repo.restartOnboarding();
      expect(repo.isGuestBrowsing, isFalse);
    });
  });

  group('chat retry', () {
    test('retrying a failed question replaces the error instead of repeating the question', () async {
      var down = true;
      final repo = _repo(MockClient((request) async {
        if (request.url.path.endsWith('/ai/chat/guest')) {
          if (down) return http.Response('{"error":"down"}', 503);
          return http.Response(jsonEncode({'chat_response': 'Here you go.'}), 200);
        }
        return http.Response('[]', 200);
      }));
      await repo.initialize();

      await repo.sendChatMessage('Beaches near Samal');
      expect(repo.chatMessages.where((m) => m.isUser), hasLength(1));
      expect(repo.chatMessages.last.isError, isTrue);

      await repo.sendChatMessage(repo.chatMessages.last.retryText!);
      await repo.sendChatMessage(repo.chatMessages.last.retryText!);
      expect(repo.chatMessages.where((m) => m.isUser), hasLength(1));
      expect(repo.chatMessages.where((m) => m.isError), hasLength(1));

      down = false;
      await repo.sendChatMessage(repo.chatMessages.last.retryText!);
      expect(repo.chatMessages.where((m) => m.isUser), hasLength(1));
      expect(repo.chatMessages.any((m) => m.isError), isFalse);
      expect(repo.chatMessages.last.text, contains('Here you go'));
    });

    test('asking the same thing again after an answer is a new question', () async {
      final repo = _repo(MockClient((request) async => http.Response(
            request.url.path.endsWith('/ai/chat/guest')
                ? jsonEncode({'chat_response': 'Sure.'})
                : '[]',
            200,
          )));
      await repo.initialize();
      await repo.sendChatMessage('Beaches near Samal');
      await repo.sendChatMessage('Beaches near Samal');
      expect(repo.chatMessages.where((m) => m.isUser), hasLength(2));
    });
  });

  group('saving a trip', () {
    test('saving twice, even with a stale copy, creates one cloud trip', () async {
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'authSession': _signedIn,
        }),
      });
      var posts = 0;
      final repo = _repo(MockClient((request) async {
        if (request.url.path == '/api/v1/trips' && request.method == 'POST') {
          posts++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return http.Response(jsonEncode({'trip_id': 900 + posts}), 201);
        }
        return http.Response('[]', 200);
      }));
      await repo.initialize();

      final stale = repo
          .generateCustomTrip(destination: 'Eden Nature Park', daysCount: 1, vibe: 'Nature')
          .copyWith(backendDestinationIds: [7]);
      repo.saveTripToMyTrips(stale);
      repo.saveTripToMyTrips(stale); // a double tap while the first is in flight
      // Wait for the cloud id rather than a fixed time: under a full parallel test run
      // the save can take longer than a fixed wait allows.
      for (var waited = 0; waited < 3000 && repo.savedTrips.single.backendTripId == null; waited += 10) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(posts, 1);
      expect(repo.savedTrips.single.backendTripId, 901);

      repo.saveTripToMyTrips(stale); // a copy made before the cloud id arrived
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(posts, 1);
      expect(repo.savedTrips.single.backendTripId, 901);
    });
  });

  group('timeline summary', () {
    Map<String, dynamic> day(int n) => {
          'day': n,
          'date': null,
          'items': <Map<String, dynamic>>[],
        };
    TimelineData timeline(int days) => TimelineData.fromJson({
          'days': [for (var i = 1; i <= days; i++) day(i)],
          'checks': <Map<String, dynamic>>[],
          'conflicts': <Map<String, dynamic>>[],
          'places': <Map<String, dynamic>>[],
          'budget': {
            'subtotal': '0.00',
            'unknown': <String>[],
            'missing_inputs': <String>[],
          },
        });

    test('says so when fewer days were planned than were asked for', () {
      final text = TravelRepository.timelineSummary(timeline(2), const [], requestedDays: 3);
      expect(text, contains('You asked for 3 days, but these places fill 2.'));
    });

    test('says nothing extra when the length matches', () {
      final text = TravelRepository.timelineSummary(timeline(3), const [], requestedDays: 3);
      expect(text, isNot(contains('You asked for')));
      expect(text, contains('No conflicts found'));
    });
  });
}
