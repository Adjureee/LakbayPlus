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

  test('checkForUpdateDetailed returns error status on 404 or network failure', () async {
    final notFound = AppUpdateService(
      client: MockClient((_) async => http.Response('Not found', 404)),
    );
    final res404 = await notFound.checkForUpdateDetailed(localBuildNumber: 1);
    expect(res404.status, AppUpdateStatus.error);
    expect(res404.errorMessage, isNotNull);

    final offline = AppUpdateService(
      client: MockClient((_) async => throw Exception('offline')),
    );
    final resErr = await offline.checkForUpdateDetailed(localBuildNumber: 1);
    expect(resErr.status, AppUpdateStatus.error);
  });

  test('checkForUpdateDetailed returns upToDate with localBuildNumber', () async {
    final service = AppUpdateService(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'build_number': 40,
            'version': '1.0.0+40',
            'apk_url': 'https://example.com/app-release.apk',
          }),
          200,
        ),
      ),
    );
    final res = await service.checkForUpdateDetailed(localBuildNumber: 40);
    expect(res.status, AppUpdateStatus.upToDate);
    expect(res.localBuildNumber, 40);
    expect(res.update, isNull);
  });

  test('falls back to GitHub Releases API when version.json returns 404', () async {
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/version.json')) {
        return http.Response('Not Found', 404);
      }
      if (req.url.path.endsWith('/releases/tags/latest-android')) {
        return http.Response(
          jsonEncode({
            'body': 'Build **1.0.0+41** (`abc1234`)\n- Size: `81158054` bytes',
            'assets': [
              {
                'name': 'app-release.apk',
                'browser_download_url': 'https://example.com/latest/app-release.apk',
              },
            ],
          }),
          200,
        );
      }
      return http.Response('Unexpected', 500);
    });
    final service = AppUpdateService(client: client);
    final res = await service.checkForUpdateDetailed(localBuildNumber: 40);
    expect(res.status, AppUpdateStatus.available);
    expect(res.update, isNotNull);
    expect(res.update!.buildNumber, 41);
    expect(res.update!.version, '1.0.0+41');
    expect(res.update!.apkUrl, 'https://example.com/latest/app-release.apk');
  });
}
