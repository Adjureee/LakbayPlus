import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/widgets/planner/ai_option_comparison_sheet.dart';

AiItineraryOptionDraft _draftOption(int number, String title, double costPhp) {
  return AiItineraryOptionDraft(
    optionNumber: number,
    title: title,
    summary: 'Balanced Davao itinerary option $number.',
    estimatedTotalCostPhp: costPhp,
    isOverBudget: false,
    trip: ItineraryTrip(
      id: 'opt_$number',
      title: title,
      destination: 'Davao Region',
      daysCount: 1,
      centerLat: 7.07,
      centerLng: 125.61,
      heroAsset: 'assets/home_backdrops/01-samal-island.jpg',
      vibeTag: 'Coastal',
      overviewText: 'Overview $number',
      bestMonths: 'Dec - May',
      avgTemp: '',
      expertName: 'Lakbay AI',
      expertTip: '',
      flights: const [],
      hotels: const [],
      backendBudgetPhp: 5000,
      pace: number == 1 ? 'relaxed' : 'packed',
      days: [
        ItineraryDay(
          dayNumber: 1,
          cityTitle: 'Day 1 • Samal',
          summary: 'Island highlights',
          lat: 7.09,
          lng: 125.71,
          stops: [
            ItineraryStop(
              time: '08:30 AM',
              title: 'Stop $number',
              description: 'Details',
              category: 'sightseeing',
              costEstimateUsd: 4.0,
              lat: 7.09,
              lng: 125.71,
              durationMinutes: 90,
              whyThisFits: 'Matches coastal pace',
            ),
          ],
        ),
      ],
    ),
  );
}

void main() {
  testWidgets('AiOptionComparisonSheet switches options and fires onSelect',
      (tester) async {
    AiItineraryOptionDraft? chosen;
    final options = [
      _draftOption(1, 'Relaxed Samal', 2800),
      _draftOption(2, 'Packed Highlands', 4200),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiOptionComparisonSheet(
            options: options,
            onSelectOption: (opt) => chosen = opt,
          ),
        ),
      ),
    );

    expect(find.text('Relaxed Samal'), findsOneWidget);
    expect(find.text('Relaxed pace'), findsOneWidget);
    expect(find.textContaining('Pace: '), findsNothing);

    await tester.tap(find.textContaining('Option 2'));
    await tester.pumpAndSettle();

    expect(find.text('Packed Highlands'), findsOneWidget);
    expect(find.text('Packed pace'), findsOneWidget);

    await tester.tap(find.text('Use Option 2'));
    await tester.pumpAndSettle();
    expect(chosen?.optionNumber, 2);
  });
}
