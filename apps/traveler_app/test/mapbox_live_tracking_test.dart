import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/location_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/explore/explore_map_split_view.dart';
import 'package:lakbay_travel/widgets/lakbay_mapbox_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'previewRoute preserves street geometry for public_transport even with is_estimated=true',
    () async {
      final catalog = LakbayApiCatalogService(
        baseUrlOverride: 'https://lakbay.test/api/v1',
        client: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'travel_mode': 'public_transport',
              'route_provider': 'osrm',
              'is_estimated': true,
              'total_distance_km': 5.2,
              'total_duration_minutes': 14,
              'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
              'stops': [],
              'legs': [],
              'segments': [
                {
                  'order': 1,
                  'mode': 'road',
                  'from_name': 'Stop A',
                  'to_name': 'Stop B',
                  'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
                  'is_estimated': false,
                },
              ],
              'warnings': [],
              'sea_crossings': [],
            }),
            200,
          );
        }),
      );

      final result = await catalog.previewRoute(
        'test-token',
        destinationIds: const [1, 2],
        travelMode: 'public_transport',
      );
      expect(result, isNotNull);
      expect(result!.isEstimated, isTrue);
      expect(result.geometryPoints.length, greaterThanOrEqualTo(3));
      expect(result.segments.single.isEstimated, isFalse);
    },
  );

  test('previewRoute keeps haversine / stored_transportation_estimate unrouted', () async {
    final catalog = LakbayApiCatalogService(
      baseUrlOverride: 'https://lakbay.test/api/v1',
      client: MockClient((request) async {
        return http.Response(
          jsonEncode({
            'travel_mode': 'public_transport',
            'route_provider': 'stored_transportation_estimate',
            'is_estimated': true,
            'total_distance_km': 5.2,
            'total_duration_minutes': 20,
            'polyline': null,
            'stops': [],
            'legs': [],
            'segments': [
              {
                'order': 1,
                'mode': 'unrouted',
                'from_name': 'Stop A',
                'to_name': 'Stop B',
                'polyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
                'is_estimated': true,
              },
            ],
            'warnings': [],
            'sea_crossings': [],
          }),
          200,
        );
      }),
    );

    final result = await catalog.previewRoute(
      'test-token',
      destinationIds: const [1, 2],
      travelMode: 'public_transport',
    );
    expect(result, isNotNull);
    expect(result!.geometryPoints, isEmpty);
    expect(result.segments.single.isEstimated, isTrue);
  });

  test('TravelRepository synthesizes heading bearing when GPS moves >= 3m', () async {
    SharedPreferences.setMockInitialValues({});
    final gps = StreamController<LivePosition>.broadcast();
    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      locationService: LocationService(customPositionStream: () => gps.stream),
    );
    await repo.initialize();
    addTearDown(() => gps.close());

    await repo.startLiveTracking(navigation: true);
    gps.add(
      LivePosition(
        lat: 7.0700,
        lng: 125.6000,
        accuracyMeters: 5,
        headingDegrees: null,
        timestamp: DateTime(2026, 12, 4, 10, 0, 0),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(repo.livePosition!.headingDegrees, isNull);

    // Move ~110m east: bearing should resolve near 90° (due east).
    gps.add(
      LivePosition(
        lat: 7.0700,
        lng: 125.6010,
        accuracyMeters: 5,
        headingDegrees: null,
        timestamp: DateTime(2026, 12, 4, 10, 0, 2),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(repo.livePosition!.headingDegrees, closeTo(90.0, 1.5));
  });

  testWidgets('Discover ExploreMapSplitView streams live location, breadcrumb, and follow mode', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final gps = StreamController<LivePosition>.broadcast();
    final repo = TravelRepository(
      apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      locationService: LocationService(customPositionStream: () => gps.stream),
    );
    await tester.runAsync(repo.initialize);
    addTearDown(() => gps.close());

    final places = [
      const ExploreTrip(
        locale: 'en',
        id: 'p1',
        title: "People's Park",
        days: 1,
        district: 'Davao City',
        tag: 'park',
        thumbnailUrl: '',
        lat: 7.0722,
        lng: 125.6095,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExploreMapSplitView(
            repo: repo,
            places: places,
            selectedPlace: places.first,
            onSelectPlace: (_) {},
            onOpenPlace: (_) {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(repo.isLiveTracking, isTrue);

    gps.add(
      LivePosition(
        lat: 7.0700,
        lng: 125.6000,
        accuracyMeters: 8,
        timestamp: DateTime(2026, 12, 4, 10, 0, 0),
      ),
    );
    gps.add(
      LivePosition(
        lat: 7.0710,
        lng: 125.6020,
        accuracyMeters: 8,
        timestamp: DateTime(2026, 12, 4, 10, 0, 2),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    final mapWidget = tester.widget<LakbayMapboxMap>(find.byType(LakbayMapboxMap));
    expect(mapWidget.livePosition, isNotNull);
    expect(mapWidget.liveBreadcrumb.length, greaterThanOrEqualTo(2));

    await tester.tap(find.byTooltip('Follow my live location'));
    await tester.pump(const Duration(milliseconds: 500));
    final followed = tester.widget<LakbayMapboxMap>(find.byType(LakbayMapboxMap));
    expect(followed.followUser, isTrue);
  });
}
