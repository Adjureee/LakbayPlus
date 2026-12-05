// Log out and Delete account must not sit side by side: a mis-tap on a phone should
// not be able to land on the destructive one.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
