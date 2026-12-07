// Every tappable control on the main screens is at least 48 x 48 logical pixels, so a
// thumb can hit it. Android's own guideline does the measuring.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/screens/auth_screen.dart';
import 'package:lakbay_travel/screens/explore_screen.dart';
import 'package:lakbay_travel/screens/friends_screen.dart';
import 'package:lakbay_travel/screens/home_chat_screen.dart';
import 'package:lakbay_travel/screens/memories_screen.dart';
import 'package:lakbay_travel/screens/my_trips_screen.dart';
import 'package:lakbay_travel/screens/onboarding_screen.dart';
import 'package:lakbay_travel/screens/password_reset_screen.dart';
import 'package:lakbay_travel/screens/profile_screen.dart';
import 'package:lakbay_travel/screens/settings_screen.dart';
import 'package:lakbay_travel/screens/trip_detail_screen.dart';
import 'package:lakbay_travel/screens/trip_route_map_screen.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/notifications_sheet.dart';
import 'package:lakbay_travel/widgets/trip_management_sheets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'e2e/e2e_harness.dart' show buildFiveDayDavaoSamalTrip;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// [width] is wider than a phone for screens whose long labels overflow in the
  /// test font, which is wider than the real one. Sizes are measured the same way.
  Future<void> expectBigEnough(
    WidgetTester tester,
    Widget Function(TravelRepository repo) build, {
    double width = 360,
    Future<void> Function(WidgetTester tester, TravelRepository repo)? beforeCheck,
    bool Function(String reason)? ignoring,
    int atLeast = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    final repo = TravelRepository();
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(home: build(repo)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await beforeCheck?.call(tester, repo);
    // A sheet or route is left out of the accessibility tree while it animates in, so
    // let it settle before measuring, or the check sees nothing.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Every control a finger can reach is one a screen reader can name, and the check
    // measured what it set out to (a check that finds nothing would always pass).
    var tappable = 0;
    final unnamed = <String>[];
    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.hasAction(SemanticsAction.tap) && !node.isInvisible) {
        tappable++;
        if (data.label.trim().isEmpty && data.tooltip.trim().isEmpty && data.value.trim().isEmpty) {
          unnamed.add('unnamed control at ${node.rect}');
        }
      }
      // A merged node is read out as one; its parts are not separate stops.
      if (node.mergeAllDescendantsIntoThisNode) return;
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
    expect(tappable, greaterThanOrEqualTo(atLeast), reason: 'the check measured too little');

    final result = await androidTapTargetGuideline.evaluate(tester);
    final problems = (result.reason ?? '')
        .split('\n')
        .where((l) => l.contains('expected tap target size'))
        .where((l) => ignoring == null || !ignoring(l))
        .toList()
      ..addAll(unnamed);
    handle.dispose();
    expect(problems, isEmpty, reason: problems.join('\n'));
  }

  testWidgets('home chat landing', (t) => expectBigEnough(t, (r) => HomeChatScreen(repo: r)));
  testWidgets('discover', (t) => expectBigEnough(t, (r) => ExploreScreen(repo: r)));
  testWidgets('discover map controls', (t) {
    return expectBigEnough(
      t,
      (r) => ExploreScreen(repo: r),
      // No exemption for chips: the map's filter strip is 48 px tall so they keep
      // their full tap target.
      atLeast: 10,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('view-toggle-map')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });
  testWidgets('friends', (t) => expectBigEnough(t, (r) => FriendsScreen(repo: r)));
  testWidgets('profile', (t) => expectBigEnough(t, (r) => ProfileScreen(repo: r)));
  testWidgets('memories', (t) => expectBigEnough(t, (r) => MemoriesScreen(repo: r)));
  testWidgets('onboarding', (t) => expectBigEnough(t, (r) => OnboardingScreen(repo: r)));
  testWidgets('password reset', (t) => expectBigEnough(t, (r) => PasswordResetScreen(api: r.apiCatalog)));
  testWidgets('settings', (t) => expectBigEnough(t, (r) => SettingsScreen(repo: r, showDiagnosticsOverride: false), width: 700));
  testWidgets('sign in', (t) => expectBigEnough(t, (r) => AuthScreen(repo: r, initialRegisterMode: false), width: 600));
  testWidgets('create account', (t) => expectBigEnough(t, (r) => AuthScreen(repo: r), width: 600));

  testWidgets('my trips with a trip', (t) {
    return expectBigEnough(t, (r) => MyTripsScreen(repo: r), beforeCheck: (tester, repo) async {
      repo.saveTripToMyTrips(
        repo.generateCustomTrip(destination: 'Eden Nature Park', daysCount: 1, vibe: 'Nature'),
      );
      await tester.pump(const Duration(milliseconds: 300));
    });
  });

  testWidgets('trip detail and its day-by-day tab', (t) {
    // A trip with days and stops, so the tab has its day headers and cards to measure.
    return expectBigEnough(
      t,
      (r) => TripDetailScreen(trip: buildFiveDayDavaoSamalTrip(backendTripId: null), repo: r),
      beforeCheck: (tester, repo) async {
        // The tab bar sits below the cover photo, so scroll to it first or the tap misses.
        await tester.ensureVisible(find.text('Day by day'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Day by day'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.text('Add stop'), findsWidgets);
      },
    );
  });

  testWidgets('an opened stop card on the day-by-day tab', (t) {
    // Pin, Edit and Remove only appear once a stop's details are open.
    return expectBigEnough(
      t,
      (r) => TripDetailScreen(trip: buildFiveDayDavaoSamalTrip(backendTripId: null), repo: r),
      beforeCheck: (tester, repo) async {
        await tester.ensureVisible(find.text('Day by day'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Day by day'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        tester
            .widget<IconButton>(
              find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Show details').first,
            )
            .onPressed!();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.ensureVisible(find.byTooltip('Edit stop').first);
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  testWidgets('route map controls', (t) {
    // The numbered stop badges are pins drawn on the map itself, not controls.
    return expectBigEnough(
      t,
      (r) => TripRouteMapScreen(
        trip: r.generateCustomTrip(destination: 'Eden Nature Park', daysCount: 2, vibe: 'Nature'),
        repo: r,
      ),
      ignoring: (reason) => RegExp(r'label: "D\d').hasMatch(reason),
    );
  });

  testWidgets('budget and PDF sheet', (t) {
    return expectBigEnough(
      t,
      (r) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => showTripBudgetAndPdfSheet(
                context,
                repo: r,
                trip: r.generateCustomTrip(destination: 'Eden Nature Park', daysCount: 2, vibe: 'Nature'),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      atLeast: 8,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });

  testWidgets('notifications sheet', (t) {
    return expectBigEnough(
      t,
      (r) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => showNotificationsSheet(context, r),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      atLeast: 6,
      beforeCheck: (tester, repo) async {
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });
}
