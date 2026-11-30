import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/planner/itinerary_stop_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P0.1 (trip detail): compact stop rows and collapsible day headers.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const stop = ItineraryStop(
    time: '9:00 AM',
    title: 'Aliwagwag Falls',
    description: 'A tiered waterfall in Cateel with a viewing deck and a short trail.',
    category: 'sightseeing',
    lat: 7.73,
    lng: 126.31,
    localTip: 'Go early to avoid the heat.',
  );

  Widget card({
    String? priceLabel,
    bool isFree = false,
    ItineraryStop s = stop,
    VoidCallback? onRemove,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: ReorderableListView(
          onReorder: (_, _) {},
          buildDefaultDragHandles: false,
          children: [
            ItineraryStopCard(
              key: const ValueKey('s'),
              stop: s,
              dragIndex: 0,
              isFocused: false,
              kindLabel: 'Waterfall',
              district: 'Davao Oriental',
              priceLabel: priceLabel,
              isFree: isFree,
              onTapFocus: () {},
              onTogglePin: () {},
              onEdit: () {},
              onRemove: onRemove ?? () {},
            ),
          ],
        ),
      ),
    );
  }

  group('ItineraryStopCard', () {
    test('subtitleFor keeps each part once, in order', () {
      expect(
        ItineraryStopCard.subtitleFor(
          kind: 'Waterfall',
          district: 'Davao Oriental',
          time: '9:00 AM',
        ),
        'Waterfall · Davao Oriental · 9:00 AM',
      );
      expect(
        ItineraryStopCard.subtitleFor(kind: 'Stop', district: 'stop', time: ''),
        'Stop',
      );
    });

    testWidgets('a compact row shows title, one subtitle line and a price', (tester) async {
      await tester.pumpWidget(card(priceLabel: '~₱1,200'));
      expect(find.text('Aliwagwag Falls'), findsOneWidget);
      expect(find.text('Waterfall · Davao Oriental · 9:00 AM'), findsOneWidget);
      expect(find.text('~₱1,200'), findsOneWidget);
      // The details and edit actions stay hidden until the chevron is tapped.
      expect(find.byTooltip('Edit stop'), findsNothing);
      expect(find.textContaining('Go early'), findsNothing);
    });

    testWidgets('no price pill when no price is known', (tester) async {
      await tester.pumpWidget(card());
      expect(find.textContaining('₱'), findsNothing);
      expect(find.text('Free'), findsNothing);
    });

    testWidgets('Free shows only when the card is told so', (tester) async {
      await tester.pumpWidget(card(priceLabel: 'Free', isFree: true));
      expect(find.text('Free'), findsOneWidget);
    });

    testWidgets('the chevron opens the details and the edit actions', (tester) async {
      var removed = 0;
      await tester.pumpWidget(card(onRemove: () => removed++));
      await tester.tap(find.byTooltip('Show details'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Go early'), findsOneWidget);
      expect(find.byTooltip('Edit stop'), findsOneWidget);
      expect(find.byTooltip('Pin stop (keep during AI refine)'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove stop'));
      expect(removed, 1);
      await tester.tap(find.byTooltip('Hide details'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit stop'), findsNothing);
    });

    testWidgets('a very long title and price do not overflow a small phone', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        card(
          s: stop.copyWith(
            title: 'Samal Island Garden City Beach and Cultural Heritage Walk',
          ),
          priceLabel: '~₱1,234,567',
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Day headers on the trip screen', () {
    testWidgets('read DAY N · place and collapse their stops', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      );
      await tester.runAsync(() => repo.initialize());
      final trip = repo.generateCustomTrip(
        destination: 'Mati',
        daysCount: 2,
        vibe: 'Beach',
      );

      await tester.pumpWidget(MaterialApp(home: TripDetailScreen(trip: trip, repo: repo)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text('Day by day'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final header = find.byKey(const ValueKey('day-header-1'));
      expect(header, findsOneWidget);
      expect(
        tester.widget<Text>(find.descendant(of: header, matching: find.byType(Text))).data,
        startsWith('DAY 1'),
      );
      expect(find.text('Add stop'), findsWidgets);

      await tester.tap(find.byTooltip('Hide this day').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Show this day'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
