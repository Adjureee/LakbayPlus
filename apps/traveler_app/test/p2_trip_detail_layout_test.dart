// The trip detail screen on a 360 x 800 phone: the cover and the numbers strip must leave
// room for the trip itself (the audit measured about 330 px; it was 330 before the strip and
// bottom bar were tightened).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/screens/onboarding_screen.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('the tab content has at least 400 px on a 360 x 800 phone', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
    );
    await tester.runAsync(() => repo.initialize());
    addTearDown(repo.dispose);
    final trip = repo
        .generateCustomTrip(destination: 'Mati', daysCount: 2, vibe: 'Beach')
        .copyWith(backendBudgetPhp: 6000);

    await tester.pumpWidget(MaterialApp(home: TripDetailScreen(trip: trip, repo: repo)));
    await tester.pump(const Duration(milliseconds: 500));

    final body = tester.getSize(find.byType(TabBarView));
    expect(body.height, greaterThanOrEqualTo(400));
  });

  // Someone with a trip coming up goes from step 1 straight to preferences; the counter
  // used to read "Step 4 of 5" right after "Step 1".
  testWidgets('the onboarding step counter counts the steps a traveler walks', (tester) async {
    final handle = tester.ensureSemantics();
    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
    );
    await tester.runAsync(() => repo.initialize());
    addTearDown(repo.dispose);
    await tester.pumpWidget(MaterialApp(home: OnboardingScreen(repo: repo)));
    await tester.pump();
    await tester.tap(find.text('Get started'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.bySemanticsLabel('Step 1 of 3'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel('Step 2 of 3'), findsOneWidget);

    handle.dispose();
  });
}
