import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;
import '../models/api_results.dart';
import '../models/commute.dart';
import '../models/timeline_models.dart';
import '../models/travel_models.dart';
import '../models/weather_models.dart';
import 'env_config.dart';

export '../models/api_results.dart';

part 'api/catalog_api.dart';
part 'api/auth_api.dart';
part 'api/trips_api.dart';
part 'api/routes_api.dart';
part 'api/ai_api.dart';
part 'api/timeline_api.dart';
part 'api/weather_api.dart';
part 'api/notifications_api.dart';
part 'api/collab_api.dart';
part 'api/memories_api.dart';
part 'api/social_api.dart';

/// Wraps the real HTTP client to notice when a request cannot reach the server
/// at all (no network). A server that answers, even with an error, is reachable.
class _ReachabilityClient extends http.BaseClient {
  _ReachabilityClient(this._inner, this._onChanged);

  final http.Client _inner;
  final void Function(bool reachable) _onChanged;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      final response = await _inner.send(request);
      _onChanged(true);
      return response;
    } on http.ClientException {
      _onChanged(false);
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}

/// Bridge connecting `apps/traveler_app` to the Lakbay+ FastAPI backend
/// (`destinations`, `accommodations`, `transportations`, `auth`, `trips`, `routes`,
/// A random version-4 UUID naming this app install (see
/// [LakbayApiCatalogService.installId]).
String newInstallId([math.Random? random]) {
  final rng = random ?? math.Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// `ai`, and `weather`) plus public live FX rates. Fails over cleanly offline.

abstract class _LakbayApiBase {
  _LakbayApiBase({
    http.Client? client,
    this.baseUrlOverride,
    this.retryDelayOverride,
  }) {
    _client = _ReachabilityClient(client ?? http.Client(), _setReachable);
  }

  late final http.Client _client;

  /// False after a request failed to reach the server, true again after any
  /// answer. Drives the offline banner.
  bool isReachable = true;
  void Function()? onReachabilityChanged;

  void _setReachable(bool value) {
    if (isReachable == value) return;
    isReachable = value;
    onReachabilityChanged?.call();
  }
  final String? baseUrlOverride;
  final Future<void> Function(Duration delay)? retryDelayOverride;

  /// A random id for this app install, sent on signed-out calls only. The server
  /// counts guest AI allowances per install, so phones that share one mobile-data
  /// address do not use up each other's chats. It names the install, not the
  /// traveler or the phone.
  String? installId;

  /// Optional callback invoked when a bearer-authenticated request receives
  /// 401 Unauthorized, returning a refreshed access token for one retry.
  Future<String?> Function()? onUnauthorizedRefresh;

  bool lastDestinationsFetchFailed = false;

  /// Whether that failure may clear by itself: no answer in time, or a
  /// server error or rate limit (a sleeping server answers 502/503 while it
  /// starts). A 404 or a malformed answer will not fix itself by waiting.
  bool lastDestinationsFailureTransient = false;

  Future<http.Response> _sendAuthorized(
    String accessToken,
    Future<http.Response> Function(String token) send,
  ) async {
    final first = await send(accessToken);
    if (first.statusCode != 401 || onUnauthorizedRefresh == null) {
      return first;
    }
    final nextToken = (await onUnauthorizedRefresh!() ?? '').trim();
    if (nextToken.isEmpty || nextToken == accessToken) {
      return first;
    }
    return send(nextToken);
  }

  /// Sends a POST request with bearer auth (and 401 refresh retry) when
  /// signed in, or directly to [guestPath] when signed out or if 401 persists.
  Future<http.Response> _postAuthedOrGuest({
    required String? accessToken,
    required String authedPath,
    required String guestPath,
    required String encodedBody,
    required Duration timeout,
  }) async {
    Future<http.Response> postGuest() => _client
        .post(
          Uri.parse('$_base$guestPath'),
          headers: {
            'Content-Type': 'application/json',
            'X-Lakbay-Install': ?installId,
          },
          body: encodedBody,
        )
        .timeout(timeout);

    final token = (accessToken ?? '').trim();
    if (token.isEmpty) return postGuest();
    final res = await _sendAuthorized(
      token,
      (tok) => _client
          .post(
            Uri.parse('$_base$authedPath'),
            headers: _authHeaders(tok),
            body: encodedBody,
          )
          .timeout(timeout),
    );
    return res.statusCode == 401 ? postGuest() : res;
  }

  String get _base {
    final raw = baseUrlOverride ?? EnvConfig.lakbayApiBaseUrl;
    return raw.trim().replaceAll(RegExp(r'/+$'), '');
  }

  bool get isConfigured => _base.isNotEmpty;

  String? lastTripErrorMessage;
  String? lastTimelineErrorCode;
  String? lastTimelineErrorMessage;

  Map<String, String> _authHeaders(String accessToken, {bool json = true}) => {
        'Authorization': 'Bearer $accessToken',
        if (json) 'Content-Type': 'application/json',
      };

}

class LakbayApiCatalogService extends _LakbayApiBase
    with
        _CatalogApiMixin,
        _AuthApiMixin,
        _TripsApiMixin,
        _RoutesApiMixin,
        _AiApiMixin,
        _TimelineApiMixin,
        _WeatherApiMixin,
        _NotificationsApiMixin,
        _CollabApiMixin,
        _MemoriesApiMixin,
        _SocialApiMixin {
  LakbayApiCatalogService({
    super.client,
    super.baseUrlOverride,
    super.retryDelayOverride,
  });

  static List<int> dedupConsecutiveIds(List<int> ids) {
    final out = <int>[];
    for (final id in ids) {
      if (id <= 0) continue;
      if (out.isEmpty || out.last != id) {
        out.add(id);
      }
    }
    return out;
  }

  /// [origin] is where the traveler starts (usually their GPS position); the
  /// route then begins there instead of at the first stop.

  /// Decodes Google / OSRM precision-5 encoded polyline strings into coordinates.
  static List<GeoPoint> decodePolyline5(String encoded) {
    final points = <GeoPoint>[];
    var index = 0;
    var lat = 0;
    var lng = 0;

    while (index < encoded.length) {
      var shift = 0;
      var result = 0;
      int byte;
      do {
        if (index >= encoded.length) return points;
        byte = encoded.codeUnitAt(index++) - 63;
        result += (byte & 0x1f) * (1 << shift);
        shift += 5;
      } while (byte >= 0x20);
      // Avoid Dart bitwise NOT (~) which produces unsigned 32-bit values on Web JS.
      final halfLat = result ~/ 2;
      final dLat = (result & 1) != 0 ? -(halfLat + 1) : halfLat;
      lat += dLat;

      shift = 0;
      result = 0;
      do {
        if (index >= encoded.length) return points;
        byte = encoded.codeUnitAt(index++) - 63;
        result += (byte & 0x1f) * (1 << shift);
        shift += 5;
      } while (byte >= 0x20);
      final halfLng = result ~/ 2;
      final dLng = (result & 1) != 0 ? -(halfLng + 1) : halfLng;
      lng += dLng;

      final decodedLat = lat / 1e5;
      final decodedLng = lng / 1e5;
      if (decodedLat.isFinite &&
          decodedLng.isFinite &&
          decodedLat >= -90.0 &&
          decodedLat <= 90.0 &&
          decodedLng >= -180.0 &&
          decodedLng <= 180.0) {
        points.add(GeoPoint(lat: decodedLat, lng: decodedLng));
      }
    }
    return points;
  }
}

({MediaType mediaType, String filename}) _inferImageUploadMeta({
  Uint8List? bytes,
  String? rawFilename,
}) {
  var ext = 'jpg';
  var subtype = 'jpeg';
  if (bytes != null && bytes.length >= 12) {
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      ext = 'png';
      subtype = 'png';
    } else if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      ext = 'webp';
      subtype = 'webp';
    }
  } else if (rawFilename != null) {
    final lower = rawFilename.toLowerCase();
    if (lower.endsWith('.png')) {
      ext = 'png';
      subtype = 'png';
    } else if (lower.endsWith('.webp')) {
      ext = 'webp';
      subtype = 'webp';
    }
  }
  final cleanedName = (rawFilename ?? '').trim().isNotEmpty
      ? rawFilename!.trim().split(RegExp(r'[/\\]')).last
      : 'memory.$ext';
  final hasKnownExt = RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false)
      .hasMatch(cleanedName);
  return (
    mediaType: MediaType('image', subtype),
    filename: hasKnownExt ? cleanedName : '$cleanedName.$ext',
  );
}

int _openWeatherCodeToWmo(int? code) {
    if (code == null) return 2;
    if (code >= 0 && code <= 99) return code;
    if (code == 800) return 0;
    if (code == 801) return 1;
    if (code == 802) return 2;
    if (code >= 803) return 3;
    if (code >= 200 && code < 300) return 95;
    if (code >= 300 && code < 600) return 80;
    if (code >= 700 && code < 800) return 45;
    return 2;
  }

dynamic _tryDecodeJson(String body) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

String _extractErrorMessage(dynamic decoded, int statusCode) {
    if (decoded is Map) {
      final err = decoded['error'];
      if (err is Map && err['message'] != null) {
        return err['message'].toString();
      }
      final detail = decoded['detail'];
      if (detail is Map && detail['message'] != null) {
        return detail['message'].toString();
      }
      if (detail != null) {
        return detail.toString();
      }
      if (decoded['message'] != null) {
        return decoded['message'].toString();
      }
    }
    return 'Request failed with status $statusCode.';
  }

String? _extractErrorCode(dynamic decoded) {
    if (decoded is Map) {
      final err = decoded['error'];
      if (err is Map && err['code'] != null) {
        return err['code'].toString();
      }
      final detail = decoded['detail'];
      if (detail is Map && detail['code'] != null) {
        return detail['code'].toString();
      }
      if (decoded['code'] != null) {
        return decoded['code'].toString();
      }
    }
    return null;
  }

int? _extractRetryAfterSeconds(
    dynamic decoded,
    Map<String, String> headers,
  ) {
    if (decoded is Map) {
      final err = decoded['error'];
      final details = err is Map ? err['details'] : null;
      if (details is Map && details['retry_after_seconds'] != null) {
        final v = (details['retry_after_seconds'] as num?)?.toInt();
        if (v != null && v > 0) return v;
      }
    }
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'retry-after') {
        final v = int.tryParse(entry.value.trim());
        if (v != null && v > 0) return v;
      }
    }
    return null;
  }

double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }
