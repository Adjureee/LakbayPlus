import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/my_trips_screen.dart';
import 'package:lakbay_travel/services/ai_chat_chip_helper.dart';
import 'package:lakbay_travel/services/lakbay_ai_service.dart';
import 'package:lakbay_travel/services/notification_routing.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/theme/lakbay_theme.dart';
import 'package:lakbay_travel/widgets/brand/lakbay_launch_splash.dart';
import 'package:lakbay_travel/widgets/destination_memories_gallery.dart';
import 'package:lakbay_travel/widgets/route_trail.dart';

void main() {
  test('notification routing maps budget_warning and budget_exceeded to budget', () {
    expect(targetManagementSheetForNotification('budget_warning'), 'budget');
    expect(targetManagementSheetForNotification('budget_exceeded'), 'budget');
  });

  test('AiGeneratedActivity keeps null estimatedCostPhp nullable (never coerced to 0)', () {
    const act = AiGeneratedActivity(
      time: '09:00 AM',
      title: 'Eden Nature Park',
      description: 'Mountain park',
    );
    expect(act.estimatedCostPhp, isNull);
  });

  test('TripMemoryItem defaults isPublic to false and PublicDestinationMemory parses safely', () {
    final mem = TripMemoryItem.fromJson({
      'trip_memory_id': 1,
      'trip_id': 9,
      'uploaded_by_full_name': 'Ana',
      'image_url': 'https://res.cloudinary.com/demo/image/upload/v1/a.jpg',
      'created_at': '2026-11-29T10:00:00Z',
    });
    expect(mem.isPublic, isFalse);

    final pub = PublicDestinationMemory.fromJson({
      'trip_memory_id': 2,
      'destination_id': 15,
      'image_url': 'https://res.cloudinary.com/demo/image/upload/v1/b.jpg',
      'caption': 'Clear water',
      'created_at': '2026-11-29T10:00:00Z',
      'like_count': 4,
      'traveler_display_name': 'Marco',
    });
    expect(pub.travelerDisplayName, 'Marco');
    expect(pub.destinationId, 15);
    expect(pub.likeCount, 4);
  });

  test('AiChatChipHelper.buildStarterBriefs builds briefs dynamically from passed cities and vibes', () {
    final briefs = AiChatChipHelper.buildStarterBriefs(
      catalogCities: const ['Tagum', 'Panabo (Davao del Norte)', 'Digos'],
      preferredVibes: const ['Waterfalls'],
      strictBudget: true,
    );
    expect(briefs, hasLength(3));
    expect(briefs.first.title, 'Tagum Waterfalls');
    expect(briefs.first.prompt, contains('within my budget'));
    expect(briefs[1].title, contains('Panabo'));
    expect(briefs[1].title, isNot(contains('(Davao del Norte)')));
    for (final b in briefs) {
      expect(b.title, isNot(contains('Samal')));
      expect(b.title, isNot(contains('Mati')));
      expect(b.prompt, isNot(contains('₱2,500')));
    }
    expect(
      AiChatChipHelper.buildStarterBriefs(catalogCities: const [], preferredVibes: const []),
      isEmpty,
    );
  });

  testWidgets('RouteTrailController uses calm car animation duration (>= 6s)', (tester) async {
    final trail = RouteTrail.fromRoute(
      segments: const [
        RouteSegmentGeometry(
          mode: TransportMode.car,
          points: [
            GeoPoint(lat: 7.07, lng: 125.61, label: 'A'),
            GeoPoint(lat: 7.16, lng: 125.62, label: 'B'),
          ],
          fromName: 'A',
          toName: 'B',
        ),
      ],
      waypoints: const [
        GeoPoint(lat: 7.07, lng: 125.61, label: 'A'),
        GeoPoint(lat: 7.16, lng: 125.62, label: 'B'),
      ],
    );
    final controller = RouteTrailController(vsync: tester, trail: trail);
    addTearDown(controller.dispose);
    // Calm pace: at 3s the animation is still progressing (not settled at 2s)
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3000));
    expect(controller.isSettled, isFalse);
    await tester.pump(const Duration(milliseconds: 4000));
    expect(controller.isSettled, isTrue);
  });

  for (final size in const [
    Size(360, 640),
    Size(390, 844),
    Size(430, 932),
  ]) {
    testWidgets(
      'Multi-viewport zero-overflow check at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final repo = TravelRepository();
        addTearDown(repo.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: LakbayTheme.lightTheme,
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: const LakbayLaunchSplash(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: LakbayTheme.lightTheme,
            home: MyTripsScreen(repo: repo),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: LakbayTheme.lightTheme,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: DestinationMemoriesGallery(
                  repo: repo,
                  destinationId: 1,
                  destinationName: 'Eden Nature Park',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Traveler Memories'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
