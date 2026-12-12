part of '../lakbay_api_catalog_service.dart';

mixin _WeatherApiMixin on _LakbayApiBase {
  Future<http.Response> _getWeatherUri(String? accessToken, Uri uri) {
    final token = (accessToken ?? '').trim();
    if (token.isNotEmpty) {
      return _sendAuthorized(
        token,
        (tok) => _client
            .get(uri, headers: _authHeaders(tok, json: false))
            .timeout(const Duration(seconds: 8)),
      );
    }
    return _client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 8));
  }

  Future<({int tempC, int wmoCode, String condition})?> getCurrentWeather(
    String? accessToken, {
    required double lat,
    required double lng,
  }) async {
    final base = _base;
    if (base.isEmpty) return null;
    try {
      final res = await _getWeatherUri(
        accessToken,
        Uri.parse('$base/weather/current?lat=$lat&lng=$lng'),
      );
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      // A saved reading is not the weather now, and this short form has no room
      // to say so: treat it as unavailable.
      if (decoded['is_stale'] == true) return null;
      final temp = (decoded['temp_c'] as num?)?.round();
      final cond = decoded['condition'] as Map<String, dynamic>? ?? const {};
      final owCode = (cond['code'] as num?)?.toInt();
      final main = (cond['main'] ?? '').toString();
      if (temp == null) return null;
      return (
        tempC: temp,
        wmoCode: _openWeatherCodeToWmo(owCode),
        condition: main,
      );
    } catch (_) {
      return null;
    }
  }

  /// The server's forecast (up to 16 days ahead via Open-Meteo / OpenWeather),
  /// or an empty list when unavailable. Nothing is guessed beyond the window.
  Future<List<({DateTime date, int tempC, int wmoCode, String condition})>>
      getWeatherForecast(
    String? accessToken, {
    required double lat,
    required double lng,
    int days = 16,
  }) async {
    final base = _base;
    if (base.isEmpty) return const [];
    try {
      final res = await _getWeatherUri(
        accessToken,
        Uri.parse('$base/weather/forecast?lat=$lat&lng=$lng&days=${days.clamp(1, 16)}'),
      );
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body);
      final daysList = decoded is Map ? decoded['days'] : null;
      if (daysList is! List) return const [];
      final result =
          <({DateTime date, int tempC, int wmoCode, String condition})>[];
      for (final raw in daysList) {
        if (raw is! Map) continue;
        final date = DateTime.tryParse((raw['date'] ?? '').toString());
        final temp = ((raw['temp_avg_c'] ?? raw['temp_max_c']) as num?)?.round();
        if (date == null || temp == null) continue;
        final cond = raw['condition'] is Map ? raw['condition'] as Map : const {};
        result.add((
          date: DateTime(date.year, date.month, date.day),
          tempC: temp,
          wmoCode: _openWeatherCodeToWmo((cond['code'] as num?)?.toInt()),
          condition: (cond['main'] ?? '').toString(),
        ));
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  /// Fetches full current + up to 16-day weather forecast preserving advisories,
  /// rain probability, feels-like temp, humidity, and wind speed.
  Future<WeatherForecastBundle?> getDetailedWeatherForecast(
    String? accessToken, {
    required double lat,
    required double lng,
    int days = 16,
  }) async {
    final base = _base;
    if (base.isEmpty) return null;
    try {
      final res = await _getWeatherUri(
        accessToken,
        Uri.parse('$base/weather/forecast?lat=$lat&lng=$lng&days=${days.clamp(1, 16)}'),
      );
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;

      WeatherCurrent? current;
      final rawCur = decoded['current'];
      if (rawCur is Map<String, dynamic>) {
        final tempC = (rawCur['temp_c'] as num?)?.toDouble();
        if (tempC != null) {
          final cond = rawCur['condition'] is Map
              ? rawCur['condition'] as Map
              : const {};
          current = WeatherCurrent(
            tempC: tempC,
            feelsLikeC: (rawCur['feels_like_c'] as num?)?.toDouble(),
            humidityPercent: (rawCur['humidity_percent'] as num?)?.round(),
            windSpeedMps: (rawCur['wind_speed_mps'] as num?)?.toDouble(),
            rain1hMm: (rawCur['rain_1h_mm'] as num?)?.toDouble(),
            wmoCode: _openWeatherCodeToWmo((cond['code'] as num?)?.toInt()),
            condition: (cond['description'] ?? cond['main'] ?? '').toString(),
            advisory: rawCur['advisory']?.toString(),
          );
        }
      }

      final forecastDays = <WeatherDayForecast>[];
      final rawDays = decoded['days'];
      if (rawDays is List) {
        for (final raw in rawDays) {
          if (raw is! Map) continue;
          final date = DateTime.tryParse((raw['date'] ?? '').toString());
          final avgC = (raw['temp_avg_c'] as num?)?.toDouble();
          final maxC = (raw['temp_max_c'] as num?)?.toDouble() ?? avgC;
          final minC = (raw['temp_min_c'] as num?)?.toDouble() ?? avgC;
          if (date == null || maxC == null || minC == null) continue;
          final cond = raw['condition'] is Map ? raw['condition'] as Map : const {};
          forecastDays.add(
            WeatherDayForecast(
              date: DateTime(date.year, date.month, date.day),
              tempMinC: minC,
              tempMaxC: maxC,
              tempAvgC: avgC ?? ((minC + maxC) / 2),
              rainChancePercent: (raw['rain_chance_percent'] as num?)?.round(),
              wmoCode: _openWeatherCodeToWmo((cond['code'] as num?)?.toInt()),
              condition: (cond['main'] ?? '').toString(),
              advisory: raw['advisory']?.toString(),
            ),
          );
        }
      }

      final bundle = WeatherForecastBundle(
        current: current,
        days: forecastDays,
        isStale: decoded['is_stale'] == true,
      );
      return bundle.isEmpty ? null : bundle;
    } catch (_) {
      return null;
    }
  }

  /// Fetches live USD FX rates for PHP, EUR, GBP, AUD, and JPY from Open ER-API.
  Future<Map<String, double>?> fetchLiveUsdRates() async {
    try {
      final res = await _client
          .get(Uri.parse('https://open.er-api.com/v6/latest/USD'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final rates = decoded['rates'] as Map<String, dynamic>? ?? const {};
      const supported = ['PHP', 'USD', 'EUR', 'GBP', 'AUD', 'JPY'];
      final parsed = <String, double>{};
      for (final code in supported) {
        final v = _toDouble(rates[code]);
        if (v != null && v > 0) parsed[code] = v;
      }
      return parsed.containsKey('PHP') ? parsed : null;
    } catch (_) {
      return null;
    }
  }
}
