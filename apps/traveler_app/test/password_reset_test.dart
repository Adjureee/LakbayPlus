// Forgot password: the app asks the server for a 6-digit code and sets a new password.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/screens/auth_screen.dart';
import 'package:lakbay_travel/screens/password_reset_screen.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Server {
  final requests = <http.Request>[];
  int status = 200;
  String body = '{"message":"ok"}';

  Map<String, dynamic> lastBody() =>
      jsonDecode(requests.last.body) as Map<String, dynamic>;

  LakbayApiCatalogService service() => LakbayApiCatalogService(
        baseUrlOverride: 'https://api.lakbay.test/api/v1',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            body,
            status,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );
}

const _wrongCode =
    '{"error":{"code":"invalid_reset_code","message":"That code is not valid or has expired. Ask for a new one."}}';

Future<void> _pump(
  WidgetTester tester,
  _Server server, {
  String email = '',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: PasswordResetScreen(api: server.service(), initialEmail: email),
    ),
  );
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey(key)), text);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('service', () {
    test('asking for a code posts the trimmed email', () async {
      final server = _Server();

      await server.service().requestPasswordReset(email: ' juan@example.com ');

      expect(server.requests.single.url.path, endsWith('/auth/password-reset/request'));
      expect(server.lastBody(), {'email': 'juan@example.com'});
    });

    test('a wrong code comes back as words with its code', () async {
      final server = _Server()
        ..status = 400
        ..body = _wrongCode;

      await expectLater(
        server.service().confirmPasswordReset(
              email: 'juan@example.com',
              code: '123456',
              newPassword: 'newpassword1',
            ),
        throwsA(
          isA<LakbayApiException>()
              .having((e) => e.code, 'code', 'invalid_reset_code')
              .having((e) => e.message, 'message', contains('not valid or has expired')),
        ),
      );
      expect(server.lastBody()['confirm_password'], 'newpassword1');
    });
  });

  group('screen', () {
    testWidgets('email, then code and new password, then it closes with true', (
      tester,
    ) async {
      final server = _Server();
      await _pump(tester, server, email: 'juan@example.com');
      expect(find.text('Reset your password'), findsOneWidget);
      expect(find.byKey(const ValueKey('reset-code')), findsNothing);

      await _tap(tester, 'reset-send');
      expect(server.lastBody()['email'], 'juan@example.com');
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.textContaining('juan@example.com'), findsOneWidget);

      await _enter(tester, 'reset-code', '482913');
      await _enter(tester, 'reset-password', 'newpassword1');
      await _enter(tester, 'reset-confirm', 'newpassword1');
      await _tap(tester, 'reset-submit');

      expect(server.requests.last.url.path, endsWith('/auth/password-reset/confirm'));
      expect(server.lastBody()['code'], '482913');
      expect(server.lastBody()['new_password'], 'newpassword1');
    });

    testWidgets('a bad email is caught before asking the server', (tester) async {
      final server = _Server();
      await _pump(tester, server, email: 'not-an-email');

      await _tap(tester, 'reset-send');

      expect(find.text('Please enter a valid email address.'), findsOneWidget);
      expect(server.requests, isEmpty);
    });

    testWidgets('the code box takes only six digits', (tester) async {
      final server = _Server();
      await _pump(tester, server, email: 'juan@example.com');
      await _tap(tester, 'reset-send');

      await _enter(tester, 'reset-code', '12a34567890');

      expect(
        tester.widget<TextField>(find.descendant(
          of: find.byKey(const ValueKey('reset-code')),
          matching: find.byType(TextField),
        )).controller!.text,
        '123456',
      );
    });

    testWidgets('mismatched or short passwords are explained and nothing is sent', (
      tester,
    ) async {
      final server = _Server();
      await _pump(tester, server, email: 'juan@example.com');
      await _tap(tester, 'reset-send');
      final sentBefore = server.requests.length;

      await _enter(tester, 'reset-code', '482913');
      await _enter(tester, 'reset-password', 'short');
      await _enter(tester, 'reset-confirm', 'short');
      await _tap(tester, 'reset-submit');
      expect(find.text('Password must be at least 8 characters long.'), findsOneWidget);

      await _enter(tester, 'reset-password', 'newpassword1');
      await _enter(tester, 'reset-confirm', 'different-pass1');
      await _tap(tester, 'reset-submit');
      expect(find.text('Passwords do not match.'), findsOneWidget);

      await _enter(tester, 'reset-code', '123');
      await _enter(tester, 'reset-confirm', 'newpassword1');
      await _tap(tester, 'reset-submit');
      expect(find.text('Enter the 6-digit code from your email.'), findsOneWidget);

      expect(server.requests.length, sentBefore);
    });

    testWidgets('a wrong code shows the server words and keeps the form', (
      tester,
    ) async {
      final server = _Server();
      await _pump(tester, server, email: 'juan@example.com');
      await _tap(tester, 'reset-send');
      server
        ..status = 400
        ..body = _wrongCode;

      await _enter(tester, 'reset-code', '000000');
      await _enter(tester, 'reset-password', 'newpassword1');
      await _enter(tester, 'reset-confirm', 'newpassword1');
      await _tap(tester, 'reset-submit');

      expect(
        find.text('That code is not valid or has expired. Ask for a new one.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('reset-submit')), findsOneWidget);
    });

    testWidgets('a missing email provider is shown in words', (tester) async {
      final server = _Server()
        ..status = 503
        ..body =
            '{"error":{"code":"email_not_configured","message":"Password reset by email is not available right now."}}';
      await _pump(tester, server, email: 'juan@example.com');

      await _tap(tester, 'reset-send');

      expect(
        find.text('Password reset by email is not available right now.'),
        findsOneWidget,
      );
      expect(find.text('Reset your password'), findsOneWidget);
    });

    testWidgets('no connection reads as words, not an exception', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final api = LakbayApiCatalogService(
        baseUrlOverride: 'https://api.lakbay.test/api/v1',
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PasswordResetScreen(api: api, initialEmail: 'juan@example.com'),
        ),
      );

      await _tap(tester, 'reset-send');

      expect(
        find.text("Couldn't reach Lakbay+. Check your connection and try again."),
        findsOneWidget,
      );
    });

    testWidgets('"Send a new code" waits, then asks again', (tester) async {
      final server = _Server();
      await _pump(tester, server, email: 'juan@example.com');
      await _tap(tester, 'reset-send');
      expect(find.text('Send a new code in 60s'), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byKey(const ValueKey('reset-resend'))).onPressed,
        isNull,
      );

      await tester.pump(const Duration(seconds: 61));
      expect(find.text('Send a new code'), findsOneWidget);
      await _tap(tester, 'reset-resend');

      expect(server.requests.length, 2);
      expect(find.text('Send a new code in 60s'), findsOneWidget);
      // Let the timer run out so the test ends clean.
      await tester.pump(const Duration(seconds: 61));
    });

    testWidgets('"Use a different email" goes back to the first step', (tester) async {
      final server = _Server();
      await _pump(tester, server, email: 'juan@example.com');
      await _tap(tester, 'reset-send');

      await _tap(tester, 'reset-other-email');

      expect(find.text('Reset your password'), findsOneWidget);
      expect(find.byKey(const ValueKey('reset-code')), findsNothing);
    });

    testWidgets('it fits a 360 px phone with large text', (tester) async {
      final server = _Server();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: PasswordResetScreen(api: server.service(), initialEmail: 'a@b.co'),
          ),
        ),
      );
      await _tap(tester, 'reset-send');

      expect(tester.takeException(), isNull);
      for (final key in ['reset-resend', 'reset-other-email', 'reset-submit']) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.height, greaterThanOrEqualTo(48), reason: key);
      }
      await tester.pump(const Duration(seconds: 61));
    });
  });

  group('from the sign-in screen', () {
    testWidgets('"Forgot password?" opens the reset screen and a success says so', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      // The test font is wider than the real one, so give the sign-in screen room.
      tester.view.physicalSize = const Size(600, 900);
      addTearDown(tester.view.reset);
      final server = _Server();
      final repo = TravelRepository(apiCatalog: server.service());
      await tester.runAsync(() => repo.initialize());
      await tester.pumpWidget(
        MaterialApp(home: AuthScreen(repo: repo, initialRegisterMode: false)),
      );
      await tester.pump();

      await _tap(tester, 'auth-forgot-password');
      expect(find.byType(PasswordResetScreen), findsOneWidget);

      await _enter(tester, 'reset-email', 'juan@example.com');
      await _tap(tester, 'reset-send');
      await _enter(tester, 'reset-code', '482913');
      await _enter(tester, 'reset-password', 'newpassword1');
      await _enter(tester, 'reset-confirm', 'newpassword1');
      await _tap(tester, 'reset-submit');
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PasswordResetScreen), findsNothing);
      expect(find.text('Password changed. Sign in with the new one.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    });
  });
}
