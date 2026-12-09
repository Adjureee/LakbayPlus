// Guest AI allowances are counted per app install, so phones that share one
// mobile-data address do not use up each other's chats. The install id is random,
// kept on the device, and sent only when the traveler is signed out.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/services/lakbay_api_catalog_service.dart';
import 'package:lakbay_travel/services/travel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _uuidV4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

/// The service with every request recorded and answered with an empty chat reply.
(LakbayApiCatalogService, List<http.Request>) _recorded() {
  final sent = <http.Request>[];
  final api = LakbayApiCatalogService(
    baseUrlOverride: 'https://api.lakbay.test/api/v1',
    client: MockClient((request) async {
      sent.add(request);
      return http.Response(jsonEncode({'chat_response': 'Hi!'}), 200);
    }),
  );
  return (api, sent);
}

void main() {
  test('an install id is a random version-4 UUID', () {
    final a = newInstallId();
    final b = newInstallId();
    expect(a, matches(_uuidV4));
    expect(b, matches(_uuidV4));
    expect(a, isNot(b));
  });

  test('a signed-out chat names the install', () async {
    final (api, sent) = _recorded();
    api.installId = '0b6c1b1e-2f39-4d0a-9a51-7f3f0d9b2c11';

    await api.aiChat(null, message: 'Plan Samal', retryDelay: (_) async {});

    expect(sent.single.url.path, endsWith('/ai/chat/guest'));
    expect(sent.single.headers['X-Lakbay-Install'], '0b6c1b1e-2f39-4d0a-9a51-7f3f0d9b2c11');
  });

  test('a signed-in chat does not send the install id', () async {
    final (api, sent) = _recorded();
    api.installId = '0b6c1b1e-2f39-4d0a-9a51-7f3f0d9b2c11';

    await api.aiChat('tok', message: 'Plan Samal', retryDelay: (_) async {});

    expect(sent.single.url.path, endsWith('/ai/chat'));
    expect(sent.single.headers.containsKey('X-Lakbay-Install'), isFalse);
  });

  testWidgets('the install keeps its id after a restart', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final first = TravelRepository(apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''));
    await tester.runAsync(first.initialize);
    final id = first.apiCatalog.installId;
    expect(id, matches(_uuidV4));

    final reopened = TravelRepository(apiCatalog: LakbayApiCatalogService(baseUrlOverride: ''));
    await tester.runAsync(reopened.initialize);
    expect(reopened.apiCatalog.installId, id);
  });
}
