import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/widgets/planner/stop_editor_sheet.dart';

import 'e2e/e2e_harness.dart';

void main() {
  const stop = ItineraryStop(
    time: '08:30 AM',
    title: 'Hagimit Falls',
    description: 'Morning swim',
    category: 'sightseeing',
    costEstimateUsd: 2.0,
    lat: 7.091,
    lng: 125.712,
    durationMinutes: 90,
  );

  Future<(int, ItineraryStop)?> editThenMove(
    WidgetTester tester, {
    required Future<void> Function() edit,
  }) async {
    (int, ItineraryStop)? moved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => StopEditorSheet.show(
            context,
            stop: stop,
            currentDayIndex: 0,
            totalDays: 3,
            onMoveToDay: (day, edited) => moved = (day, edited),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await edit();
    final chip = find.widgetWithText(ActionChip, 'Day 3');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    return moved;
  }

  testWidgets('edits typed before picking a day go with the stop', (tester) async {
    final moved = await editThenMove(tester, edit: () async {
      await tester.enterText(
        find.widgetWithText(TextField, 'Personal notes (booking ref, reminders)'),
        'Bring a towel',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Start time'), '07:00 AM');
    });

    expect(moved, isNotNull);
    expect(moved!.$1, 2);
    expect(moved.$2.notes, 'Bring a towel');
    expect(moved.$2.time, '07:00 AM');
    expect(moved.$2.title, 'Hagimit Falls');
    expect(find.byType(StopEditorSheet), findsNothing);
  });

  testWidgets('a cleared name keeps the stop its old name when it moves', (tester) async {
    final moved = await editThenMove(tester, edit: () async {
      await tester.enterText(find.widgetWithText(TextField, 'Stop name'), '  ');
    });

    expect(moved!.$2.title, 'Hagimit Falls');
  });

  testWidgets('trip detail moves the edited stop and saves both as one change', (tester) async {
    setTestViewport(tester, phoneViewport390x844);
    final trip = buildFiveDayDavaoSamalTrip(backendTripId: null);
    await seedTravelerState(savedTrips: [trip]);
    final repo = createE2eRepository(router: E2eMockRouter());
    await tester.runAsync(() => repo.initialize());

    await tester.pumpWidget(wrapE2eApp(TripDetailScreen(trip: trip, repo: repo)));
    await pumpBounded(tester);
    await tester.tap(find.text('Day by day'));
    await pumpBounded(tester);

    final firstStop = trip.days[0].stops[0];
    // The card's buttons sit inside the tab's own scroll view, which the test cannot
    // bring on screen, so press them directly.
    void press(String tooltip) => tester
        .widget<IconButton>(find.byWidgetPredicate((w) => w is IconButton && w.tooltip == tooltip).first)
        .onPressed!();
    press('Show details');
    await pumpBounded(tester);
    press('Edit stop');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Personal notes (booking ref, reminders)'),
      'Bring a towel',
    );
    final chip = find.widgetWithText(ActionChip, 'Day 3');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await pumpBounded(tester);

    final saved = repo.savedTrips.firstWhere((t) => t.id == trip.id);
    expect(saved.days[0].stops.map((s) => s.title), isNot(contains(firstStop.title)));
    expect(saved.days[2].stops.last.title, firstStop.title);
    expect(saved.days[2].stops.last.notes, 'Bring a towel');
    expect(find.textContaining('Moved "${firstStop.title}" to Day 3.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
