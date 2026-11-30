import '../models/travel_models.dart';

/// Plain-text summary of a trip for the system share sheet. Only what the trip
/// holds: its title, counts and stop titles in order. No prices or details are
/// added that the trip does not carry.
String tripShareText(ItineraryTrip trip) {
  final stops = trip.days.fold<int>(0, (n, d) => n + d.stops.length);
  final b = StringBuffer(trip.title)
    ..writeln()
    ..writeln(
      '${trip.days.length} ${trip.days.length == 1 ? 'day' : 'days'} · '
      '$stops ${stops == 1 ? 'stop' : 'stops'}',
    );
  for (final day in trip.days) {
    if (day.stops.isEmpty) continue;
    b
      ..writeln()
      ..writeln('Day ${day.dayNumber}: ${day.stops.map((s) => s.title).join(' → ')}');
  }
  b
    ..writeln()
    ..write('Planned with Lakbay+');
  return b.toString();
}
