part of '../lakbay_api_catalog_service.dart';

mixin _MemoriesApiMixin on _LakbayApiBase {
  // ── Trip Memories (Replaced Bookings) ──────────────────────────────────────

  Future<List<TripMemoryItem>> listTripMemories(
    String accessToken,
    int tripId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _client
          .get(
            Uri.parse('$base/trips/$tripId/memories'),
            headers: _authHeaders(accessToken, json: false),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TripMemoryItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<({String imageUrl, String? publicId})?> uploadTripMemoryPhoto(
    String accessToken,
    int tripId, {
    Uint8List? fileBytes,
    String? filename,
    String? filePath,
    void Function(String status)? onProgress,
    Duration? timeoutOverride,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    if (fileBytes == null && (filePath == null || filePath.trim().isEmpty)) {
      throw const LakbayApiException('No photo file was selected.');
    }

    final meta = _inferImageUploadMeta(
      bytes: fileBytes,
      rawFilename: filename ?? filePath,
    );
    final timeout = timeoutOverride ?? const Duration(seconds: 60);

    for (var attempt = 0; attempt < 2; attempt++) {
      onProgress?.call(
        attempt == 0 ? 'Uploading photo…' : 'Retrying photo upload…',
      );
      final req = http.MultipartRequest(
        'POST',
        Uri.parse('$base/trips/$tripId/memories/upload'),
      );
      req.headers['Authorization'] = 'Bearer $accessToken';
      if (fileBytes != null) {
        req.files.add(
          http.MultipartFile.fromBytes(
            'file',
            fileBytes,
            filename: meta.filename,
            contentType: meta.mediaType,
          ),
        );
      } else {
        req.files.add(
          await http.MultipartFile.fromPath(
            'file',
            filePath!,
            filename: meta.filename,
            contentType: meta.mediaType,
          ),
        );
      }

      try {
        final streamed = await _client.send(req).timeout(timeout);
        final body = await streamed.stream.bytesToString();
        final decoded = _tryDecodeJson(body);
        if (streamed.statusCode == 200 || streamed.statusCode == 201) {
          if (decoded is Map<String, dynamic>) {
            return (
              imageUrl: (decoded['image_url'] ?? '').toString(),
              publicId: decoded['cloudinary_public_id']?.toString(),
            );
          }
          return null;
        }
        final code = decoded is Map && decoded['error'] is Map
            ? (decoded['error'] as Map)['code']?.toString()
            : null;
        final isRetryable = streamed.statusCode >= 500 && attempt == 0;
        if (!isRetryable) {
          throw LakbayApiException(
            _extractErrorMessage(decoded, streamed.statusCode),
            statusCode: streamed.statusCode,
            code: code,
          );
        }
      } on LakbayApiException {
        rethrow;
      } catch (e) {
        if (attempt == 1) {
          throw LakbayApiException(
            e is TimeoutException
                ? 'Photo upload timed out. Saved to your outbox so you can retry.'
                : 'Network error while uploading photo.',
            code: 'network_error',
          );
        }
      }
    }
    return null;
  }

  Future<TripMemoryItem?> createTripMemory(
    String accessToken,
    int tripId, {
    required String imageUrl,
    String? cloudinaryPublicId,
    int? destinationId,
    String? caption,
    String? locationTag,
    bool isPublic = false,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final res = await _client
        .post(
          Uri.parse('$base/trips/$tripId/memories'),
          headers: _authHeaders(accessToken),
          body: jsonEncode({
            'image_url': imageUrl,
            'cloudinary_public_id': ?cloudinaryPublicId,
            'destination_id': ?destinationId,
            if (caption != null && caption.trim().isNotEmpty)
              'caption': caption.trim(),
            if (locationTag != null && locationTag.trim().isNotEmpty)
              'location_tag': locationTag.trim(),
            'is_public': isPublic,
          }),
        )
        .timeout(const Duration(seconds: 20));
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (decoded is Map<String, dynamic>) {
        return TripMemoryItem.fromJson(decoded);
      }
      return null;
    }
    final code = decoded is Map && decoded['error'] is Map
        ? (decoded['error'] as Map)['code']?.toString()
        : null;
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
      code: code,
    );
  }

  Future<({bool confirmed, int? likeCount})> likeTripMemory(
    String accessToken,
    int tripId,
    int memoryId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) {
      return (confirmed: false, likeCount: null);
    }
    try {
      final res = await _client
          .post(
            Uri.parse('$base/trips/$tripId/memories/$memoryId/likes'),
            headers: _authHeaders(accessToken, json: false),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 || res.statusCode == 201) {
        final decoded = _tryDecodeJson(res.body);
        if (decoded is Map<String, dynamic> &&
            decoded.containsKey('like_count')) {
          return (
            confirmed: true,
            likeCount: (decoded['like_count'] as num?)?.toInt(),
          );
        }
        return (confirmed: true, likeCount: null);
      }
      return (confirmed: false, likeCount: null);
    } catch (_) {
      return (confirmed: false, likeCount: null);
    }
  }

  Future<bool> deleteTripMemory(
    String accessToken,
    int tripId,
    int memoryId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _client
          .delete(
            Uri.parse('$base/trips/$tripId/memories/$memoryId'),
            headers: _authHeaders(accessToken, json: false),
          )
          .timeout(const Duration(seconds: 8));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<TripMemoryItem?> updateTripMemoryVisibility(
    String accessToken,
    int tripId,
    int memoryId, {
    required bool isPublic,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    try {
      final res = await _client
          .patch(
            Uri.parse('$base/trips/$tripId/memories/$memoryId'),
            headers: _authHeaders(accessToken),
            body: jsonEncode({'is_public': isPublic}),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = _tryDecodeJson(res.body);
        if (decoded is Map<String, dynamic>) {
          return TripMemoryItem.fromJson(decoded);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<List<PublicDestinationMemory>> fetchPublicDestinationMemories(
    int destinationId, {
    int limit = 20,
    int offset = 0,
  }) async {
    final base = _base;
    if (base.isEmpty) return const [];
    try {
      final res = await _client
          .get(
            Uri.parse(
              '$base/destinations/$destinationId/memories?limit=$limit&offset=$offset',
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = _tryDecodeJson(res.body);
        if (decoded is List) {
          return decoded
              .whereType<Map<String, dynamic>>()
              .map(PublicDestinationMemory.fromJson)
              .toList();
        }
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  // ── Reports, Reviews & ISO/IEC 25010 App Assessment ────────────────────────

  Future<List<int>?> downloadTripReportPdf(
    String accessToken,
    int tripId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/trips/$tripId/reports/pdf'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 20)),
      );
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        return res.bodyBytes;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<List<TripReviewItem>> listTripReviews(
    String accessToken,
    int tripId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _client
          .get(
            Uri.parse('$base/trips/$tripId/reviews'),
            headers: _authHeaders(accessToken, json: false),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TripReviewItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<TripReviewItem?> submitTripReview(
    String accessToken,
    int tripId, {
    int? destinationId,
    required int postTripRating,
    required int accuracyRating,
    required int routeEfficiencyRating,
    required int budgetAdherenceRating,
    required int overallExperienceRating,
    String? comments,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final res = await _client
        .post(
          Uri.parse('$base/trips/$tripId/reviews'),
          headers: _authHeaders(accessToken),
          body: jsonEncode({
            'destination_id': ?destinationId,
            'post_trip_rating': postTripRating,
            'accuracy_rating': accuracyRating,
            'route_efficiency_rating': routeEfficiencyRating,
            'budget_adherence_rating': budgetAdherenceRating,
            'overall_experience_rating': overallExperienceRating,
            if (comments != null && comments.trim().isNotEmpty)
              'comments': comments.trim(),
          }),
        )
        .timeout(const Duration(seconds: 10));
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (decoded is Map<String, dynamic>) {
        return TripReviewItem.fromJson(decoded);
      }
      return null;
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  Future<AppAssessmentData?> submitAppAssessment(
    String accessToken,
    int tripId, {
    required int functionalSuitabilityRating,
    required int informationAccuracyRating,
    required int performanceRating,
    required int interactionRating,
    required int reliabilityRating,
    required int sharingClarityRating,
    String? comment,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final res = await _client
        .post(
          Uri.parse('$base/trips/$tripId/app-assessment'),
          headers: _authHeaders(accessToken),
          body: jsonEncode({
            'functional_suitability_rating': functionalSuitabilityRating,
            'information_accuracy_rating': informationAccuracyRating,
            'performance_rating': performanceRating,
            'interaction_rating': interactionRating,
            'reliability_rating': reliabilityRating,
            'sharing_clarity_rating': sharingClarityRating,
            if (comment != null && comment.trim().isNotEmpty)
              'comment': comment.trim(),
            'app_version': '1.0.0',
          }),
        )
        .timeout(const Duration(seconds: 10));
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (decoded is Map<String, dynamic>) {
        return AppAssessmentData.fromJson(decoded);
      }
      return null;
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

}
