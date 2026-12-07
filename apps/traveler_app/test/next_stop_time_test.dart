import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/services/trip_itinerary_controller.dart';
import 'package:lakbay_travel/widgets/planner/catalog_stop_picker_sheet.dart';

ItineraryStop _stop(String time, {int? minutes, String title = 'Stop'}) => ItineraryStop(
      time: time,
      title: title,
      description: '',
      category: 'sightseeing',
      costEstimateUsd: 0,
      lat: 7.07,
      lng: 125.61,
      durationMinutes: minutes,
    );

ItineraryDay _day(List<ItineraryStop> stops) => ItineraryDay(
      dayNumber: 1,
      cityTitle: 'Day 1',
      summary: '',
      lat: 7.07,
      lng: 125.61,
      stops: stops,
    );

void main() {
  group('nextStopTime', () {
    String next(List<ItineraryStop> stops) =>
        TripItineraryController.nextStopTime(_day(stops));

    test('starts after the last stop, its stay and the trip there', () {
      // 4:00 PM + 90 min + 30 min travel.
      expect(next([_stop('09:00 AM', minutes: 60), _stop('04:00 PM', minutes: 90)]), '06:00 PM');
    });

    test('rounds up to the next quarter hour', () {
      // 12:00 PM + 50 + 30 = 1:20 PM, shown as 1:30 PM.
      expect(next([_stop('12:00 PM', minutes: 50)]), '01:30 PM');
    });

    test('an empty day starts at 9:00 AM', () {
      expect(next([]), '09:00 AM');
    });

    test('reads 24-hour and lower-case times and skips ones it cannot read', () {
      expect(next([_stop('13:00', minutes: 60), _stop('Sunset', minutes: 60)]), '02:30 PM');
      expect(next([_stop('8:15 am', minutes: 45)]), '09:30 AM');
      expect(next([_stop('Flexible')]), '09:00 AM');
    });

    test('a stop with no stay length counts 90 minutes', () {
      expect(next([_stop('10:00 AM')]), '12:00 PM');
    });

    test('never later than 10:00 PM', () {
      expect(next([_stop('09:00 PM', minutes: 120)]), '10:00 PM');
    });
  });

  testWidgets('a place picked from the catalog starts at the time it is given', (tester) async {
    ItineraryStop? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            picked = await CatalogStopPickerSheet.show(
              context,
              catalog: const [
                ExploreTrip(
                  locale: 'en',
                  id: 'eden',
                  title: 'Eden Nature Park',
                  lat: 7.02,
                  lng: 125.47,
                  thumbnailUrl: '',
                ),
              ],
              dayNumber: 1,
              defaultLat: 7.07,
              defaultLng: 125.61,
              startTime: '06:00 PM',
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();

    expect(picked?.title, 'Eden Nature Park');
    expect(picked?.time, '06:00 PM');
  });

  testWidgets('the custom pin form says where the pin starts', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => CatalogStopPickerSheet.show(
            context,
            catalog: const [],
            dayNumber: 2,
            defaultLat: 7.07,
            defaultLng: 125.61,
            startTime: '09:00 AM',
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Tab).last);
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const ValueKey('custom-pin-location-note'))).data,
      contains("Day 2's area"),
    );
  });
}
