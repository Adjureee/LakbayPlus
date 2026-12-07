import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lakbay_travel/core/error_text.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';

void main() {
  const fallback = 'Could not save. Check your connection and try again.';

  test('a server message written for travelers is shown as is', () {
    expect(
      userFacingError(const LakbayApiException('That email is already invited.'), fallback: fallback),
      'That email is already invited.',
    );
  });

  test('technical errors give the plain fallback, never their own text', () {
    for (final error in <Object>[
      http.ClientException('Failed host lookup: lakbay-api.onrender.com'),
      TimeoutException('Future not completed'),
      StateError('LAKBAY_API_BASE_URL is not configured.'),
      Exception('FormatException: Unexpected character'),
      const LakbayApiException('   '),
    ]) {
      final text = userFacingError(error, fallback: fallback);
      expect(text, fallback, reason: '$error');
    }
  });
}
