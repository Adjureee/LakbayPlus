// The narrowest phones we support (360 px) with the text size turned up (1.3x): the
// forms, sheets and lists the audit flagged for fixed widths lay out without overflow.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/models/travel_models.dart';
import 'package:lakbay_travel/screens/explore_screen.dart';
import 'package:lakbay_travel/screens/onboarding_screen.dart';
import 'package:lakbay_travel/screens/yes_ai_onboarding_flow.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/planner/catalog_stop_picker_sheet.dart';
import 'package:lakbay_travel/widgets/planner/stop_editor_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _textScale = 1.3;

/// The text size in use; a test can turn it up part way through.
final _scale = ValueNotifier<double>(_textScale);

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 640);
  addTearDown(tester.view.reset);
  _scale.value = _textScale;
  await tester.pumpWidget(MaterialApp(
    home: home,
    builder: (context, child) => ValueListenableBuilder<double>(
      valueListenable: _scale,
      builder: (context, scale, _) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 400));
}

Widget _opener(Future<void> Function(BuildContext context) open) => Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(onPressed: () => open(context), child: const Text('open')),
        ),
      ),
    );

const _stop = ItineraryStop(
  time: '08:30 AM',
  title: 'Hagimit Falls',
  description: 'Morning swim',
  category: 'sightseeing',
  costEstimateUsd: 2.0,
  lat: 7.091,
  lng: 125.712,
  durationMinutes: 90,
);

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('stop editor', (tester) async {
    await _pump(
      tester,
      _opener((context) => StopEditorSheet.show(
            context,
            stop: _stop,
            currentDayIndex: 0,
            totalDays: 3,
            onMoveToDay: (_, _) {},
          )),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(StopEditorSheet), findsOneWidget);
  });

  testWidgets('custom pin form', (tester) async {
    await _pump(
      tester,
      _opener((context) => CatalogStopPickerSheet.show(
            context,
            catalog: const [],
            dayNumber: 1,
            defaultLat: 7.07,
            defaultLng: 125.61,
            startTime: '09:00 AM',
          )),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Tab).last);
    await tester.pumpAndSettle();
    expect(find.text('Add custom pin'), findsOneWidget);
  });

  testWidgets('discover list', (tester) async {
    final repo = TravelRepository();
    await tester.runAsync(() => repo.initialize());
    await _pump(tester, ExploreScreen(repo: repo));
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('discover map with its place cards', (tester) async {
    final repo = TravelRepository();
    await tester.runAsync(() => repo.initialize());
    await _pump(tester, ExploreScreen(repo: repo));
    await tester.tap(find.byKey(const ValueKey('view-toggle-map')));
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('onboarding with a trip coming up: the planner and the rating step', (
    tester,
  ) async {
    final repo = TravelRepository();
    await tester.runAsync(() => repo.initialize());
    await _pump(tester, YesAiOnboardingFlow(repo: repo, onBackToDecision: () {}));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Skip'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Build my first plan'), findsWidgets);
  });

  testWidgets('onboarding, every step on the "just looking" path', (tester) async {
    final repo = TravelRepository();
    await tester.runAsync(() => repo.initialize());
    await _pump(tester, OnboardingScreen(repo: repo));
    await tester.tap(find.text('Get started'));
    await tester.pump(const Duration(milliseconds: 400));
    // At this size the "No" option is below the fold: the step has to scroll to reach it.
    await tester.ensureVisible(find.text('No'));
    await tester.tap(find.text('No'));
    // Each step and the button that moves on from it.
    const steps = {
      'step_1': 'Continue',
      'step_2': 'Continue',
      'step_3': "Let's go",
      'step_preferences': 'Skip for now',
    };
    for (final MapEntry(key: step, value: label) in steps.entries) {
      final here = find.byKey(ValueKey(step));
      expect(here, findsOneWidget);
      final next = find.descendant(of: here, matching: find.text(label));
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pump(const Duration(milliseconds: 400));
    }
    // The last step, where the traveler shares a starting location.
    expect(find.byKey(const ValueKey('step_5')), findsOneWidget);

    // It has the most on it: at the largest common text size it scrolls rather than
    // pushing its buttons off screen, and its picture keeps a usable size.
    _scale.value = 1.6;
    await tester.pump(const Duration(milliseconds: 400));
    final choose = find.text('Choose a starting place');
    await tester.ensureVisible(choose);
    await tester.pump();
    expect(tester.getBottomLeft(choose).dy, lessThanOrEqualTo(640));
    final picture = find.descendant(
      of: find.byKey(const ValueKey('step_5')),
      matching: find.byType(CustomPaint),
    );
    expect(tester.getSize(picture.first).height, greaterThanOrEqualTo(150));
  });
}
