import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/models/weather_models.dart';
import 'package:lakbay_travel/screens/post_auth_setup_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/brand/lakbay_launch_splash.dart';
import 'package:lakbay_travel/widgets/onboarding/animated_ai_chat_showcase.dart';
import 'package:lakbay_travel/widgets/onboarding/davao_hero_carousel.dart';
import 'package:lakbay_travel/widgets/onboarding/kinetic_headline.dart';
import 'package:lakbay_travel/widgets/weather_forecast_card.dart';

const _viewports = <({String label, Size size})>[
  (label: 'compact 360x640', size: Size(360, 640)),
  (label: 'standard 390x844', size: Size(390, 844)),
  (label: 'large 430x932', size: Size(430, 932)),
];

List<ExploreTrip> _samplePlaces() => const [
      ExploreTrip(
        id: 'api_1',
        locale: 'en',
        title: 'Hagimit Falls',
        lat: 7.09,
        lng: 125.71,
        thumbnailUrl: '',
        tag: 'Waterfall',
        district: 'Samal Island',
      ),
      ExploreTrip(
        id: 'api_2',
        locale: 'en',
        title: 'Eden Nature Park',
        lat: 7.02,
        lng: 125.41,
        thumbnailUrl: '',
        tag: 'Highlands',
        district: 'Toril, Davao City',
      ),
    ];

void main() {
  test('formatTemperature formats C and F accurately', () {
    expect(formatTemperature(30, 'C'), '30°C');
    expect(formatTemperature(30, 'F'), '86°F');
    expect(formatTemperature(null, 'C'), '—');
  });

  for (final vp in _viewports) {
    testWidgets('UX redesign components render with zero overflow on ${vp.label}',
        (tester) async {
      tester.view.physicalSize = vp.size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      );

      final forecast = WeatherForecastBundle(
        current: const WeatherCurrent(
          tempC: 30,
          feelsLikeC: 33,
          humidityPercent: 74,
          wmoCode: 1,
          condition: 'Partly cloudy',
          advisory: 'Bring water for midday island hops.',
        ),
        days: [
          WeatherDayForecast(
            date: DateTime(2026, 11, 30),
            tempMinC: 25,
            tempMaxC: 31,
            tempAvgC: 28,
            rainChancePercent: 25,
            wmoCode: 1,
            condition: 'Clouds',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: vp.size,
              disableAnimations: true,
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DavaoHeroCarousel(places: _samplePlaces(), height: 180),
                    const SizedBox(height: 12),
                    const KineticHeadline(textColor: Colors.black87),
                    const SizedBox(height: 12),
                    AnimatedAiChatShowcase(catalogPlaces: _samplePlaces()),
                    const SizedBox(height: 12),
                    WeatherForecastCard(
                      locationLabel: 'Davao City',
                      forecast: forecast,
                      temperatureUnit: 'F',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('86°F'), findsOneWidget);

      // Launch splash renders moving vehicle cleanly on every viewport
      var splashDone = false;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: vp.size, disableAnimations: true),
            child: LakbayLaunchSplash(
              onFinished: () => splashDone = true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 280));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('lakbay-launch-vehicle')), findsOneWidget);
      expect(splashDone, isTrue);

      // resetAccountData clears post-auth setup state so re-login prompts again
      repo.completePostAuthSetup();
      expect(repo.hasCompletedPostAuthSetup, isTrue);
      repo.resetAccountData();
      expect(repo.hasCompletedPostAuthSetup, isFalse);
      expect(repo.needsPostAuthSetup, isFalse);

      // Post-auth setup gate renders cleanly on every viewport
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: vp.size, disableAnimations: true),
            child: PostAuthSetupScreen(repo: repo, onFinished: () {}),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Set your starting point'), findsOneWidget);
    });
  }
}
