// When every live weather provider fails, the server sends the last weather it
// saved and marks it is_stale. The app must say so, must not show the old reading
// as the weather now, and must not invent a rain chance the provider did not give.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/weather_models.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/widgets/weather_forecast_card.dart';

Map<String, dynamic> _forecastJson({required bool stale}) => {
      'provider': 'met-no',
      'lat': 7.07,
      'lng': 125.61,
      'is_stale': stale,
      'current': {
        'lat': 7.07,
        'lng': 125.61,
        'temp_c': 29.4,
        'condition': {'main': 'Clouds', 'description': 'partly cloudy'},
        'advisory': 'Weather looks manageable.',
        'is_stale': stale,
      },
      'days': [
        {
          'date': '2026-12-08',
          'temp_min_c': 25.0,
          'temp_max_c': 31.0,
          'temp_avg_c': 28.0,
          'rain_chance_percent': null,
          'condition': {'main': 'Rain', 'description': 'light rain showers'},
          'advisory': 'Wet weather possible.',
        },
      ],
    };

LakbayApiCatalogService _service(Map<String, dynamic> body) => LakbayApiCatalogService(
      baseUrlOverride: 'https://api.lakbay.test/api/v1',
      client: MockClient((req) async => http.Response(jsonEncode(body), 200)),
    );

void main() {
  setUp(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('the forecast keeps is_stale and a missing rain chance stays missing', () async {
    final bundle = await _service(_forecastJson(stale: true))
        .getDetailedWeatherForecast('tok', lat: 7.07, lng: 125.61, days: 2);
    expect(bundle, isNotNull);
    expect(bundle!.isStale, isTrue);
    expect(bundle.days.single.rainChancePercent, isNull);

    final live = await _service(_forecastJson(stale: false))
        .getDetailedWeatherForecast('tok', lat: 7.07, lng: 125.61, days: 2);
    expect(live!.isStale, isFalse);
  });

  test('a saved current reading is not shown as the weather now', () async {
    final stale = {
      'lat': 7.07,
      'lng': 125.61,
      'temp_c': 29.4,
      'condition': {'main': 'Clouds'},
      'advisory': 'ok',
      'is_stale': true,
    };
    expect(
      await _service(stale).getCurrentWeather('tok', lat: 7.07, lng: 125.61),
      isNull,
    );
    expect(
      await _service({...stale, 'is_stale': false})
          .getCurrentWeather('tok', lat: 7.07, lng: 125.61),
      isNotNull,
    );
  });

  Future<void> pumpCard(WidgetTester tester, WeatherForecastBundle bundle) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WeatherForecastCard(
              locationLabel: 'Davao City',
              forecast: bundle,
              temperatureUnit: 'C',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  const current = WeatherCurrent(tempC: 29.4, wmoCode: 2, condition: 'partly cloudy');
  final day = WeatherDayForecast(
    date: DateTime(2026, 12, 8),
    tempMinC: 25,
    tempMaxC: 31,
    tempAvgC: 28,
    wmoCode: 61,
    condition: 'Rain',
  );

  testWidgets('a saved forecast says so and leaves out the old reading', (tester) async {
    await pumpCard(
      tester,
      WeatherForecastBundle(current: current, days: [day], isStale: true),
    );
    expect(find.byKey(const ValueKey('weather-stale-note')), findsOneWidget);
    expect(find.textContaining('may be out of date'), findsOneWidget);
    expect(find.text('29°C'), findsNothing);
    expect(find.textContaining('% rain'), findsNothing);
  });

  testWidgets('a live forecast has no note and shows the reading', (tester) async {
    await pumpCard(tester, WeatherForecastBundle(current: current, days: [day]));
    expect(find.byKey(const ValueKey('weather-stale-note')), findsNothing);
    expect(find.text('29°C'), findsWidgets);
  });
}
