import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lakbay_travel/services/app_update_service.dart';

void main() {
  test('returns AppUpdateInfo when remote build_number is newer', () async {
    final client = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'build_number': 12,
          'version': '1.0.0+12',
          'commit': 'abc1234',
          'apk_url': 'https://example.com/app-release.apk',
        }),
        200,
      );
    });
    final service = AppUpdateService(client: client);
    final update = await service.checkForUpdate(localBuildNumber: 1);
    expect(update, isNotNull);
    expect(update!.buildNumber, 12);
    expect(update.version, '1.0.0+12');
    expect(update.apkUrl, 'https://example.com/app-release.apk');
  });

  test('returns null when already on latest build', () async {
    final client = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'build_number': 5,
          'version': '1.0.0+5',
          'apk_url': 'https://example.com/app-release.apk',
        }),
        200,
      );
    });
    final service = AppUpdateService(client: client);
    expect(await service.checkForUpdate(localBuildNumber: 5), isNull);
    expect(await service.checkForUpdate(localBuildNumber: 6), isNull);
  });

  test('returns null cleanly on 404 or network error', () async {
    final client = MockClient((_) async => http.Response('Not found', 404));
    final service = AppUpdateService(client: client);
    expect(await service.checkForUpdate(localBuildNumber: 1), isNull);
  });
}
