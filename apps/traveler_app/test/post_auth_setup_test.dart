// The setup after sign-in must do what its buttons say: "Enable notifications"
// asks the phone, and the pace a traveler picks is kept.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lakbay_travel/screens/post_auth_setup_screen.dart';
import 'package:lakbay_travel/services/push_notification_service.dart';
import 'package:lakbay_travel/services/route_optimizer.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  Future<TravelRepository> pumpSetup(
    WidgetTester tester, {
    required List<bool> answers,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var asked = 0;
    final repo = TravelRepository(
      pushService: PushNotificationService(
        permissionRequester: () async => answers[asked++],
      ),
    );
    await tester.runAsync(() => repo.initialize());
    await tester.pumpWidget(
      MaterialApp(home: PostAuthSetupScreen(repo: repo, onFinished: () {})),
    );
    await tester.pump();
    await tester.tap(find.text('Not now — I will pick my origin manually'));
    await tester.pump();
    return repo;
  }

  testWidgets('a refused notification permission says so and stays; an allowed one moves on', (
    tester,
  ) async {
    final repo = await pumpSetup(tester, answers: [false, true]);

    await tester.tap(find.text('Enable notifications'));
    await tester.pump();
    expect(find.byKey(const ValueKey('post-auth-notif-feedback')), findsOneWidget);
    expect(find.text('Stay updated on your trips'), findsOneWidget);

    await tester.tap(find.text('Enable notifications'));
    await tester.pump();
    expect(find.text('Personalize your Davao trips'), findsOneWidget);
    expect(repo.priceDropAlertsEnabled, isTrue);
  });

  testWidgets('the pace picked in setup becomes the default pace, and no unused budget tier is offered', (
    tester,
  ) async {
    final repo = await pumpSetup(tester, answers: [true]);
    await tester.tap(find.text('Enable notifications'));
    await tester.pump();

    expect(find.text('Budget comfort tier'), findsNothing);
    expect(repo.builderPace, TripPace.balanced);
    await tester.tap(find.byKey(const ValueKey('post-auth-pace-relaxed')));
    await tester.pump();
    expect(repo.builderPace, TripPace.relaxed);
  });
}
