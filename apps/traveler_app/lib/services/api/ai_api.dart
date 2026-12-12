part of '../lakbay_api_catalog_service.dart';

mixin _AiApiMixin on _LakbayApiBase {
  Future<AiChatResult> aiChat(
    String? accessToken, {
    required String message,
    List<Map<String, String>> history = const [],
    Map<String, dynamic>? planningState,
    int inputRevision = 0,
    String modelRole = 'default',
    String language = 'auto',
    bool isOnboarding = false,
    void Function(int waitSeconds)? onRateLimitRetry,
    Future<void> Function(Duration delay)? retryDelay,
  }) async {
    final base = _base;
    if (base.isEmpty) {
      return const AiChatFailure(
        code: 'not_configured',
        message: "Lakbay AI isn't connected to the server, so I can't answer right now.",
      );
    }
    // Signed out or expired-token fallback: rate-limited guest endpoint.
    try {
      final payload = <String, dynamic>{
        'message': message,
        'history': history,
        'use_rag': true,
        'model_role': modelRole,
        'language': language,
        if (isOnboarding) 'is_onboarding': true,
        'planning_state': ?planningState,
        if (planningState != null) 'input_revision': inputRevision,
      };
      final encodedBody = jsonEncode(payload);
      Future<http.Response> sendOnce() => _postAuthedOrGuest(
            accessToken: accessToken,
            authedPath: '/ai/chat',
            guestPath: '/ai/chat/guest',
            encodedBody: encodedBody,
            timeout: const Duration(seconds: 45),
          );
      var res = await sendOnce();
      var decoded = _tryDecodeJson(res.body);
      final retryRunner = retryDelay ?? retryDelayOverride;
      if (res.statusCode == 429 &&
          (onRateLimitRetry != null || retryRunner != null)) {
        final errorCode = _extractErrorCode(decoded);
        final isRateLimit = errorCode == null ||
            errorCode == 'groq_rate_limit_exceeded' ||
            errorCode == 'ai_rate_limit_exceeded';
        final retryAfter = _extractRetryAfterSeconds(decoded, res.headers);
        if (isRateLimit &&
            retryAfter != null &&
            retryAfter >= 0 &&
            retryAfter <= 8) {
          final waitSeconds = retryAfter.clamp(1, 8);
          onRateLimitRetry?.call(waitSeconds);
          await (retryRunner ?? Future<void>.delayed)(
            Duration(seconds: waitSeconds),
          );
          res = await sendOnce();
          decoded = _tryDecodeJson(res.body);
        }
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final code = _extractErrorCode(decoded) ??
            (res.statusCode == 429 ? 'groq_rate_limit_exceeded' : 'ai_chat_failed');
        return AiChatFailure(
          code: code,
          message: _extractErrorMessage(decoded, res.statusCode),
          statusCode: res.statusCode,
          // A daily limit lifts tomorrow, not after a countdown.
          retryAfterSeconds: AiChatFailure.dailyLimitCodes.contains(code)
              ? null
              : _extractRetryAfterSeconds(decoded, res.headers),
        );
      }
      if (decoded is! Map<String, dynamic>) {
        return const AiChatFailure(
          code: 'ai_chat_failed',
          message: 'Lakbay AI returned an unexpected response. Please try again.',
        );
      }
      final reply = (decoded['chat_response'] ?? '').toString().trim();
      if (reply.isEmpty) {
        return const AiChatFailure(
          code: 'ai_chat_failed',
          message: 'Lakbay AI returned an empty response. Please try again.',
        );
      }
      return AiChatSuccess(
        aiGenerationRunId: (decoded['ai_generation_run_id'] as num?)?.toInt(),
        replyText: reply,
        modelId: (decoded['model_id'] ?? 'lakbay-api').toString(),
        results: (decoded['results'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(),
        retrievedContext:
            (decoded['retrieved_context'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .toList(),
        planning: decoded['planning'] is Map<String, dynamic>
            ? decoded['planning'] as Map<String, dynamic>
            : null,
      );
    } catch (_) {
      return const AiChatFailure(
        code: 'network_error',
        message: "I couldn't reach Lakbay AI just now. Check your connection and try again.",
      );
    }
  }

  /// Quick structured trip draft from the backend (guest or signed in).
  /// Returns the draft JSON plus the model that wrote it, or null on failure.
  Future<({Map<String, dynamic> draft, String modelId, String provider})?>
      aiTripDraft({
    String? accessToken,
    required String message,
    List<Map<String, String>> history = const [],
    String? currentLocation,
    double? userLat,
    double? userLng,
    List<String> preferredVibes = const [],
    bool strictBudget = false,
    int defaultDays = 3,
    String language = 'auto',
  }) async {
    final base = _base;
    if (base.isEmpty) return null;
    final token = (accessToken ?? '').trim();
    try {
      final encodedPayload = jsonEncode({
        'message': message,
        'history': history,
        'current_location': ?currentLocation,
        if (userLat != null && userLng != null) 'user_lat': userLat,
        if (userLat != null && userLng != null) 'user_lng': userLng,
        'preferred_vibes': preferredVibes.take(10).toList(),
        'strict_budget': strictBudget,
        'default_days': defaultDays.clamp(1, 14),
        'language': language,
      });
      Future<http.Response> sendReq(String? tok) => _client
          .post(
            Uri.parse('$base/ai/trip-draft'),
            headers: {
              if (tok != null && tok.isNotEmpty) 'Authorization': 'Bearer $tok',
              'Content-Type': 'application/json',
            },
            body: encodedPayload,
          )
          .timeout(const Duration(seconds: 45));

      var res = token.isEmpty
          ? await sendReq(null)
          : await _sendAuthorized(token, sendReq);
      if (token.isNotEmpty && res.statusCode == 401) {
        res = await sendReq(null);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final draft = decoded['draft'];
      if (draft is! Map<String, dynamic>) return null;
      return (
        draft: draft,
        modelId: (decoded['model_id'] ?? 'lakbay-api').toString(),
        provider: (decoded['provider'] ?? 'lakbay-api').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<AiItineraryResult> generateAiItineraries(
    String? accessToken, {
    required double totalBudgetPhp,
    required int travelerCount,
    required int dayCount,
    required List<int> destinationIds,
    List<int> accommodationIds = const [],
    List<int> transportationIds = const [],
    List<String> interests = const [],
    Map<String, dynamic>? planningState,
    int inputRevision = 0,
    String? travelStyle,
    String? specialRequirements,
    bool strictBudgetFilter = false,
    String language = 'auto',
    void Function(int waitSeconds)? onRateLimitRetry,
    Future<void> Function(Duration delay)? retryDelay,
  }) async {
    final base = _base;
    if (base.isEmpty || destinationIds.isEmpty) {
      return const AiItineraryFailure(
        code: 'not_configured',
        message: 'Pick at least one destination first.',
      );
    }
    try {
      final encodedPayload = jsonEncode({
        'total_budget': totalBudgetPhp.clamp(100, 9999999).toStringAsFixed(2),
        'traveler_count': travelerCount.clamp(1, 100),
        'day_count': dayCount.clamp(1, 30),
        'destination_ids': destinationIds.toSet().take(10).toList(),
        if (accommodationIds.isNotEmpty)
          'accommodation_ids': accommodationIds.toSet().toList(),
        if (transportationIds.isNotEmpty)
          'transportation_ids': transportationIds.toSet().toList(),
        if (interests.isNotEmpty) 'interests': interests.take(15).toList(),
        if (travelStyle != null && travelStyle.isNotEmpty)
          'travel_style': travelStyle,
        if (specialRequirements != null && specialRequirements.isNotEmpty)
          'special_requirements': specialRequirements,
        'language': language,
        'planning_state': ?planningState,
        'input_revision': inputRevision,
        'strict_budget_filter': strictBudgetFilter,
      });

      Future<http.Response> sendOnce() => _postAuthedOrGuest(
            accessToken: accessToken,
            authedPath: '/ai/itineraries/generate',
            guestPath: '/ai/itineraries/generate/guest',
            encodedBody: encodedPayload,
            timeout: const Duration(seconds: 45),
          );

      var res = await sendOnce();
      var decoded = _tryDecodeJson(res.body);
      var errorCode = _extractErrorCode(decoded);

      if (res.statusCode == 429 &&
          (errorCode == 'groq_rate_limit_exceeded' ||
              errorCode == 'groq_model_rate_limit_exceeded' ||
              errorCode == null)) {
        final retryAfter =
            _extractRetryAfterSeconds(decoded, res.headers) ?? 3;
        final waitSeconds = retryAfter.clamp(1, 10);
        onRateLimitRetry?.call(waitSeconds);
        await (retryDelay ?? retryDelayOverride ?? Future<void>.delayed)(
          Duration(seconds: waitSeconds),
        );
        res = await sendOnce();
        decoded = _tryDecodeJson(res.body);
        errorCode = _extractErrorCode(decoded);
      }

      if (res.statusCode < 200 || res.statusCode >= 300) {
        return AiItineraryFailure(
          code: errorCode ??
              (res.statusCode == 429
                  ? 'groq_rate_limit_exceeded'
                  : 'ai_generation_failed'),
          message: _extractErrorMessage(decoded, res.statusCode),
          statusCode: res.statusCode,
          retryAfterSeconds: _extractRetryAfterSeconds(decoded, res.headers),
        );
      }

      if (decoded is! Map<String, dynamic>) {
        return const AiItineraryFailure(
          code: 'ai_generation_failed',
          message: 'Unexpected itinerary response.',
        );
      }
      final options = (decoded['options'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (options.isEmpty) {
        return const AiItineraryFailure(
          code: 'ai_generation_failed',
          message: "I couldn't draft that one. Try again.",
        );
      }
      return AiItinerarySuccess(
        generationRunId:
            (decoded['selected_generation_run_id'] as num?)?.toInt(),
        options: options,
        planningPreview: decoded['planning_preview'] is Map<String, dynamic>
            ? decoded['planning_preview'] as Map<String, dynamic>
            : null,
      );
    } catch (_) {
      return const AiItineraryFailure(
        code: 'network_error',
        message: "Couldn't reach Lakbay AI. Check your connection and try again.",
      );
    }
  }

  Future<({bool ok, Map<String, dynamic>? data, String? error})>
      refineItineraryPreview(
    String accessToken, {
    required String scope,
    required String instruction,
    required List<Map<String, dynamic>> days,
    List<int> destinationIds = const [],
    int? targetDayNumber,
    int? targetActivityIndex,
    String? pace,
    double? totalBudgetPhp,
    int travelerCount = 1,
    String language = 'auto',
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) {
      return (
        ok: false,
        data: null,
        error: 'Sign in to preview AI itinerary refinements.',
      );
    }
    final payload = <String, dynamic>{
      'scope': scope,
      'instruction': instruction.trim(),
      'days': days,
      if (destinationIds.isNotEmpty) 'destination_ids': destinationIds,
      'target_day_number': ?targetDayNumber,
      'target_activity_index': ?targetActivityIndex,
      'pace': ?pace,
      if (totalBudgetPhp != null && totalBudgetPhp > 0)
        'total_budget': totalBudgetPhp.toStringAsFixed(2),
      'traveler_count': travelerCount.clamp(1, 100),
      'language': language,
    };
    try {
      final encoded = jsonEncode(payload);
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/ai/itineraries/refine'),
              headers: _authHeaders(tok),
              body: encoded,
            )
            .timeout(const Duration(seconds: 40)),
      );
      final decoded = _tryDecodeJson(res.body);
      if (res.statusCode >= 200 &&
          res.statusCode < 300 &&
          decoded is Map<String, dynamic>) {
        return (ok: true, data: decoded, error: null);
      }
      return (
        ok: false,
        data: null,
        error: _extractErrorMessage(decoded, res.statusCode),
      );
    } catch (_) {
      return (
        ok: false,
        data: null,
        error: 'Could not reach Lakbay AI for a refinement preview right now.',
      );
    }
  }

  /// Calls `POST /planning/draft` to build a deterministic itinerary from the
  /// catalog without using any AI model (available to guests and signed-in).
  Future<({
    List<Map<String, dynamic>> options,
    String sourceLabel,
    Map<String, dynamic>? planningPreview,
  })?> buildPlanningDraft(
    String? accessToken, {
    Map<String, dynamic>? planningState,
    int inputRevision = 0,
    String? city,
    String? query,
    int maxPlaces = 5,
    int optionCount = 2,
  }) async {
    final base = _base;
    if (base.isEmpty) return null;
    try {
      final encodedPayload = jsonEncode({
        'input_revision': inputRevision,
        'state': planningState ?? const <String, dynamic>{},
        if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
        if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
        'max_places': maxPlaces.clamp(1, 10),
        'option_count': optionCount.clamp(1, 2),
      });
      final token = (accessToken ?? '').trim();
      Future<http.Response> sendReq(String? tok) => _client
          .post(
            Uri.parse('$base/planning/draft'),
            headers: {
              if (tok != null && tok.isNotEmpty) 'Authorization': 'Bearer $tok',
              'Content-Type': 'application/json',
            },
            body: encodedPayload,
          )
          .timeout(const Duration(seconds: 25));

      var res = token.isEmpty
          ? await sendReq(null)
          : await _sendAuthorized(token, sendReq);
      if (token.isNotEmpty && res.statusCode == 401) {
        res = await sendReq(null);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final options = (decoded['options'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (options.isEmpty) return null;
      return (
        options: options,
        sourceLabel: (decoded['source_label'] ??
                "Built from Lakbay's catalog, without AI")
            .toString(),
        planningPreview: decoded['planning_preview'] is Map<String, dynamic>
            ? decoded['planning_preview'] as Map<String, dynamic>
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  /// Saves the trip's itinerary timeline as the next revision. The server rebuilds the
  /// timeline from the planning state; nothing built here is sent. Needs a signed-in
  /// traveler who can manage the trip. Returns the revision number, or null.
  // ── Background AI Job & Run Recovery ──────────────────────────────────────

  Future<AiRunStatusItem?> startAiChatJob(
    String accessToken, {
    required String message,
    List<Map<String, String>> history = const [],
    String modelRole = 'default',
    String language = 'auto',
    bool isOnboarding = false,
    Map<String, dynamic>? planningState,
    int inputRevision = 0,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/ai/jobs/chat'),
              headers: _authHeaders(tok),
              body: jsonEncode({
                'message': message,
                'history': history,
                'use_rag': true,
                'model_role': modelRole,
                'language': language,
                if (isOnboarding) 'is_onboarding': true,
                'planning_state': ?planningState,
                if (planningState != null) 'input_revision': inputRevision,
              }),
            )
            .timeout(const Duration(seconds: 15)),
      );
      if (res.statusCode != 200 && res.statusCode != 202) return null;
      final decoded = _tryDecodeJson(res.body);
      return decoded is Map<String, dynamic>
          ? AiRunStatusItem.fromJson(decoded)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<AiRunStatusItem?> startAiItineraryJob(
    String accessToken, {
    required double totalBudgetPhp,
    required int travelerCount,
    required int dayCount,
    required List<int> destinationIds,
    List<int> accommodationIds = const [],
    List<int> transportationIds = const [],
    List<String> interests = const [],
    Map<String, dynamic>? planningState,
    int inputRevision = 0,
    String? travelStyle,
    String? specialRequirements,
    bool strictBudgetFilter = false,
    String language = 'auto',
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || destinationIds.isEmpty) {
      return null;
    }
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/ai/jobs/itineraries'),
              headers: _authHeaders(tok),
              body: jsonEncode({
                'total_budget': totalBudgetPhp.clamp(100, 9999999).toStringAsFixed(2),
                'traveler_count': travelerCount.clamp(1, 100),
                'day_count': dayCount.clamp(1, 30),
                'destination_ids': destinationIds.toSet().take(10).toList(),
                if (accommodationIds.isNotEmpty)
                  'accommodation_ids': accommodationIds.toSet().toList(),
                if (transportationIds.isNotEmpty)
                  'transportation_ids': transportationIds.toSet().toList(),
                if (interests.isNotEmpty)
                  'interests': interests.take(15).toList(),
                if (travelStyle != null && travelStyle.isNotEmpty)
                  'travel_style': travelStyle,
                if (specialRequirements != null &&
                    specialRequirements.isNotEmpty)
                  'special_requirements': specialRequirements,
                'language': language,
                'planning_state': ?planningState,
                'input_revision': inputRevision,
                'strict_budget_filter': strictBudgetFilter,
              }),
            )
            .timeout(const Duration(seconds: 15)),
      );
      if (res.statusCode != 200 && res.statusCode != 202) return null;
      final decoded = _tryDecodeJson(res.body);
      return decoded is Map<String, dynamic>
          ? AiRunStatusItem.fromJson(decoded)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<AiRunStatusItem?> fetchAiRunStatus(
    String accessToken,
    int runId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || runId <= 0) return null;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/ai/runs/$runId'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      if (res.statusCode != 200) return null;
      final decoded = _tryDecodeJson(res.body);
      return decoded is Map<String, dynamic>
          ? AiRunStatusItem.fromJson(decoded)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<AiRunStatusItem>> fetchRecentReadyAiRuns(
    String accessToken,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/ai/runs/recent-ready'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(AiRunStatusItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
