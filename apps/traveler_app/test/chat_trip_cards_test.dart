import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/chat/trip_context_bar.dart';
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

  group('TripContextBar', () {
    Widget bar({bool compact = false, VoidCallback? onDismiss, VoidCallback? onMap}) {
      SharedPreferences.setMockInitialValues({});
      final trip = TravelRepository().generateCustomTrip(destination: 'Mati', daysCount: 2, vibe: 'Beach');
      return MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: TripContextBar(
              trip: trip,
              compact: compact,
              onDismiss: onDismiss ?? () {},
              onAddStops: () {},
              onAdjustBudget: () {},
              onViewMap: onMap ?? () {},
            ),
          ),
        ),
      );
    }

    testWidgets('names the trip and offers three follow-ups', (tester) async {
      await tester.pumpWidget(bar());
      expect(find.textContaining('Refining: '), findsOneWidget);
      for (final label in ['Add stops', 'Adjust budget', 'View map']) {
        expect(find.widgetWithText(ActionChip, label), findsOneWidget, reason: label);
      }
    });

    testWidgets('compact (keyboard open) keeps the pill and drops the chips', (tester) async {
      await tester.pumpWidget(bar(compact: true));
      expect(find.textContaining('Refining: '), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);
    });

    testWidgets('close and View map call back; a narrow phone does not overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var dismissed = 0;
      var mapped = 0;
      await tester.pumpWidget(bar(onDismiss: () => dismissed++, onMap: () => mapped++));
      await tester.tap(find.byTooltip('Stop refining this trip'));
      await tester.ensureVisible(find.widgetWithText(ActionChip, 'View map'));
      await tester.pump();
      await tester.tap(find.widgetWithText(ActionChip, 'View map'));
      expect([dismissed, mapped], [1, 1]);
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

    testWidgets('shows the summary card, opens the itinerary, and pins the trip bar', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = await chatWithPlan(tester);
      await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Open Itinerary'), findsOneWidget);
      expect(find.text('View on Map'), findsOneWidget);
      expect(find.byKey(const ValueKey('trip-context-bar')), findsOneWidget);

      // The bar's chips only start a sentence; nothing is sent.
      final composer = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Plan a trip or ask about a place',
      );
      final before = repo.chatMessages.length;
      await tester.tap(find.widgetWithText(ActionChip, 'Adjust budget'));
      await tester.pump();
      expect(tester.widget<TextField>(composer).controller!.text, startsWith('Adjust the budget of my '));
      expect(repo.chatMessages.length, before);

      // Closing the bar hides it; the summary card stays in the conversation.
      await tester.tap(find.byTooltip('Stop refining this trip'));
      await tester.pump();
      expect(find.byKey(const ValueKey('trip-context-bar')), findsNothing);
      expect(find.text('Open Itinerary'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('trip-summary-open')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TripDetailScreen), findsOneWidget);
    });
  });
}
