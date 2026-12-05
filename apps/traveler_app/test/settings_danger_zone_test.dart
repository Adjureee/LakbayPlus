// Log out and Delete account must not sit side by side: a mis-tap on a phone should
// not be able to land on the destructive one.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/settings_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<TravelRepository> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    // The test font is wider than the real one, so give the long titles room.
    tester.view.physicalSize = const Size(700, 900);
    addTearDown(tester.view.reset);
    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
    );
    await tester.runAsync(() => repo.initialize());
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(repo: repo, showDiagnosticsOverride: false)),
    );
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets('Delete account sits under its own heading, a clear gap below Log out', (
    tester,
  ) async {
    await pump(tester);
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('settings-delete-account')),
      find.byType(ListView),
      const Offset(0, -200),
    );

    final logOut = tester.getRect(find.byKey(const ValueKey('settings-log-out')));
    final delete = tester.getRect(find.byKey(const ValueKey('settings-delete-account')));
    expect(find.text('DANGER ZONE'), findsOneWidget);
    expect(delete.top - logOut.bottom, greaterThanOrEqualTo(48));
  });

  testWidgets('the delete confirmation says what is and is not removed', (tester) async {
    await pump(tester);
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('settings-delete-account')),
      find.byType(ListView),
      const Offset(0, -200),
    );

    await tester.tap(find.byKey(const ValueKey('settings-delete-account')));
    await tester.pumpAndSettle();

    expect(find.text('Delete account?'), findsOneWidget);
    expect(find.textContaining('on this device'), findsOneWidget);
    expect(find.textContaining('does not remove your Lakbay+ account'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Delete account?'), findsNothing);
  });

  Future<TravelRepository> pumpSignedIn(
    WidgetTester tester,
    MockClient client,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 900);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'lakbay_traveler_state_v1': jsonEncode({
        'hasCompletedOnboarding': true,
        'authSession': const LakbayAuthSession(
          accessToken: 'token-123',
          refreshToken: 'refresh-123',
          userId: 7,
          fullName: 'Maya Cruz',
          email: 'maya@example.com',
          role: 'traveler',
        ).toJson(),
      }),
    });
    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(
        baseUrlOverride: 'https://api.lakbay.test/api/v1',
        client: client,
      ),
    );
    await tester.runAsync(() => repo.initialize());
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(repo: repo, showDiagnosticsOverride: false)),
    );
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets('signed-in delete calls DELETE /users/me and clears session on 204', (
    tester,
  ) async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.method == 'DELETE' && req.url.path.endsWith('/users/me')) {
        return http.Response('', 204);
      }
      if (req.url.path.endsWith('/destinations')) return http.Response('[]', 200);
      if (req.url.path.endsWith('/destinations/facets')) {
        return http.Response('{"groups":[]}', 200);
      }
      return http.Response('{}', 200);
    });
    final repo = await pumpSignedIn(tester, client);
    expect(repo.isSignedIn, isTrue);

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('settings-delete-account')),
      find.byType(ListView),
      const Offset(0, -200),
    );
    await tester.tap(find.byKey(const ValueKey('settings-delete-account')));
    await tester.pumpAndSettle();

    expect(find.textContaining('deactivates your Lakbay+ account'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(calls, contains('DELETE /api/v1/users/me'));
    expect(repo.isSignedIn, isFalse);
  });

  testWidgets('signed-in delete keeps session when server returns 500', (tester) async {
    final client = MockClient((req) async {
      if (req.method == 'DELETE' && req.url.path.endsWith('/users/me')) {
        return http.Response('{"error":{"message":"Server busy."}}', 500);
      }
      if (req.url.path.endsWith('/destinations')) return http.Response('[]', 200);
      if (req.url.path.endsWith('/destinations/facets')) {
        return http.Response('{"groups":[]}', 200);
      }
      return http.Response('{}', 200);
    });
    final repo = await pumpSignedIn(tester, client);

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('settings-delete-account')),
      find.byType(ListView),
      const Offset(0, -200),
    );
    await tester.tap(find.byKey(const ValueKey('settings-delete-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Server busy.'), findsOneWidget);
    expect(repo.isSignedIn, isTrue);
  });
}
