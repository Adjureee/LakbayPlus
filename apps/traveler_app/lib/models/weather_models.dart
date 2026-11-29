/// Formats a Celsius reading in either `'C'` or `'F'` cleanly.
String formatTemperature(num? tempC, String unit) {
  if (tempC == null) return '—';
  final normalized = unit.trim().toUpperCase();
  if (normalized == 'F') {
    final f = (tempC * 9 / 5) + 32;
    return '${f.round()}°F';
  }
  return '${tempC.round()}°C';
}

class WeatherCurrent {
  final double tempC;
  final double? feelsLikeC;
  final int? humidityPercent;
  final double? windSpeedMps;
  final double? rain1hMm;
  final int wmoCode;
  final String condition;
  final String? advisory;

  const WeatherCurrent({
    required this.tempC,
    this.feelsLikeC,
    this.humidityPercent,
    this.windSpeedMps,
    this.rain1hMm,
    required this.wmoCode,
    required this.condition,
    this.advisory,
  });
}

class WeatherDayForecast {
  final DateTime date;
  final double tempMinC;
  final double tempMaxC;
  final double tempAvgC;
  final int? rainChancePercent;
  final int wmoCode;
  final String condition;
  final String? advisory;

  const WeatherDayForecast({
    required this.date,
    required this.tempMinC,
    required this.tempMaxC,
    required this.tempAvgC,
    this.rainChancePercent,
    required this.wmoCode,
    required this.condition,
    this.advisory,
  });
}

class WeatherForecastBundle {
  final WeatherCurrent? current;
  final List<WeatherDayForecast> days;

  const WeatherForecastBundle({
    this.current,
    this.days = const [],
  });

  bool get isEmpty => current == null && days.isEmpty;
}
