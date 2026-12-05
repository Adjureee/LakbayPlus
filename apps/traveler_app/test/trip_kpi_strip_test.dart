import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/trip/trip_kpi_strip.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P0.1 (trip detail): the numbers strip, the budget bar and the tab order.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TripBudgetUse', () {
    test('is null unless both numbers are known', () {
      expect(TripBudgetUse.of(null, 20000), isNull);
      expect(TripBudgetUse.of(12000, null), isNull);
      expect(TripBudgetUse.of(0, 20000), isNull);
      expect(TripBudgetUse.of(12000, 0), isNull);
    });

    test('under budget: a fraction and what is left', () {
      final use = TripBudgetUse.of(12000, 20000)!;
      expect(use.over, isFalse);
      expect(use.fraction, closeTo(0.6, 1e-9));
      expect(use.differencePhp, 8000);
    });

    test('over budget: the bar is capped and the overshoot is kept', () {
      final use = TripBudgetUse.of(25000, 20000)!;
      expect(use.over, isTrue);
      expect(use.fraction, 1.0);
      expect(use.differencePhp, 5000);
    });
  });

  test('tripKpiCount pluralises and upper-cases', () {
    expect(tripKpiCount(1, 'Day', 'Days'), '1 DAY');
    expect(tripKpiCount(3, 'Day', 'Days'), '3 DAYS');
    expect(tripKpiCount(0, 'Stop', 'Stops'), '0 STOPS');
  });

  group('TripKpiStrip', () {
    Future<void> show(WidgetTester tester, Widget strip, {Size? size}) async {
      if (size != null) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      }
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: strip)));
    }

    testWidgets('shows the three counts and an unknown total honestly',
        (tester) async {
      await show(
        tester,
        const TripKpiStrip(
          days: 3,
          stops: 1,
          travelers: null,
          estimateLabel: 'Cost not listed',
        ),
      );
      expect(find.text('3 DAYS'), findsOneWidget);
      expect(find.text('1 STOP'), findsOneWidget);
      expect(find.text('— TRAVELERS'), findsOneWidget);
      expect(find.text('Cost not listed'), findsOneWidget);
      expect(find.byKey(const ValueKey('budget-bar')), findsNothing);
      expect(find.byKey(const ValueKey('ask-ai-refine')), findsNothing);
    });

    testWidgets('draws the budget bar only when a budget use is given',
        (tester) async {
      await show(
        tester,
        TripKpiStrip(
          days: 2,
          stops: 6,
          travelers: 2,
          estimateLabel: 'Est. ₱12,000',
          budget: TripBudgetUse.of(12000, 20000),
          budgetLabel: '₱8,000 left of your ₱20,000 budget',
          onAskAi: () {},
        ),
      );
      expect(find.text('2 TRAVELERS'), findsOneWidget);
      expect(find.byKey(const ValueKey('budget-bar')), findsOneWidget);
      expect(find.text('₱8,000 left of your ₱20,000 budget'), findsOneWidget);
      expect(find.byKey(const ValueKey('ask-ai-refine')), findsOneWidget);
    });

    testWidgets('does not overflow a very small phone with long labels',
        (tester) async {
      await show(
        tester,
        TripKpiStrip(
          days: 14,
          stops: 128,
          travelers: 12,
          estimateLabel: 'Est. ₱1,234,567,890 for the whole group trip',
          budget: TripBudgetUse.of(1500000, 1000000),
          budgetLabel: '₱500,000 over your ₱1,000,000 budget for everyone',
          onAskAi: () {},
        ),
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('TripDetailScreen', () {
    Future<TravelRepository> repo(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final r = TravelRepository(
        apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''),
      );
      await tester.runAsync(() => r.initialize());
      return r;
    }

    testWidgets('tabs read Overview, Day by day, Stays & Transit and open on Overview',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = await repo(tester);
      final trip = r.generateCustomTrip(
        destination: 'Mati',
        daysCount: 2,
        vibe: 'Beach',
      );

      await tester.pumpWidget(MaterialApp(home: TripDetailScreen(trip: trip, repo: r)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final labels = tester
          .widgetList<Tab>(find.byType(Tab))
          .map((t) => ((t.child! as FittedBox).child! as Text).data)
          .toList();
      expect(labels, ['Overview', 'Day by day', 'Stays & Transit']);
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
      expect(find.text('2 DAYS'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ask AI to refine opens the same refine choices as the Overview',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = await repo(tester);
      final trip = r.generateCustomTrip(
        destination: 'Mati',
        daysCount: 2,
        vibe: 'Beach',
      );

      await tester.pumpWidget(MaterialApp(home: TripDetailScreen(trip: trip, repo: r)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.byKey(const ValueKey('ask-ai-refine')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Lighter pace'), findsOneWidget);
      expect(find.text('More budget-friendly'), findsOneWidget);
      expect(find.text('Custom instruction'), findsOneWidget);
    });
  });
}
