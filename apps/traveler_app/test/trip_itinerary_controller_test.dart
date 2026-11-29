import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/services/trip_itinerary_controller.dart';

ItineraryTrip _sampleTrip() {
  return const ItineraryTrip(
    id: 'trip_1',
    title: 'Davao Escape',
    destination: 'Davao Region',
    daysCount: 2,
    centerLat: 7.0731,
    centerLng: 125.6128,
    heroAsset: 'assets/home_backdrops/01-samal-island.jpg',
    vibeTag: 'Coastal',
    overviewText: 'Sample overview',
    bestMonths: 'Dec - May',
    avgTemp: '',
    expertName: 'Lakbay AI',
    expertTip: '',
    flights: [],
    hotels: [],
    days: [
      ItineraryDay(
        dayNumber: 1,
        cityTitle: 'Day 1 • Samal',
        summary: 'Island day',
        lat: 7.09,
        lng: 125.71,
        stops: [
          ItineraryStop(
            time: '08:30 AM',
            title: 'Hagimit Falls',
            description: 'Morning swim',
            category: 'sightseeing',
            costEstimateUsd: 2.0,
            lat: 7.091,
            lng: 125.712,
            destinationId: 10,
            durationMinutes: 90,
          ),
          ItineraryStop(
            time: '12:00 PM',
            title: 'Pier Lunch',
            description: 'Seafood',
            category: 'food',
            costEstimateUsd: 5.0,
            lat: 7.095,
            lng: 125.715,
            durationMinutes: 60,
          ),
        ],
      ),
      ItineraryDay(
        dayNumber: 2,
        cityTitle: 'Day 2 • Davao City',
        summary: 'Highlands',
        lat: 7.07,
        lng: 125.61,
        stops: [
          ItineraryStop(
            time: '09:00 AM',
            title: 'Eden Nature Park',
            description: 'Pine forest walk',
            category: 'sightseeing',
            costEstimateUsd: 6.0,
            lat: 7.02,
            lng: 125.41,
            destinationId: 20,
            durationMinutes: 120,
          ),
        ],
      ),
    ],
  );
}

void main() {
  test('addStop, updateStop, reorder, moveStopToDay, pin, and removeStop', () {
    var trip = _sampleTrip();

    // Add catalog stop to Day 1
    trip = TripItineraryController.addStop(
      trip,
      dayIndex: 0,
      stop: const ItineraryStop(
        time: '03:00 PM',
        title: 'Monfort Bat Sanctuary',
        description: 'Fruit bat cave',
        category: 'sightseeing',
        costEstimateUsd: 3.0,
        lat: 7.16,
        lng: 125.70,
        destinationId: 30,
      ),
    );
    expect(trip.days[0].stops.length, 3);
    expect(trip.backendDestinationIds, [10, 30, 20]);

    // Pin stop 0
    trip = TripItineraryController.toggleStopPin(trip, dayIndex: 0, stopIndex: 0);
    expect(trip.days[0].stops[0].isPinned, isTrue);

    // Reorder inside Day 1 (move index 0 to end -> newIndex 3 in ReorderableListView)
    trip = TripItineraryController.reorderStopInDay(
      trip,
      dayIndex: 0,
      oldIndex: 0,
      newIndex: 3,
    );
    expect(trip.days[0].stops.map((s) => s.title).toList(), [
      'Pier Lunch',
      'Monfort Bat Sanctuary',
      'Hagimit Falls',
    ]);

    // Move stop from Day 1 to Day 2
    trip = TripItineraryController.moveStopToDay(
      trip,
      fromDayIndex: 0,
      stopIndex: 0,
      toDayIndex: 1,
    );
    expect(trip.days[0].stops.length, 2);
    expect(trip.days[1].stops.length, 2);
    expect(trip.days[1].stops.last.title, 'Pier Lunch');

    // Remove last stop allowed
    trip = TripItineraryController.removeStop(trip, dayIndex: 1, stopIndex: 1);
    expect(trip.days[1].stops.length, 1);

    // Payload serialization includes new planner fields
    final payload = TripItineraryController.buildBackendItineraryDaysPayload(trip);
    expect(payload.length, 2);
    final pinnedAct = (payload[0]['activities'] as List).last as Map<String, dynamic>;
    expect(pinnedAct['is_pinned'], isTrue);
    expect(pinnedAct['duration_minutes'], 90);
    expect(pinnedAct['lat'], 7.091);
  });

  test('checklist toggle, add, and remove persist immutably', () {
    var trip = _sampleTrip();
    trip = TripItineraryController.toggleChecklistItem(
      trip,
      itemId: 'default_sunscreen',
      fallbackLabel: 'Sunscreen',
      fallbackCategory: 'Packing',
    );
    expect(trip.checklist.length, 1);
    expect(trip.checklist.first.checked, isTrue);

    trip = TripItineraryController.toggleChecklistItem(
      trip,
      itemId: 'default_sunscreen',
    );
    expect(trip.checklist.first.checked, isFalse);

    trip = TripItineraryController.addChecklistItem(trip, label: 'Dry bag');
    expect(trip.checklist.length, 2);
    final customId = trip.checklist.last.id;
    trip = TripItineraryController.removeChecklistItem(trip, itemId: customId);
    expect(trip.checklist.length, 1);
  });
}
