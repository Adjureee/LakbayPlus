// Small P1 fixes from the audit: labels that fit, and text that says something true.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lakbay_travel/widgets/trip/trip_kpi_strip.dart';

RoutePlanOptimizationSummary _summary(double optimizedKm) => RoutePlanOptimizationSummary(
      orderMethod: 'nearest',
      costSource: 'osrm',
      baselineDistanceKm: optimizedKm,
      optimizedDistanceKm: optimizedKm,
      distanceSavedKm: 0,
      distanceSavedPercent: 0,
      baselineTransitMinutes: 0,
      optimizedTransitMinutes: 0,
      minutesSaved: 0,
    );

class _Tabs extends StatefulWidget {
  const _Tabs();
  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> with SingleTickerProviderStateMixin {
  late final controller = TabController(length: 3, vsync: this);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TripTabsHeader(
        controller: controller,
        labels: const ['Overview', 'Day by day', 'Stays & Transit'],
      ).build(context, 0, false);
}

void main() {
  test('a trip with nothing to drive does not claim "0 km total"', () {
    expect(_summary(0).savingsHeadline, 'No driving between stops');
    expect(_summary(42).savingsHeadline, 'Route optimized: 42 km total');
  });

  testWidgets('trip tabs stay on one line and inside their column on a 360 px phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: _Tabs())));
    await tester.pumpAndSettle();

    for (final label in ['Overview', 'Day by day', 'Stays & Transit']) {
      // The text is scaled down to fit, so the box that holds it is what must fit.
      final box = find.ancestor(of: find.text(label), matching: find.byType(FittedBox));
      final size = tester.getSize(box.first);
      expect(size.width, lessThanOrEqualTo(120), reason: '$label is wider than its tab');
    }
  });

  testWidgets('the itinerary card keeps four clear actions and tucks the rest under More', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final seed = TravelRepository();
    final trip = seed.generateCustomTrip(destination: 'Samal Island', daysCount: 2, vibe: 'Beach');
    SharedPreferences.setMockInitialValues({
      'lakbay_traveler_state_v1': jsonEncode({
        'hasCompletedOnboarding': true,
        'activeChatId': 's1',
        'chatSessions': [
          {
            'id': 's1',
            'title': 'Samal',
            'createdAt': DateTime(2026, 12, 5).toIso8601String(),
            'messages': [
              {
                'id': 'a1',
                'isUser': false,
                'text': 'Here is your itinerary.',
                'timestamp': DateTime(2026, 12, 5).toIso8601String(),
                'attachedTrip': trip.toJson(),
                'timeline': {
                  'days': [
                    {'day': 1, 'date': null, 'items': <Map<String, dynamic>>[]},
                  ],
                  'checks': <Map<String, dynamic>>[],
                  'conflicts': <Map<String, dynamic>>[],
                  'places': <Map<String, dynamic>>[],
                  'budget': {'subtotal': '0.00', 'unknown': <String>[], 'missing_inputs': <String>[]},
                },
              },
            ],
          },
        ],
      }),
    });
    final repo = TravelRepository();
    await tester.runAsync(() => repo.initialize());
    await tester.pumpWidget(MaterialApp(home: HomeChatScreen(repo: repo)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('trip-summary-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('trip-summary-map')), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-revise')), findsOneWidget);
    expect(find.byKey(const ValueKey('trip-save')), findsOneWidget);
    expect(find.text('Save trip'), findsOneWidget);
    // The rest are not on the card until More is opened.
    expect(find.byKey(const ValueKey('timeline-view')), findsNothing);
    expect(find.byKey(const ValueKey('timeline-export-pdf')), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('timeline-more')));
    await tester.tap(find.byKey(const ValueKey('timeline-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timeline-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('timeline-export-pdf')), findsOneWidget);
  });
}
