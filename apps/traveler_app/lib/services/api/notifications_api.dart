part of '../lakbay_api_catalog_service.dart';

mixin _NotificationsApiMixin on _LakbayApiBase {
  // ── Notifications ──────────────────────────────────────────────────────────

  Future<List<AppNotificationItem>> fetchNotifications(
    String accessToken, {
    bool unreadOnly = false,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/notifications?unread_only=$unreadOnly&limit=50'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(AppNotificationItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<int> getUnreadNotificationCount(String accessToken) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return 0;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/notifications/unread-count'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 6)),
      );
      if (res.statusCode != 200) return 0;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is Map<String, dynamic>) {
        return (decoded['unread_count'] as num?)?.toInt() ?? 0;
      }
      return 0;
    } catch (_) {
      return 0;
    }
  }

  Future<bool> markNotificationRead(
    String accessToken,
    int notificationId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .patch(
              Uri.parse('$base/notifications/$notificationId/read'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 6)),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<bool> markAllNotificationsRead(String accessToken) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .patch(
              Uri.parse('$base/notifications/read-all'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 6)),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<bool> registerDevicePushToken(
    String accessToken, {
    required String deviceToken,
    String platform = 'android',
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || deviceToken.trim().isEmpty) {
      return false;
    }
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/notifications/device-tokens'),
              headers: _authHeaders(tok),
              body: jsonEncode({
                'device_token': deviceToken.trim(),
                'platform': platform,
              }),
            )
            .timeout(const Duration(seconds: 8)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<bool> unregisterDevicePushToken(
    String accessToken, {
    required String deviceToken,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || deviceToken.trim().isEmpty) {
      return false;
    }
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .delete(
              Uri.parse('$base/notifications/device-tokens').replace(
                queryParameters: {'device_token': deviceToken.trim()},
              ),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

}
