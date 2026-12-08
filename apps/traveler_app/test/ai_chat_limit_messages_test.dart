// A traveler who has used up a daily allowance is told so, and what to do, instead of
// "Lakbay AI is busy" with a countdown that ends in the same refusal.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';

Future<AiChatFailure> _refusal(String code, String message) async {
  final api = LakbayApiCatalogService(
    baseUrlOverride: 'https://api.lakbay.test/api/v1',
    client: MockClient((_) async => http.Response(
          jsonEncode({
            'error': {'code': code, 'message': message, 'details': {'retry_after_seconds': 86000}},
          }),
          429,
          headers: {'retry-after': '86000'},
        )),
  );
  final result = await api.aiChat(null, message: 'Plan Samal', retryDelay: (_) async {});
  return result as AiChatFailure;
}

void main() {
  test('a used-up daily allowance says what will help, with no countdown', () async {
    const cases = {
      'ai_guest_daily_limit_exceeded':
          "You have reached today's guest AI limit. Sign in to keep chatting.",
      'ai_guest_capacity_reached': 'Guest chat is full for today. Sign in to keep chatting.',
      'ai_user_daily_limit_exceeded':
          "You have reached today's AI limit. Please try again tomorrow.",
    };
    for (final MapEntry(key: code, value: message) in cases.entries) {
      final failure = await _refusal(code, message);
      expect(failure.userFacingMessage(), message, reason: code);
      expect(failure.retryAfterSeconds, isNull, reason: code);
    }
  });

  test('a daily limit with no server text still explains itself', () {
    const guest = AiChatFailure(code: 'ai_guest_capacity_reached', message: '', statusCode: 429);
    const user = AiChatFailure(code: 'ai_user_daily_limit_exceeded', message: '', statusCode: 429);
    expect(guest.userFacingMessage(), contains('Sign in'));
    expect(user.userFacingMessage(), contains('tomorrow'));
  });

  test('a busy model still says busy and keeps its wait', () async {
    final failure = await _refusal('groq_rate_limit_exceeded', 'Rate limit reached.');
    expect(failure.userFacingMessage(), startsWith('Lakbay AI is busy right now'));
    expect(failure.retryAfterSeconds, 86000);

    final perMinute = await _refusal('ai_guest_rate_limit_exceeded', 'Too many AI requests.');
    expect(perMinute.userFacingMessage(), startsWith('Lakbay AI is busy right now'));
  });
}
