import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/screens/explore_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/theme/lakbay_theme.dart';
import 'package:lakbay_travel/widgets/lakbay_mapbox_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P1.3 (Discover): a two-row header, one Filters chip, dot pins, a small corner cluster.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<TravelRepository> repo(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final r = TravelRepository(apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''));
    await tester.runAsync(() => r.initialize());
    return r;
  }

  void phone(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  group('the Discover header on a phone', () {
    testWidgets('is the title with a List | Map toggle, then search and one Filters chip', (tester) async {
      phone(tester, const Size(360, 640));
      final r = await repo(tester);
      await tester.pumpWidget(MaterialApp(home: ExploreScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Discover'), findsOneWidget);
      expect(find.byKey(const ValueKey('view-toggle-list')), findsOneWidget);
      expect(find.byKey(const ValueKey('view-toggle-map')), findsOneWidget);
      expect(find.byKey(const ValueKey('filters-chip')), findsOneWidget);
      expect(find.text('Search Davao places...'), findsOneWidget);
      // The old row of region chips is gone from the header.
      expect(find.byType(ChoiceChip), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Filters opens All Filters, and a pick shows on the chip', (tester) async {
      phone(tester, const Size(360, 640));
      final r = await repo(tester);
      await tester.pumpWidget(MaterialApp(home: ExploreScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey('filters-chip')));
      await tester.pumpAndSettle();
      expect(find.text('All Filters'), findsOneWidget);
      final chips = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(ChoiceChip),
      );
      expect(chips, findsWidgets);
      expect(find.widgetWithText(ChoiceChip, 'All'), findsOneWidget);

      await tester.tap(chips.at(1));
      await tester.pumpAndSettle();
      expect(find.text('All Filters'), findsNothing);
      expect(find.text('Filters · 1'), findsOneWidget);
    });

    testWidgets('the toggle swaps list and map, and shows Top 5 filter across views', (tester) async {
      phone(tester, const Size(412, 915));
      final r = await repo(tester);
      await tester.pumpWidget(MaterialApp(home: ExploreScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Top 5 for you'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('view-toggle-map')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('map-filter-top5')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('discover-map-list-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Top 5 for you'), findsOneWidget);
    });

    testWidgets('the phone map keeps a Filters chip that opens All Filters', (tester) async {
      phone(tester, const Size(390, 844));
      final r = await repo(tester);
      await tester.pumpWidget(MaterialApp(home: ExploreScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey('view-toggle-map')));
      await tester.pump(const Duration(milliseconds: 500));
      final chip = find.byKey(const ValueKey('map-filters-chip'));
      expect(chip, findsOneWidget);
      expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));

      await tester.tap(chip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('All Filters'), findsOneWidget);

      // With no filter on it is plain; once one is on, it says so like the
      // list view's chip, so a filtered map does not look unfiltered.
      expect(find.descendant(of: chip, matching: find.text('Filters')), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Samal').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      if (find.text('All Filters').evaluate().isNotEmpty) {
        await tester.tapAt(const Offset(195, 40)); // close the sheet
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.descendant(of: chip, matching: find.text('Filters · 1')), findsOneWidget);
      expect(tester.widget<ActionChip>(chip).backgroundColor, LakbayColors.tealDeep);
    });
  });

  group('map pins and controls', () {
    testWidgets('dot style: unselected pins are dots, only the selected pin opens, corner cluster only', (tester) async {
      phone(tester, const Size(412, 700));
      final r = await repo(tester);
      const dot = LakbayMapMarker(
        id: 'a',
        lat: 7.07,
        lng: 125.61,
        title: 'Place A',
        isCompact: true,
      );
      const inTrip = LakbayMapMarker(
        id: 'b',
        lat: 7.08,
        lng: 125.62,
        title: 'Place B',
        isCompact: true,
        isInTrip: true,
      );
      const picked = LakbayMapMarker(
        id: 'c',
        lat: 7.09,
        lng: 125.63,
        title: 'Place C',
        badgeText: 'Half day',
        isPrimary: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LakbayMapboxMap(
              repo: r,
              initialLat: 7.08,
              initialLng: 125.62,
              initialZoom: 10,
              markers: const [dot, inTrip, picked],
              selectedMarkerId: 'c',
              compactControls: true,
              pinStyle: LakbayPinStyle.dots,
              animateRoute: false,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('pin-dot-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('pin-dot-b')), findsOneWidget);
      expect(find.byKey(const ValueKey('pin-dot-c')), findsNothing); // the selected pin expands

      Color dotColor(String id) => (tester
              .widget<Container>(find.byKey(ValueKey('pin-dot-$id')))
              .decoration as BoxDecoration)
          .color!;
      expect(dotColor('a'), const Color(0xFF20878E));
      expect(dotColor('b'), const Color(0xFFD66F29)); // already in the trip

      expect(find.byTooltip('Satellite view'), findsOneWidget);
      expect(find.byTooltip('Recenter'), findsOneWidget);
      expect(find.byTooltip('Zoom In'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('classic style keeps the other maps unchanged', (tester) async {
      phone(tester, const Size(412, 700));
      final r = await repo(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LakbayMapboxMap(
              repo: r,
              initialLat: 7.08,
              initialLng: 125.62,
              initialZoom: 10,
              markers: const [
                LakbayMapMarker(id: 'a', lat: 7.07, lng: 125.61, title: 'Place A', isCompact: true),
              ],
              animateRoute: false,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('pin-dot-a')), findsNothing);
      expect(find.byTooltip('Map Layers'), findsOneWidget);
      expect(find.byTooltip('Fit Route Stops'), findsOneWidget);
      // The full rail keeps zoom on phones too (pinch needs two fingers).
      expect(find.byTooltip('Zoom In'), findsOneWidget);
      expect(find.byTooltip('Zoom Out'), findsOneWidget);
    });
  });
}
