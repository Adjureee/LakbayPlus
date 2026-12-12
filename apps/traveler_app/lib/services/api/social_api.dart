part of '../lakbay_api_catalog_service.dart';

mixin _SocialApiMixin on _LakbayApiBase {
  Future<String?> fetchMyUsername(String accessToken) async =>
      (await fetchMyAccount(accessToken))?.username;

  /// Username, profile photo, cover, headline and location from the server.
  Future<({
    String? username,
    String? avatarUrl,
    String? coverUrl,
    String? headline,
    String? location,
  })?> fetchMyAccount(
    String accessToken,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/users/me'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      String? clean(Object? v) {
        final text = v?.toString().trim();
        return (text == null || text.isEmpty) ? null : text;
      }

      return (
        username: clean(decoded['username']),
        avatarUrl: clean(decoded['avatar_url']),
        coverUrl: clean(decoded['cover_url']),
        headline: clean(decoded['headline']),
        location: clean(decoded['location']),
      );
    } catch (_) {
      return null;
    }
  }

  /// Syncs editable traveler profile details (`PATCH /users/me`).
  Future<bool> updateMyProfile(
    String accessToken, {
    String? fullName,
    String? headline,
    String? location,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    final body = <String, dynamic>{
      if (fullName != null && fullName.trim().length >= 2)
        'full_name': fullName.trim(),
      if (headline != null) 'headline': headline.trim(),
      if (location != null) 'location': location.trim(),
    };
    if (body.isEmpty) return true;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .patch(
              Uri.parse('$base/users/me'),
              headers: _authHeaders(tok),
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 10)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// Uploads the traveler's profile photo (`POST /users/me/avatar`) and returns
  /// the saved photo address. Throws a [LakbayApiException] with the server's
  /// reason (too large, wrong type, too many uploads) when it is refused.
  Future<String> uploadMyAvatar(
    String accessToken, {
    Uint8List? fileBytes,
    String? filePath,
    String? filename,
    Duration timeout = const Duration(seconds: 60),
    String endpoint = 'avatar',
    String resultKey = 'avatar_url',
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) {
      throw const LakbayApiException("You're not connected to Lakbay.");
    }
    if (fileBytes == null && (filePath == null || filePath.trim().isEmpty)) {
      throw const LakbayApiException('No photo file was selected.');
    }
    final meta = _inferImageUploadMeta(
      bytes: fileBytes,
      rawFilename: filename ?? filePath,
    );
    http.Response res;
    try {
      res = await _sendAuthorized(accessToken, (tok) async {
        final req = http.MultipartRequest('POST', Uri.parse('$base/users/me/$endpoint'));
        req.headers['Authorization'] = 'Bearer $tok';
        req.files.add(
          fileBytes != null
              ? http.MultipartFile.fromBytes(
                  'file', fileBytes,
                  filename: meta.filename, contentType: meta.mediaType,
                )
              : await http.MultipartFile.fromPath(
                  'file', filePath!,
                  filename: meta.filename, contentType: meta.mediaType,
                ),
        );
        return http.Response.fromStream(await _client.send(req).timeout(timeout));
      });
    } on TimeoutException {
      throw const LakbayApiException(
        'The upload took too long. Check your connection and try again.',
      );
    } on LakbayApiException {
      rethrow;
    } catch (_) {
      throw const LakbayApiException(
        "Couldn't reach Lakbay. Check your connection and try again.",
      );
    }
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map) {
      final url = (decoded[resultKey] ?? '').toString().trim();
      if (url.isNotEmpty) return url;
      throw const LakbayApiException('The server did not return the new photo.');
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  /// Uploads the traveler's profile cover photo (`POST /users/me/cover`) and
  /// returns the saved address. Same refusals as [uploadMyAvatar].
  Future<String> uploadMyCover(
    String accessToken, {
    Uint8List? fileBytes,
    String? filePath,
    String? filename,
  }) =>
      uploadMyAvatar(
        accessToken,
        fileBytes: fileBytes,
        filePath: filePath,
        filename: filename,
        endpoint: 'cover',
        resultKey: 'cover_url',
      );

  /// Removes the cover photo (`DELETE /users/me/cover`), back to the default.
  Future<void> removeMyCover(String accessToken) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) {
      throw const LakbayApiException("You're not connected to Lakbay.");
    }
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .delete(
            Uri.parse('$base/users/me/cover'),
            headers: _authHeaders(tok, json: false),
          )
          .timeout(const Duration(seconds: 15)),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    throw LakbayApiException(
      _extractErrorMessage(_tryDecodeJson(res.body), res.statusCode),
      statusCode: res.statusCode,
    );
  }

  /// Soft-deletes the signed-in traveler's account (`DELETE /users/me`).
  Future<void> deleteMyAccount(String accessToken) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) {
      throw const LakbayApiException("You're not connected to Lakbay.");
    }
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .delete(
            Uri.parse('$base/users/me'),
            headers: _authHeaders(tok, json: false),
          )
          .timeout(const Duration(seconds: 15)),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    throw LakbayApiException(
      _extractErrorMessage(_tryDecodeJson(res.body), res.statusCode),
      statusCode: res.statusCode,
    );
  }

  /// Changes the username. Returns the saved (normalised) username; throws a
  /// [LakbayApiException] carrying the server's message when it is refused
  /// (for example "That username is already taken.").
  Future<String> updateMyUsername(String accessToken, String username) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) {
      throw const LakbayApiException("You're not connected to Lakbay.");
    }
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .patch(
            Uri.parse('$base/users/me'),
            headers: _authHeaders(tok),
            body: jsonEncode({'username': username.trim()}),
          )
          .timeout(const Duration(seconds: 10)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map) {
      return (decoded['username'] ?? username).toString();
    }
    throw LakbayApiException(
      res.statusCode == 422
          ? 'Use 3 to 30 letters, numbers, dots or underscores.'
          : _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  /// Travelers matching the start of a username or name (no emails).
  Future<List<UserSearchItem>> searchUsers(String accessToken, String query) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || query.trim().length < 2) {
      return const [];
    }
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/users/search').replace(
                queryParameters: {'q': query.trim()},
              ),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(UserSearchItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  // ── Personalized Top-5 Recommendations (weighted SAW by default) ──────────

  Future<TopPlacesResult?> fetchTopPlaces(
    String accessToken, {
    List<String> interests = const [],
    String travelMode = 'driving',
    double? totalBudgetPhp,
    int? adultCount,
    List<int> childAges = const [],
    int? dayCount,
    double? originLat,
    double? originLng,
    String rankingMethod = 'simple_additive_weighting',
    // The server caps this at 5 (its MAX_SUGGESTIONS).
    int? limit,
    // Fill the list with clearly labelled near matches when fewer fit exactly.
    bool fillToLimit = true,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    try {
      final res = await _client
          .post(
            Uri.parse('$base/recommendations/top-places'),
            headers: _authHeaders(accessToken),
            body: jsonEncode({
              if (interests.isNotEmpty) 'interests': interests,
              'travel_mode': travelMode,
              if (totalBudgetPhp != null && totalBudgetPhp > 0)
                'total_budget': totalBudgetPhp.toStringAsFixed(2),
              'adult_count': ?adultCount,
              if (childAges.isNotEmpty) 'child_ages': childAges,
              'day_count': ?dayCount,
              if (originLat != null && originLng != null)
                'origin': {'lat': originLat, 'lng': originLng},
              'ranking_method': rankingMethod,
              'limit': ?limit,
              'fill_to_limit': fillToLimit,
              'save_preference': false,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200 && res.statusCode != 201) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is Map<String, dynamic>) {
        return TopPlacesResult.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // ── Facebook-Style Friends & Public Traveler Profiles ──────────────────────

  Future<List<FriendListItem>> fetchFriends(
    String accessToken, {
    String? query,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final trimmed = query?.trim();
      final uri = Uri.parse('$base/friends').replace(
        queryParameters:
            trimmed != null && trimmed.isNotEmpty ? {'q': trimmed} : null,
      );
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(uri, headers: _authHeaders(tok, json: false))
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(FriendListItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<FriendRequestItem>> fetchFriendRequests(
    String accessToken, {
    String direction = 'incoming',
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/friends/requests')
                  .replace(queryParameters: {'direction': direction}),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(FriendRequestItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<FriendSearchResult>> searchTravelersWithFriendState(
    String accessToken,
    String query,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/friends/search')
                  .replace(queryParameters: {'q': query.trim()}),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(FriendSearchResult.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<TravelerPublicProfile?> fetchTravelerProfile(
    String accessToken,
    int userId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || userId <= 0) return null;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/users/$userId/profile'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return TravelerPublicProfile.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<List<FriendUserSummary>> listMutualFriends(
    String accessToken,
    int targetUserId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || targetUserId <= 0) {
      return const [];
    }
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/friends/$targetUserId/mutual'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(FriendUserSummary.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<({FriendRequestItem? request, FriendListItem? friend})>
      sendFriendRequest(
    String accessToken, {
    int? targetUserId,
    String? username,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) {
      return (request: null, friend: null);
    }
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .post(
            Uri.parse('$base/friends/requests'),
            headers: _authHeaders(tok),
            body: jsonEncode({
              'target_user_id': ?targetUserId,
              if (username != null && username.trim().isNotEmpty)
                'username': username.trim(),
            }),
          )
          .timeout(const Duration(seconds: 10)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode >= 200 &&
        res.statusCode < 300 &&
        decoded is Map<String, dynamic>) {
      if (decoded.containsKey('other_user')) {
        return (request: FriendRequestItem.fromJson(decoded), friend: null);
      }
      return (request: null, friend: FriendListItem.fromJson(decoded));
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  Future<FriendListItem?> acceptFriendRequest(
    String accessToken,
    int friendshipId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || friendshipId <= 0) return null;
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .post(
            Uri.parse('$base/friends/requests/$friendshipId/accept'),
            headers: _authHeaders(tok, json: false),
          )
          .timeout(const Duration(seconds: 10)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode >= 200 &&
        res.statusCode < 300 &&
        decoded is Map<String, dynamic>) {
      return FriendListItem.fromJson(decoded);
    }
    return null;
  }

  Future<bool> declineFriendRequest(
    String accessToken,
    int friendshipId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || friendshipId <= 0) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/friends/requests/$friendshipId/decline'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<bool> cancelFriendRequest(
    String accessToken,
    int friendshipId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || friendshipId <= 0) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .delete(
              Uri.parse('$base/friends/requests/$friendshipId'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<bool> unfriendTraveler(
    String accessToken,
    int friendUserId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || friendUserId <= 0) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .delete(
              Uri.parse('$base/friends/$friendUserId'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

}
