import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/chat/trip_summary_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P0.2 (chat handoff): the summary card and the trip context bar.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TripSummaryCard', () {
    Widget host(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

    testWidgets('shows counts over the photo, the title, and two one-tap actions', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository();
      final trip = repo.generateCustomTrip(destination: 'Samal Island', daysCount: 3, vibe: 'Beach');
      var opened = 0;
      var mapped = 0;
      await tester.pumpWidget(host(TripSummaryCard(
        trip: trip,
        estimateLabel: 'Cost not listed',
        onOpen: () => opened++,
        onViewMap: () => mapped++,
      )));

      expect(find.text(TripSummaryCard.countsLabel(trip)), findsOneWidget);
      expect(TripSummaryCard.countsLabel(trip), startsWith('3 DAYS · '));
      expect(find.text(trip.title), findsOneWidget);
      expect(find.text('Cost not listed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('trip-summary-open')));
      await tester.tap(find.byKey(const ValueKey('trip-summary-map')));
      expect([opened, mapped], [1, 1]);
    });

    testWidgets('the note and extra actions appear only when given, and nothing overflows at 320px', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final repo = TravelRepository();
      final trip = repo
          .generateCustomTrip(destination: 'Samal Island', daysCount: 3, vibe: 'Beach')
          .copyWith(title: 'A very long itinerary title that has to wrap onto a second line safely');
      await tester.pumpWidget(host(TripSummaryCard(
        trip: trip,
        estimateLabel: 'Est. ₱123,456 • A Rather Long Resort Name & Daily Route',
        note: "Built from Lakbay's catalog, without AI",
        onOpen: () {},
        onViewMap: () {},
        extraActions: [
          OutlinedButton(onPressed: () {}, child: const Text('Improve with AI')),
          IconButton(onPressed: () {}, icon: const Icon(Icons.bookmark_add_rounded)),
        ],
      )));
      expect(find.text("Built from Lakbay's catalog, without AI"), findsOneWidget);
      expect(find.text('Improve with AI'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('HomeChatScreen with a plan in the conversation', () {
    setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

    Future<TravelRepository> chatWithPlan(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final maker = TravelRepository();
      final trip = maker.generateCustomTrip(destination: 'Mati', daysCount: 2, vibe: 'Beach');
      final session = ChatSession(
        id: 'chat_seeded',
        title: trip.title,
        groupLabel: 'Today',
        isTrip: true,
        createdAt: DateTime(2026, 12, 1),
        messages: [
          ChatMessage(id: 'u1', isUser: true, text: 'Plan 2 days in Mati', timestamp: DateTime(2026, 12, 1, 9)),
          ChatMessage(
            id: 'a1',
            isUser: false,
            text: 'Here is your Mati plan.',
            timestamp: DateTime(2026, 12, 1, 9, 1),
            attachedTrip: trip,
          ),
        ],
      );
      SharedPreferences.setMockInitialValues({
        'lakbay_traveler_state_v1': jsonEncode({
          'hasCompletedOnboarding': true,
          'chatSessions': [session.toJson()],
          'activeChatId': session.id,
        }),
      });
      final repo = TravelRepository();
      await tester.runAsync(() => repo.initialize());
      return repo;
    }

    testWidgets('shows the summary card without the redundant Draft bottom bar', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = await chatWithPlan(tester);
      await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Open Itinerary'), findsOneWidget);
      expect(find.text('View on Map'), findsOneWidget);
      expect(find.byKey(const ValueKey('trip-context-bar')), findsNothing);
      expect(find.textContaining('Draft:'), findsNothing);
      expect(find.textContaining('to my Your itinerary'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('trip-summary-open')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TripDetailScreen), findsOneWidget);
    });
  });
}
