import '../models/travel_models.dart';

/// Where a saved trip sits for the My Trips filters.
enum TripBucket { upcoming, planning, past }

/// What state a saved trip is in, derived only from what the trip records: its
/// saved status, its dates and whether it was made by the AI planner. A trip with
/// no dates is "Planning", never "Upcoming"; a trip whose dates have passed is
/// "Past" even if nobody marked it completed.
class TripStatus {
  TripStatus._();

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static bool _looksLikePlan(ItineraryTrip t) =>
      t.id.startsWith('ai_trip_') ||
      t.id.startsWith('ai_opt_') ||
      t.id.startsWith('multi_') ||
      t.backendStatus == 'planning' ||
      t.backendStatus == 'draft';

  /// The last day of the trip, from its end date or its start date and length.
  static DateTime? lastDay(ItineraryTrip t) {
    final end = t.endDate;
    if (end != null) return _day(end);
    final start = t.startDate;
    if (start == null) return null;
    final s = _day(start);
    return DateTime(s.year, s.month, s.day + (t.daysCount > 0 ? t.daysCount - 1 : 0));
  }

  static bool isPast(ItineraryTrip t, {DateTime? now}) {
    if (t.isCompleted || t.isArchived) return true;
    final last = lastDay(t);
    return last != null && last.isBefore(_day(now ?? DateTime.now()));
  }

  static bool isOngoing(ItineraryTrip t, {DateTime? now}) =>
      !isPast(t, now: now) && t.backendStatus == 'ongoing';

  static TripBucket bucketOf(ItineraryTrip t, {DateTime? now}) {
    if (isPast(t, now: now)) return TripBucket.past;
    if (isOngoing(t, now: now)) return TripBucket.upcoming;
    if (t.startDate == null || _looksLikePlan(t)) return TripBucket.planning;
    return TripBucket.upcoming;
  }

  /// The word on a trip row.
  static String labelOf(ItineraryTrip t, {DateTime? now}) {
    if (t.isCompleted) return 'Completed';
    if (t.isArchived) return 'Archived';
    if (isPast(t, now: now)) return 'Ended';
    if (isOngoing(t, now: now)) return 'Ongoing';
    return bucketOf(t, now: now) == TripBucket.planning ? 'Planning' : 'Upcoming';
  }

  /// The one trip to feature: the one under way, else the soonest to start, else
  /// the newest plan. [trips] is newest first, as saved. Past trips never lead.
  static ItineraryTrip? featured(List<ItineraryTrip> trips, {DateTime? now}) {
    for (final t in trips) {
      if (isOngoing(t, now: now)) return t;
    }
    ItineraryTrip? soonest;
    for (final t in trips) {
      if (bucketOf(t, now: now) != TripBucket.upcoming || t.startDate == null) continue;
      if (soonest == null || t.startDate!.isBefore(soonest.startDate!)) soonest = t;
    }
    if (soonest != null) return soonest;
    for (final t in trips) {
      if (bucketOf(t, now: now) == TripBucket.planning) return t;
    }
    return null;
  }

  /// The order of the My Trips list: under way first, then the soonest to start,
  /// then plans without dates (newest first, as saved), then past trips with the
  /// most recent first. [trips] is newest first, as saved; ties keep that order.
  static List<ItineraryTrip> inListOrder(List<ItineraryTrip> trips, {DateTime? now}) {
    int rank(ItineraryTrip t) {
      if (isOngoing(t, now: now)) return 0;
      return switch (bucketOf(t, now: now)) {
        TripBucket.upcoming => 1,
        TripBucket.planning => 2,
        TripBucket.past => 3,
      };
    }

    int byDate(ItineraryTrip a, ItineraryTrip b) {
      switch (rank(a)) {
        case 1:
          final x = a.startDate, y = b.startDate;
          if (x != null && y != null) return x.compareTo(y);
        case 3:
          final x = lastDay(a), y = lastDay(b);
          if (x != null && y != null) return y.compareTo(x);
      }
      return 0;
    }

    final indexed = [for (var i = 0; i < trips.length; i++) (i, trips[i])];
    indexed.sort((a, b) {
      final byRank = rank(a.$2).compareTo(rank(b.$2));
      if (byRank != 0) return byRank;
      final dated = byDate(a.$2, b.$2);
      return dated != 0 ? dated : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  /// Stops actually in the plan, counted once each. An empty day adds none.
  static int stopCount(ItineraryTrip t) =>
      t.days.fold<int>(0, (n, d) => n + d.stops.length);

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// "Dec 8–10", "Dec 28 – Jan 2", "Dec 8", or null when the start is unknown.
  static String? datesLabel(DateTime? start, DateTime? end) {
    if (start == null) return null;
    final s = _day(start);
    final e = end == null ? s : _day(end);
    final from = '${_months[s.month - 1]} ${s.day}';
    if (e.isAtSameMomentAs(s) || e.isBefore(s)) return from;
    if (e.month == s.month && e.year == s.year) return '$from–${e.day}';
    return '$from – ${_months[e.month - 1]} ${e.day}';
  }
}
