part of '../lakbay_api_catalog_service.dart';

String _isoCalendarDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

mixin _TripsApiMixin on _LakbayApiBase {
  Future<List<Map<String, dynamic>>> getMyTrips(String accessToken) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/trips'),
              headers: {'Authorization': 'Bearer $tok'},
            )
            .timeout(const Duration(seconds: 10)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  Future<int?> createTrip(
    String accessToken, {
    required String title,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    int travelerCount = 2,
    required double totalBudgetPhp,
    required double estimatedTotalCostPhp,
    required List<int> destinationIds,
    String? notes,
    List<Map<String, dynamic>>? itineraryDays,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty || destinationIds.isEmpty) {
      return null;
    }
    try {
      final payload = <String, dynamic>{
        'title': title.length >= 2 ? title : 'Davao Trip',
        if (description != null && description.isNotEmpty)
          'description': description,
        if (startDate != null) 'start_date': _isoCalendarDate(startDate),
        if (endDate != null) 'end_date': _isoCalendarDate(endDate),
        'traveler_count': travelerCount.clamp(1, 100),
        'total_budget': totalBudgetPhp.toStringAsFixed(2),
        'estimated_total_cost': estimatedTotalCostPhp.toStringAsFixed(2),
        'destination_ids': destinationIds.toSet().toList(),
        if (notes != null && notes.isNotEmpty) 'notes': notes,
        if (itineraryDays != null && itineraryDays.isNotEmpty)
          'itinerary_days': itineraryDays,
      };
      final encodedPayload = jsonEncode(payload);
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/trips'),
              headers: _authHeaders(tok),
              body: encodedPayload,
            )
            .timeout(const Duration(seconds: 12)),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is Map<String, dynamic>) {
        return (decoded['trip_id'] as num?)?.toInt();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> getTripDetail(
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
              Uri.parse('$base/trips/$tripId'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      if (res.statusCode != 200) return null;
      final decoded = _tryDecodeJson(res.body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> updateTrip(
    String accessToken,
    int tripId, {
    String? title,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    int? travelerCount,
    double? totalBudgetPhp,
    double? estimatedTotalCostPhp,
    String? status,
    String? notes,
    List<Map<String, dynamic>>? checklist,
  }) async {
    lastTripErrorMessage = null;
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    final payload = <String, dynamic>{
      if (title != null && title.trim().length >= 2) 'title': title.trim(),
      'description': ?description,
      if (startDate != null) 'start_date': _isoCalendarDate(startDate),
      if (endDate != null) 'end_date': _isoCalendarDate(endDate),
      if (travelerCount != null) 'traveler_count': travelerCount.clamp(1, 100),
      if (totalBudgetPhp != null)
        'total_budget': totalBudgetPhp.toStringAsFixed(2),
      if (estimatedTotalCostPhp != null)
        'estimated_total_cost': estimatedTotalCostPhp.toStringAsFixed(2),
      'status': ?status,
      'notes': ?notes,
      'checklist': ?checklist,
    };
    if (payload.isEmpty) return true;
    try {
      final encodedPayload = jsonEncode(payload);
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .patch(
              Uri.parse('$base/trips/$tripId'),
              headers: _authHeaders(tok),
              body: encodedPayload,
            )
            .timeout(const Duration(seconds: 10)),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return true;
      }
      lastTripErrorMessage =
          _extractErrorMessage(_tryDecodeJson(res.body), res.statusCode);
      return false;
    } catch (_) {
      lastTripErrorMessage = 'Could not reach the server to update this trip.';
      return false;
    }
  }

  Future<Map<String, dynamic>?> replaceTripItinerary(
    String accessToken,
    int tripId, {
    required List<Map<String, dynamic>> itineraryDays,
    List<int>? destinationIds,
    double? estimatedTotalCostPhp,
  }) async {
    lastTripErrorMessage = null;
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final payload = <String, dynamic>{
      'itinerary_days': itineraryDays,
      if (destinationIds != null && destinationIds.isNotEmpty)
        'destination_ids': destinationIds,
      if (estimatedTotalCostPhp != null)
        'estimated_total_cost': estimatedTotalCostPhp.toStringAsFixed(2),
    };
    try {
      final encodedPayload = jsonEncode(payload);
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .put(
              Uri.parse('$base/trips/$tripId/itinerary'),
              headers: _authHeaders(tok),
              body: encodedPayload,
            )
            .timeout(const Duration(seconds: 12)),
      );
      final decoded = _tryDecodeJson(res.body);
      if (res.statusCode >= 200 &&
          res.statusCode < 300 &&
          decoded is Map<String, dynamic>) {
        return decoded;
      }
      lastTripErrorMessage = _extractErrorMessage(decoded, res.statusCode);
      return null;
    } catch (_) {
      lastTripErrorMessage = 'Could not reach the server to save itinerary edits.';
      return null;
    }
  }

  Future<bool> deleteTrip(String accessToken, int tripId) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .delete(
              Uri.parse('$base/trips/$tripId'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<int?> createTripFromAiOption(
    String accessToken, {
    required int generationRunId,
    required int optionNumber,
    DateTime? startDate,
    DateTime? endDate,
    String? notes,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    try {
      final encodedPayload = jsonEncode({
        'generation_run_id': generationRunId,
        'option_number': optionNumber,
        if (startDate != null) 'start_date': _isoCalendarDate(startDate),
        if (endDate != null) 'end_date': _isoCalendarDate(endDate),
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      });
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/trips/from-ai-option'),
              headers: _authHeaders(tok),
              body: encodedPayload,
            )
            .timeout(const Duration(seconds: 12)),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is Map<String, dynamic>) {
        return (decoded['trip_id'] as num?)?.toInt();
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
