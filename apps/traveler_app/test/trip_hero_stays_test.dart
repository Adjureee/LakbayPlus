import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/core/trip_share_text.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/trip/trip_hero_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P0.1 (trip detail): cover actions (Photos | Full screen, Share) and the
/// honest Stays & Transit price summary.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HotelOffer hotel(String id, double? php, String? unit) => HotelOffer(
        id: id,
        name: 'Stay $id',
        city: 'Mati',
        pricePhp: php,
        chargingUnit: unit,
        lat: 6.9,
        lng: 126.2,
      );

  group('HotelOffer.nightlyRangePhp', () {
    test('counts only stays the catalog prices per night', () {
      final r = HotelOffer.nightlyRangePhp([
        hotel('a', 1800, 'per_room_per_night'),
        hotel('b', 3200, 'per_room_per_night'),
        hotel('c', 99999, 'per_person'), // other unit: ignored
        hotel('d', null, null), // no price: ignored
      ])!;
      expect(r.min, 1800);
      expect(r.max, 3200);
    });

    test('is null when nothing is priced per night', () {
      expect(HotelOffer.nightlyRangePhp([hotel('a', 500, 'per_person')]), isNull);
      expect(HotelOffer.nightlyRangePhp([hotel('a', null, null)]), isNull);
      expect(HotelOffer.nightlyRangePhp(const []), isNull);
    });
  });

  Future<TravelRepository> repo(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final r = TravelRepository(
      apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
    );
    await tester.runAsync(() => r.initialize());
    addTearDown(r.dispose);
    return r;
  }

  testWidgets('share text carries only the trip, its counts and stop titles',
      (tester) async {
    final r = await repo(tester);
    final trip = r.generateCustomTrip(destination: 'Mati', daysCount: 2, vibe: 'Beach');
    final text = tripShareText(trip);
    expect(text, startsWith(trip.title));
    expect(text, contains('2 days'));
    expect(text, contains('Day 1:'));
    expect(text, contains(trip.days.first.stops.first.title));
    expect(text, endsWith('Planned with Lakbay+'));
    expect(text, isNot(contains('₱')));
  });

  testWidgets('photos never repeat and never include an image-less entry',
      (tester) async {
    final r = await repo(tester);
    final trip = r.generateCustomTrip(destination: 'Mati', daysCount: 2, vibe: 'Beach');
    final photos = TripPhoto.collect(trip, r.catalogPlaceForStop);
    expect(photos, isNotEmpty);
    final ids = photos
        .map((p) => (p.networkUrl?.isNotEmpty ?? false) ? p.networkUrl! : p.assetPath)
        .toList();
    expect(ids.every((id) => id.isNotEmpty), isTrue);
    expect(ids.toSet().length, photos.length);
  });

  testWidgets('the same place matched by several stops is listed once',
      (tester) async {
    final r = await repo(tester);
    final trip = r.generateCustomTrip(destination: 'Mati', daysCount: 2, vibe: 'Beach');
    final place = r.catalogPlaceForStop(trip.days.first.stops.first.title);
    expect(place, isNotNull);
    final photos = TripPhoto.collect(trip, (_) => place);
    final fromPlace = photos.where((p) => p.caption != trip.title).length;
    expect(fromPlace, lessThanOrEqualTo(1));
  });

  group('trip screen', () {
    Future<TravelRepository> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = await repo(tester);
      final trip = r.generateCustomTrip(destination: 'Mati', daysCount: 2, vibe: 'Beach');
      await tester.pumpWidget(MaterialApp(home: TripDetailScreen(trip: trip, repo: r)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return r;
    }

    testWidgets('the cover has Photos, Full screen and Share', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('hero-photos')), findsOneWidget);
      expect(find.byKey(const ValueKey('hero-fullscreen')), findsOneWidget);
      expect(find.byTooltip('Share trip'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Photos opens a viewer that closes again', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('hero-photos')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Close'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Stays & Transit opens without overflow and states honest limits',
        (tester) async {
      await open(tester);
      await tester.tap(find.text('Stays & Transit'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Stays from the Lakbay catalog'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
