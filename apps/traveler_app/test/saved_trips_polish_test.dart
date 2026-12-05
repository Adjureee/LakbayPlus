import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/core/day_labels.dart';
import 'package:lakbay_travel/core/trip_status.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/my_trips_screen.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P2 (saved trips): filters, the featured trip and the borderless rows.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 1, 10);
  // Built on first use, inside a test: creating it here would need an HTTP client too early.
  TravelRepository? cached;
  TravelRepository repo() => cached ??= TravelRepository();

  ItineraryTrip trip(
    String id, {
    DateTime? start,
    DateTime? end,
    String status = 'planned',
    int days = 2,
  }) {
    return repo()
        .generateCustomTrip(id: id, title: id, destination: 'Mati', daysCount: days, vibe: 'Beach')
        .copyWith(startDate: start, endDate: end, backendStatus: status);
  }

  group('TripStatus', () {
    test('a trip with no dates is Planning, a dated future trip is Upcoming', () {
      expect(TripStatus.bucketOf(trip('a'), now: now), TripBucket.planning);
      expect(TripStatus.labelOf(trip('a'), now: now), 'Planning');
      final dated = trip('b', start: DateTime(2026, 12, 10), end: DateTime(2026, 12, 12));
      expect(TripStatus.bucketOf(dated, now: now), TripBucket.upcoming);
      expect(TripStatus.labelOf(dated, now: now), 'Upcoming');
    });

    test('dates that passed make a trip Past even if nobody marked it completed', () {
      final ended = trip('c', start: DateTime(2026, 11, 1), end: DateTime(2026, 11, 3));
      expect(TripStatus.bucketOf(ended, now: now), TripBucket.past);
      expect(TripStatus.labelOf(ended, now: now), 'Ended');
      // No end date: the last day is the start plus the length.
      final open = trip('d', start: DateTime(2026, 11, 28), days: 3);
      expect(TripStatus.isPast(open, now: now), isTrue); // last day Nov 30
      final still = trip('e', start: DateTime(2026, 11, 30), days: 3);
      expect(TripStatus.isPast(still, now: now), isFalse); // last day Dec 2
    });

    test('completed and archived are Past with their own words', () {
      expect(TripStatus.labelOf(trip('f', status: 'completed'), now: now), 'Completed');
      expect(TripStatus.labelOf(trip('g', status: 'archived'), now: now), 'Archived');
      expect(TripStatus.bucketOf(trip('f', status: 'completed'), now: now), TripBucket.past);
    });

    test('ongoing counts as Upcoming and leads', () {
      final live = trip('h', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 3), status: 'ongoing');
      expect(TripStatus.labelOf(live, now: now), 'Ongoing');
      expect(TripStatus.bucketOf(live, now: now), TripBucket.upcoming);
    });

    test('featured: under way, else soonest, else newest plan, never a past trip', () {
      final later = trip('later', start: DateTime(2026, 12, 20));
      final soon = trip('soon', start: DateTime(2026, 12, 5));
      final plan = trip('plan');
      final old = trip('old', start: DateTime(2026, 10, 1), end: DateTime(2026, 10, 2));
      final live = trip('live', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2), status: 'ongoing');
      expect(TripStatus.featured([old, plan, later, soon], now: now)!.id, 'soon');
      expect(TripStatus.featured([old, plan], now: now)!.id, 'plan');
      expect(TripStatus.featured([old], now: now), isNull);
      expect(TripStatus.featured([later, live, soon], now: now)!.id, 'live');
    });

    test('the list runs under way, soonest first, plans, then past with the latest first', () {
      final later = trip('later', start: DateTime(2026, 12, 20));
      final soon = trip('soon', start: DateTime(2026, 12, 5));
      final newPlan = trip('new-plan');
      final olderPlan = trip('older-plan');
      final longAgo = trip('long-ago', start: DateTime(2026, 9, 1), end: DateTime(2026, 9, 2));
      final lastMonth = trip('last-month', start: DateTime(2026, 11, 1), end: DateTime(2026, 11, 3));
      final live = trip('live', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2), status: 'ongoing');
      // Saved order is newest first, so this is how My Trips used to show them.
      final saved = [newPlan, longAgo, later, olderPlan, lastMonth, live, soon];

      final ids = TripStatus.inListOrder(saved, now: now).map((t) => t.id).toList();

      expect(ids, ['live', 'soon', 'later', 'new-plan', 'older-plan', 'last-month', 'long-ago']);
    });

    test('counts say "1 stop", never "1 stops"', () {
      expect(DayLabels.countOf(1, 'stop'), '1 stop');
      expect(DayLabels.countOf(0, 'stop'), '0 stops');
      expect(DayLabels.countOf(3, 'place'), '3 places');
    });

    test('datesLabel is short and honest about unknown dates', () {
      expect(TripStatus.datesLabel(null, null), isNull);
      expect(TripStatus.datesLabel(DateTime(2026, 12, 8), null), 'Dec 8');
      expect(TripStatus.datesLabel(DateTime(2026, 12, 8), DateTime(2026, 12, 8)), 'Dec 8');
      expect(TripStatus.datesLabel(DateTime(2026, 12, 8), DateTime(2026, 12, 10)), 'Dec 8–10');
      expect(TripStatus.datesLabel(DateTime(2026, 12, 28), DateTime(2027, 1, 2)), 'Dec 28 – Jan 2');
    });

    test('stopCount counts real stops, and an empty day adds none', () {
      final t = trip('s');
      expect(TripStatus.stopCount(t), t.days.fold<int>(0, (n, d) => n + d.stops.length));
    });
  });

  group('MyTripsScreen', () {
    setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

    Future<TravelRepository> saved(List<ItineraryTrip Function(TravelRepository)> make) async {
      SharedPreferences.setMockInitialValues({});
      final r = TravelRepository();
      for (final m in make.reversed) {
        r.saveTripToMyTrips(m(r));
      }
      return r;
    }

    ItineraryTrip build(TravelRepository r, String id, {DateTime? start, DateTime? end, String status = 'planned'}) =>
        r
            .generateCustomTrip(id: id, title: id, destination: 'Mati', daysCount: 2, vibe: 'Beach')
            .copyWith(startDate: start, endDate: end, backendStatus: status);

    testWidgets('the chips read All, Upcoming, Planning, Past', (tester) async {
      final r = await saved([(r) => build(r, 'Trip A')]);
      await tester.pumpWidget(MaterialApp(home: MyTripsScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));
      for (final label in ['All', 'Upcoming', 'Planning', 'Past']) {
        expect(find.widgetWithText(ChoiceChip, label), findsOneWidget, reason: label);
      }
      expect(find.widgetWithText(ChoiceChip, 'Planned'), findsNothing);
    });

    testWidgets('rows are borderless and read Status · Dates · Stops', (tester) async {
      final soon = DateTime.now().add(const Duration(days: 10));
      final r = await saved([
        (r) => build(r, 'Hero Trip', start: soon.add(const Duration(days: 5))),
        (r) => build(r, 'Row Trip', start: soon, end: soon.add(const Duration(days: 1))),
      ]);
      await tester.pumpWidget(MaterialApp(home: MyTripsScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));

      // "Row Trip" starts first, so it is the featured trip and "Hero Trip" is a row.
      expect(find.text('Hero Trip'), findsOneWidget);
      final row = find.textContaining('Upcoming · ');
      expect(row, findsOneWidget);
      final text = tester.widget<Text>(row);
      expect(text.textSpan!.toPlainText(), matches(RegExp(r'^Upcoming · [A-Z][a-z]{2} \d+ · \d+ stops?')));
    });

    testWidgets('Past shows an ended trip that nobody marked completed', (tester) async {
      final past = DateTime.now().subtract(const Duration(days: 20));
      final r = await saved([
        (r) => build(r, 'Old Trip', start: past, end: past.add(const Duration(days: 1))),
        (r) => build(r, 'New Plan'),
      ]);
      await tester.pumpWidget(MaterialApp(home: MyTripsScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.widgetWithText(ChoiceChip, 'Past'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Old Trip'), findsOneWidget);
      expect(find.text('New Plan'), findsNothing);
      expect(find.textContaining('Ended · '), findsOneWidget);
    });

    testWidgets('does not overflow a very small phone', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = await saved([
        (r) => build(r, 'A very long saved trip title that should wrap or ellipsize safely', start: DateTime.now().add(const Duration(days: 3))),
        (r) => build(r, 'Second trip with another rather long name for the list row'),
      ]);
      await tester.pumpWidget(MaterialApp(home: MyTripsScreen(repo: r)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });
  });
}
