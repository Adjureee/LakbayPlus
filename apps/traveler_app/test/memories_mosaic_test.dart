import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/destination_memories_gallery.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P1.4 (place detail): the 2x2 memories mosaic with a "+N" badge and the
/// swipeable viewer. The HTTP client is stubbed, so no live API is called.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PublicDestinationMemory memory({String? username, DateTime? takenAt}) =>
      PublicDestinationMemory(
        tripMemoryId: 1,
        destinationId: 1,
        imageUrl: '',
        createdAt: DateTime(2026, 3, 9),
        takenAt: takenAt,
        travelerDisplayName: 'Marco Reyes',
        travelerUsername: username,
      );

  group('helpers', () {
    test('extraCount is only what does not fit in four tiles', () {
      expect(DestinationMemoriesGallery.extraCount(0), 0);
      expect(DestinationMemoriesGallery.extraCount(4), 0);
      expect(DestinationMemoriesGallery.extraCount(5), 1);
      expect(DestinationMemoriesGallery.extraCount(12), 8);
    });

    test('travelerLabel prefers @username, never doubles the @', () {
      expect(DestinationMemoriesGallery.travelerLabel(memory(username: 'marco')), '@marco');
      expect(DestinationMemoriesGallery.travelerLabel(memory(username: '@marco')), '@marco');
      expect(DestinationMemoriesGallery.travelerLabel(memory()), 'Marco Reyes');
      expect(DestinationMemoriesGallery.travelerLabel(memory(username: '  ')), 'Marco Reyes');
    });

    test('dateLabel uses the day taken, else the day shared', () {
      expect(DestinationMemoriesGallery.dateLabel(memory()), 'Mar 9, 2026');
      expect(
        DestinationMemoriesGallery.dateLabel(memory(takenAt: DateTime(2026, 1, 2))),
        'Jan 2, 2026',
      );
    });
  });

  group('gallery', () {
    Future<TravelRepository> repoWith(WidgetTester tester, int photos) async {
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/memories')) {
          return http.Response(
            jsonEncode([
              for (var i = 0; i < photos; i++)
                {
                  'trip_memory_id': i + 1,
                  'destination_id': 1,
                  'image_url': '',
                  'caption': 'Memory ${i + 1}',
                  'created_at': '2026-03-0${(i % 9) + 1}T10:00:00Z',
                  'traveler_display_name': 'Traveler ${i + 1}',
                  'traveler_username': 'user${i + 1}',
                },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });
      final repo = TravelRepository(
        apiCatalog: LakbayApiCatalogService(
          client: client,
          baseUrlOverride: 'http://stub.test',
        ),
      );
      addTearDown(repo.dispose);
      return repo;
    }

    Future<void> show(WidgetTester tester, TravelRepository repo) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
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
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('six photos: four tiles and a +2 badge on the last', (tester) async {
      await show(tester, await repoWith(tester, 6));
      expect(find.byKey(const ValueKey('memories-mosaic')), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('memory-tile-$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('memory-tile-4')), findsNothing);
      expect(find.text('+2'), findsOneWidget);
      expect(find.text('6 photos'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('exactly four photos: no badge', (tester) async {
      await show(tester, await repoWith(tester, 4));
      expect(find.byKey(const ValueKey('memory-tile-3')), findsOneWidget);
      expect(find.textContaining('+'), findsNothing);
    });

    testWidgets('one photo is a single tile, none is the honest empty note',
        (tester) async {
      await show(tester, await repoWith(tester, 1));
      expect(find.byKey(const ValueKey('memory-tile-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('memory-tile-1')), findsNothing);
      expect(find.text('1 photo'), findsOneWidget);
    });

    testWidgets('no photos: the empty note, no mosaic', (tester) async {
      await show(tester, await repoWith(tester, 0));
      expect(find.byKey(const ValueKey('memories-mosaic')), findsNothing);
      expect(find.textContaining('No public traveler photos'), findsOneWidget);
    });

    testWidgets('a tile opens the viewer at that photo; tapping steps through',
        (tester) async {
      await show(tester, await repoWith(tester, 3));
      await tester.tap(find.byKey(const ValueKey('memory-tile-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('memory-progress')), findsOneWidget);
      expect(find.textContaining('@user2'), findsOneWidget);
      expect(find.textContaining('Mar 2, 2026'), findsOneWidget);
      expect(find.text('Memory 2'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('memory-next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('@user3'), findsOneWidget);
      // On the last photo there is no next area.
      expect(find.byKey(const ValueKey('memory-next')), findsNothing);

      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('memory-progress')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
