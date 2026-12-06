import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

enum AppUpdateStatus { available, upToDate, error, unsupported }

class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.status,
    this.update,
    this.localBuildNumber,
    this.errorMessage,
  });

  final AppUpdateStatus status;
  final AppUpdateInfo? update;
  final int? localBuildNumber;
  final String? errorMessage;
}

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
  AppUpdateService({
    http.Client? client,
    this.manifestUrl = defaultManifestUrl,
    this.releaseApiUrl = fallbackReleaseApiUrl,
  }) : _client = client ?? http.Client();

  static const String defaultManifestUrl = String.fromEnvironment(
    'APP_UPDATE_URL',
    defaultValue:
        'https://github.com/Adjureee/LakbayPlus/releases/download/latest-android/version.json',
  );

  static const String fallbackReleaseApiUrl =
      'https://api.github.com/repos/Adjureee/LakbayPlus/releases/tags/latest-android';

  static const MethodChannel _channel = MethodChannel('com.lakbay.plus/app_update');
  static const Duration _requestTimeout = Duration(seconds: 15);
  static final RegExp _versionInBodyPattern = RegExp(r'\b(\d+\.\d+\.\d+\+(\d+))\b');

  final http.Client _client;
  final String manifestUrl;
  final String releaseApiUrl;

  Future<int> getLocalBuildNumber() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return 1;
    try {
      final code = await _channel.invokeMethod<int>('getBuildNumber');
      return code ?? 1;
    } catch (_) {
      return 1;
    }
  }

  /// "1.0.0+41" from the installed Android package, or null where the app cannot
  /// read its own version (web, other platforms), so no number is made up.
  Future<String?> getLocalVersionLabel() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final name = await _channel.invokeMethod<String>('getVersionName');
      final code = await _channel.invokeMethod<int>('getBuildNumber');
      if (name == null || name.isEmpty) return null;
      return code == null ? name : '$name+$code';
    } catch (_) {
      return null;
    }
  }

  /// Only an HTTPS link to an .apk in the same GitHub repository as the update
  /// manifest is opened. A manifest or release body pointing anywhere else is
  /// treated as a failed check, never handed to the system browser.
  bool isTrustedApkUrl(String url) {
    final apk = Uri.tryParse(url);
    final manifest = Uri.tryParse(manifestUrl);
    if (apk == null || manifest == null) return false;
    if (apk.scheme != 'https' || apk.host != manifest.host || apk.host.isEmpty) {
      return false;
    }
    final repo = manifest.pathSegments.take(2).toList();
    return repo.length == 2 &&
        apk.pathSegments.length > 2 &&
        apk.pathSegments[0] == repo[0] &&
        apk.pathSegments[1] == repo[1] &&
        apk.path.toLowerCase().endsWith('.apk');
  }

  Future<AppUpdateInfo?> checkForUpdate({int? localBuildNumber}) async {
    final result = await checkForUpdateDetailed(localBuildNumber: localBuildNumber);
    return result.status == AppUpdateStatus.available ? result.update : null;
  }

  Future<AppUpdateCheckResult> checkForUpdateDetailed({int? localBuildNumber}) async {
    if (kIsWeb && localBuildNumber == null) {
      return const AppUpdateCheckResult(
        status: AppUpdateStatus.unsupported,
        errorMessage: "You're on Lakbay+ Web — refresh the page for the latest version.",
      );
    }

    try {
      final manifestUri = Uri.parse(manifestUrl);
      final bustedUri = manifestUri.replace(
        queryParameters: {
          ...manifestUri.queryParameters,
          't': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      );
      final res = await _client
          .get(
            bustedUri,
            headers: const {
              'User-Agent': 'LakbayPlus/1.0',
              'Accept': 'application/json',
            },
          )
          .timeout(_requestTimeout);

      AppUpdateInfo? remote;
      if (res.statusCode == 200) {
        remote = _parseManifest(res.body);
      } else if (res.statusCode == 404 && releaseApiUrl.isNotEmpty) {
        remote = await _fetchFromReleaseApi();
      }

      if (remote == null) {
        return const AppUpdateCheckResult(
          status: AppUpdateStatus.error,
          errorMessage: "Couldn't check for updates right now. Please try again in a moment.",
        );
      }

      final current = localBuildNumber ?? await getLocalBuildNumber();
      if (remote.buildNumber <= current) {
        return AppUpdateCheckResult(
          status: AppUpdateStatus.upToDate,
          localBuildNumber: current,
        );
      }
      return AppUpdateCheckResult(
        status: AppUpdateStatus.available,
        update: remote,
        localBuildNumber: current,
      );
    } catch (_) {
      return const AppUpdateCheckResult(
        status: AppUpdateStatus.error,
        errorMessage: "Couldn't check for updates right now. Please try again in a moment.",
      );
    }
  }

  AppUpdateInfo? _parseManifest(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return null;
    final remoteBuild = (decoded['build_number'] as num?)?.toInt();
    final version = (decoded['version'] ?? '').toString().trim();
    final apkUrl = (decoded['apk_url'] ?? '').toString().trim();
    if (remoteBuild == null || version.isEmpty || !isTrustedApkUrl(apkUrl)) {
      return null;
    }
    return AppUpdateInfo(
      buildNumber: remoteBuild,
      version: version,
      apkUrl: apkUrl,
      commit: decoded['commit']?.toString(),
    );
  }

  Future<AppUpdateInfo?> _fetchFromReleaseApi() async {
    final res = await _client
        .get(
          Uri.parse(releaseApiUrl),
          headers: const {
            'User-Agent': 'LakbayPlus/1.0',
            'Accept': 'application/vnd.github+json',
          },
        )
        .timeout(_requestTimeout);
    if (res.statusCode != 200) return null;
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) return null;
    final bodyText = (decoded['body'] ?? '').toString();
    final match = _versionInBodyPattern.firstMatch(bodyText);
    if (match == null) return null;
    final version = match.group(1)!;
    final remoteBuild = int.tryParse(match.group(2)!);
    if (remoteBuild == null) return null;

    final assets = decoded['assets'];
    if (assets is! List) return null;
    String? apkUrl;
    for (final raw in assets) {
      if (raw is! Map) continue;
      if (raw['name']?.toString() == 'app-release.apk') {
        final url = raw['browser_download_url']?.toString().trim();
        if (url != null && url.isNotEmpty) {
          apkUrl = url;
          break;
        }
      }
    }
    if (apkUrl == null || !isTrustedApkUrl(apkUrl)) return null;
    return AppUpdateInfo(
      buildNumber: remoteBuild,
      version: version,
      apkUrl: apkUrl,
    );
  }

  Future<bool> openUpdateUrl(String url) async {
    if (!isTrustedApkUrl(url)) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
