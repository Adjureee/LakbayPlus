// The collaborate and expense sheets told a traveler who was already signed in to "sign in".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:lakbay_travel/widgets/trip_management_sheets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TravelRepository signedOut() {
    SharedPreferences.setMockInitialValues({});
    return TravelRepository();
  }

  Future<TravelRepository> signedIn() async {
    SharedPreferences.setMockInitialValues({
      'lakbay_traveler_state_v1':
          '{"hasCompletedOnboarding":true,"authSession":${_session()}}',
    });
    final repo = TravelRepository();
    await repo.initialize();
    return repo;
  }

  test('a signed-out traveler is told to sign in and save', () {
    expect(
      tripNeedsAccountMessage(signedOut(), 'invite companions'),
      'Sign in and save this trip to your account to invite companions.',
    );
  });

  test('a signed-in traveler is only told to save the trip', () async {
    final repo = await signedIn();
    expect(repo.isSignedIn, isTrue);
    expect(
      tripNeedsAccountMessage(repo, 'invite companions'),
      'Save this trip to your account to invite companions.',
    );
  });

  testWidgets('the collaborate sheet does not ask a signed-in traveler to sign in', (tester) async {
    final repo = (await tester.runAsync(signedIn))!;
    final trip = repo.generateCustomTrip(
      destination: 'Eden Nature Park',
      daysCount: 1,
      vibe: 'Nature',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showTripCollaborationSheet(context, repo: repo, trip: trip),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('Sign in and save'), findsNothing);
    expect(find.text('Save this trip to your account to invite companions.'), findsOneWidget);
  });
}

String _session() => '''{
  "accessToken":"token","refreshToken":"refresh","userId":1,
  "fullName":"Test Traveler","email":"t@example.com","role":"traveler"
}''';
