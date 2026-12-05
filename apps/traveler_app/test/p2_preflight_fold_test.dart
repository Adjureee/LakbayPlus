// The plan-details sheet on a 390 x 844 phone: the choices a traveler most needs to make
// (start date, departure, pace) must be on the screen without scrolling.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/theme/lakbay_theme.dart';
import 'package:lakbay_travel/widgets/planner/trip_preflight_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('start date, departure and pace are on screen at 390 x 844', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final repo = TravelRepository(apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''));
    await tester.runAsync(() => repo.initialize());
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: LakbayTheme.lightTheme,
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

    final footer = tester.getTopLeft(find.byKey(const ValueKey('preflight-confirm-btn'))).dy;
    for (final label in ['Choose start date (optional)', '08:00 AM', 'Relaxed pace']) {
      expect(find.text(label), findsOneWidget, reason: '$label is not on screen');
      final bottom = tester.getBottomLeft(find.text(label)).dy;
      expect(bottom, lessThanOrEqualTo(footer), reason: '$label sits below the buttons');
    }
  });
}
