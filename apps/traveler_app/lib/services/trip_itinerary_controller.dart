import '../models/travel_models.dart';

/// Pure immutable trip-planner mutations and backend payload builders.
/// Keeps itinerary editing, reordering, moving across days, pinning, and
/// checklist updates isolated from UI screens and the main repository monolith.
class TripItineraryController {
  const TripItineraryController._();

  static ItineraryTrip addStop(
    ItineraryTrip trip, {
    required int dayIndex,
    required ItineraryStop stop,
  }) {
    if (dayIndex < 0 || dayIndex >= trip.days.length) return trip;
    final nextDays = List<ItineraryDay>.from(trip.days);
    final target = nextDays[dayIndex];
    nextDays[dayIndex] = target.copyWith(
      stops: [...target.stops, stop],
    );
    return _recomputeTrip(trip, nextDays);
  }

  static ItineraryTrip updateStop(
    ItineraryTrip trip, {
    required int dayIndex,
    required int stopIndex,
    required ItineraryStop updatedStop,
  }) {
    if (dayIndex < 0 || dayIndex >= trip.days.length) return trip;
    final target = trip.days[dayIndex];
    if (stopIndex < 0 || stopIndex >= target.stops.length) return trip;

    final nextStops = List<ItineraryStop>.from(target.stops);
    nextStops[stopIndex] = updatedStop;
    final nextDays = List<ItineraryDay>.from(trip.days);
    nextDays[dayIndex] = target.copyWith(stops: nextStops);
    return _recomputeTrip(trip, nextDays);
  }

  static ItineraryTrip removeStop(
    ItineraryTrip trip, {
    required int dayIndex,
    required int stopIndex,
  }) {
    if (dayIndex < 0 || dayIndex >= trip.days.length) return trip;
    final target = trip.days[dayIndex];
    if (stopIndex < 0 || stopIndex >= target.stops.length) return trip;

    final nextStops = List<ItineraryStop>.from(target.stops)
      ..removeAt(stopIndex);
    final nextDays = List<ItineraryDay>.from(trip.days);
    nextDays[dayIndex] = target.copyWith(stops: nextStops);
    return _recomputeTrip(trip, nextDays);
  }

  static ItineraryTrip reorderStopInDay(
    ItineraryTrip trip, {
    required int dayIndex,
    required int oldIndex,
    required int newIndex,
  }) {
    if (dayIndex < 0 || dayIndex >= trip.days.length) return trip;
    final target = trip.days[dayIndex];
    if (oldIndex < 0 || oldIndex >= target.stops.length) return trip;

    var adjustedNew = newIndex;
    if (oldIndex < adjustedNew) adjustedNew -= 1;
    if (adjustedNew < 0 || adjustedNew >= target.stops.length) return trip;
    if (oldIndex == adjustedNew) return trip;

    final nextStops = List<ItineraryStop>.from(target.stops);
    final moved = nextStops.removeAt(oldIndex);
    nextStops.insert(adjustedNew, moved);

    final nextDays = List<ItineraryDay>.from(trip.days);
    nextDays[dayIndex] = target.copyWith(stops: nextStops);
    return _recomputeTrip(trip, nextDays);
  }

  static ItineraryTrip moveStopToDay(
    ItineraryTrip trip, {
    required int fromDayIndex,
    required int stopIndex,
    required int toDayIndex,
  }) {
    if (fromDayIndex == toDayIndex) return trip;
    if (fromDayIndex < 0 || fromDayIndex >= trip.days.length) return trip;
    if (toDayIndex < 0 || toDayIndex >= trip.days.length) return trip;

    final sourceDay = trip.days[fromDayIndex];
    if (stopIndex < 0 || stopIndex >= sourceDay.stops.length) return trip;

    final sourceStops = List<ItineraryStop>.from(sourceDay.stops);
    final moved = sourceStops.removeAt(stopIndex);

    final destDay = trip.days[toDayIndex];
    final destStops = [...destDay.stops, moved];

    final nextDays = List<ItineraryDay>.from(trip.days);
    nextDays[fromDayIndex] = sourceDay.copyWith(stops: sourceStops);
    nextDays[toDayIndex] = destDay.copyWith(stops: destStops);
    return _recomputeTrip(trip, nextDays);
  }

  static ItineraryTrip toggleStopPin(
    ItineraryTrip trip, {
    required int dayIndex,
    required int stopIndex,
  }) {
    if (dayIndex < 0 || dayIndex >= trip.days.length) return trip;
    final target = trip.days[dayIndex];
    if (stopIndex < 0 || stopIndex >= target.stops.length) return trip;

    final stop = target.stops[stopIndex];
    return updateStop(
      trip,
      dayIndex: dayIndex,
      stopIndex: stopIndex,
      updatedStop: stop.copyWith(isPinned: !stop.isPinned),
    );
  }

  static ItineraryTrip toggleChecklistItem(
    ItineraryTrip trip, {
    required String itemId,
    String? fallbackLabel,
    String? fallbackCategory,
  }) {
    final existing = trip.checklist;
    final idx = existing.indexWhere((c) => c.id == itemId);
    if (idx >= 0) {
      final next = List<TripChecklistItem>.from(existing);
      next[idx] = next[idx].copyWith(checked: !next[idx].checked);
      return trip.copyWith(checklist: next);
    }
    if (fallbackLabel == null || fallbackLabel.trim().isEmpty) return trip;
    return trip.copyWith(
      checklist: [
        ...existing,
        TripChecklistItem(
          id: itemId,
          label: fallbackLabel.trim(),
          category: fallbackCategory,
          checked: true,
        ),
      ],
    );
  }

  static ItineraryTrip addChecklistItem(
    ItineraryTrip trip, {
    required String label,
    String? category,
  }) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return trip;
    final id = 'item-${DateTime.now().microsecondsSinceEpoch}';
    return trip.copyWith(
      checklist: [
        ...trip.checklist,
        TripChecklistItem(
          id: id,
          label: trimmed,
          category: category,
          checked: false,
        ),
      ],
    );
  }

  static ItineraryTrip removeChecklistItem(
    ItineraryTrip trip, {
    required String itemId,
  }) {
    return trip.copyWith(
      checklist: trip.checklist.where((c) => c.id != itemId).toList(),
    );
  }

  /// Builds the `itinerary_days` JSON payload for `PUT /api/v1/trips/{id}/itinerary`.
  static List<Map<String, dynamic>> buildBackendItineraryDaysPayload(
    ItineraryTrip trip, {
    double phpPerUsd = 57.0,
  }) {
    return [
      for (var dIdx = 0; dIdx < trip.days.length; dIdx++)
        {
          'day_number': trip.days[dIdx].dayNumber > 0
              ? trip.days[dIdx].dayNumber
              : dIdx + 1,
          'title': trip.days[dIdx].cityTitle.trim().isNotEmpty
              ? trip.days[dIdx].cityTitle.trim()
              : 'Day ${dIdx + 1}',
          if (trip.days[dIdx].summary.trim().isNotEmpty)
            'summary': trip.days[dIdx].summary.trim(),
          'activities': [
            for (var sIdx = 0; sIdx < trip.days[dIdx].stops.length; sIdx++)
              _stopToBackendActivity(
                trip.days[dIdx].stops[sIdx],
                order: sIdx + 1,
                phpPerUsd: phpPerUsd,
              ),
          ],
        },
    ];
  }

  static Map<String, dynamic> _stopToBackendActivity(
    ItineraryStop stop, {
    required int order,
    required double phpPerUsd,
  }) {
    final estimatedPhp = (stop.costEstimateUsd * phpPerUsd).clamp(0.0, 9999999.0);
    final rawTime = stop.time.trim();
    final safeTime = rawTime.length > 20 ? rawTime.substring(0, 20) : rawTime;
    return {
      'activity_order': order,
      if (safeTime.isNotEmpty) 'time': safeTime,
      'title': stop.title.trim().isNotEmpty ? stop.title.trim() : 'Stop $order',
      if (stop.description.trim().isNotEmpty)
        'description': stop.description.trim(),
      if (stop.destinationId != null && stop.destinationId! >= 1)
        'destination_id': stop.destinationId,
      'estimated_cost': estimatedPhp.toStringAsFixed(2),
      if (stop.notes != null && stop.notes!.trim().isNotEmpty)
        'notes': stop.notes!.trim(),
      if (stop.durationMinutes != null && stop.durationMinutes! >= 5)
        'duration_minutes': stop.durationMinutes!.clamp(5, 1440),
      if (stop.category.trim().isNotEmpty)
        'category': stop.category.trim().length > 50
            ? stop.category.trim().substring(0, 50)
            : stop.category.trim(),
      'lat': stop.lat,
      'lng': stop.lng,
      if (stop.whyThisFits != null && stop.whyThisFits!.trim().isNotEmpty)
        'why_this_fits': stop.whyThisFits!.trim().length > 300
            ? stop.whyThisFits!.trim().substring(0, 300)
            : stop.whyThisFits!.trim(),
      if (stop.localTip != null && stop.localTip!.trim().isNotEmpty)
        'local_tip': stop.localTip!.trim().length > 300
            ? stop.localTip!.trim().substring(0, 300)
            : stop.localTip!.trim(),
      'is_pinned': stop.isPinned,
    };
  }

  static ItineraryTrip _recomputeTrip(
    ItineraryTrip trip,
    List<ItineraryDay> nextDays,
  ) {
    final orderedDestIds = <int>[];
    final seen = <int>{};
    for (final day in nextDays) {
      for (final stop in day.stops) {
        final id = stop.destinationId;
        if (id != null && id > 0 && seen.add(id)) {
          orderedDestIds.add(id);
        }
      }
    }
    return trip.copyWith(
      days: nextDays,
      daysCount: nextDays.length,
      backendDestinationIds: orderedDestIds.isNotEmpty
          ? orderedDestIds
          : trip.backendDestinationIds,
    );
  }
}
