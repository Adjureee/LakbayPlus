import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.buildNumber,
    required this.version,
    required this.apkUrl,
    this.commit,
  });

  final int buildNumber;
  final String version;
  final String apkUrl;
  final String? commit;
}

class AppUpdateService {
  AppUpdateService({http.Client? client, this.manifestUrl = defaultManifestUrl})
    : _client = client ?? http.Client();

  static const String defaultManifestUrl = String.fromEnvironment(
    'APP_UPDATE_URL',
    defaultValue:
        'https://github.com/Adjureee/LakbayPlus/releases/download/latest-android/version.json',
  );

  static const MethodChannel _channel = MethodChannel('com.lakbay.plus/app_update');

  final http.Client _client;
  final String manifestUrl;

  Future<int> getLocalBuildNumber() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return 1;
    try {
      final code = await _channel.invokeMethod<int>('getBuildNumber');
      return code ?? 1;
    } catch (_) {
      return 1;
    }
  }

  Future<AppUpdateInfo?> checkForUpdate({int? localBuildNumber}) async {
    try {
      final res = await _client
          .get(Uri.parse(manifestUrl))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final remoteBuild = (decoded['build_number'] as num?)?.toInt();
      final version = (decoded['version'] ?? '').toString().trim();
      final apkUrl = (decoded['apk_url'] ?? '').toString().trim();
      if (remoteBuild == null || version.isEmpty || apkUrl.isEmpty) return null;

      final current = localBuildNumber ?? await getLocalBuildNumber();
      if (remoteBuild <= current) return null;
      return AppUpdateInfo(
        buildNumber: remoteBuild,
        version: version,
        apkUrl: apkUrl,
        commit: decoded['commit']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> openUpdateUrl(String url) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
