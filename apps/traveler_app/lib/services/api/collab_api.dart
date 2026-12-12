part of '../lakbay_api_catalog_service.dart';

mixin _CollabApiMixin on _LakbayApiBase {
  // ── Trip Collaboration (Members & Tasks) ───────────────────────────────────

  Future<List<TripMemberItem>> listTripMembers(
    String accessToken,
    int tripId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/trips/$tripId/members'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TripMemberItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<TripMemberItem?> addTripMember(
    String accessToken,
    int tripId, {
    String? email,
    String? username,
    String role = 'member',
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    assert((email == null) != (username == null),
        'Invite by email or by username, not both.');
    // The server sends an invitation (status "invited"); the person joins
    // when they accept.
    final encodedBody = jsonEncode({
      if (email != null) 'email': email.trim(),
      if (username != null) 'username': username.trim(),
      'role': role,
    });
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .post(
            Uri.parse('$base/trips/$tripId/members'),
            headers: _authHeaders(tok),
            body: encodedBody,
          )
          .timeout(const Duration(seconds: 10)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (decoded is Map<String, dynamic>) {
        return TripMemberItem.fromJson(decoded);
      }
      return null;
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  /// The signed-in traveler's username, or null when it cannot be loaded.
  Future<List<TripInvitationItem>> listTripInvitations(String accessToken) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/trips/invitations'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TripInvitationItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Accepts or declines an invitation. True when the server confirmed it.
  Future<bool> answerTripInvitation(
    String accessToken,
    int tripId, {
    required bool accept,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse(
                '$base/trips/$tripId/invitation/${accept ? 'accept' : 'decline'}',
              ),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 10)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<bool> resendTripInvitation(
    String accessToken,
    int tripId,
    int tripMemberId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base/trips/$tripId/members/$tripMemberId/resend'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<TripMemberItem?> updateTripMemberRole(
    String accessToken,
    int tripId,
    int tripMemberId, {
    required String role,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final encodedBody = jsonEncode({'role': role});
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .patch(
            Uri.parse('$base/trips/$tripId/members/$tripMemberId'),
            headers: _authHeaders(tok),
            body: encodedBody,
          )
          .timeout(const Duration(seconds: 8)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 && decoded is Map<String, dynamic>) {
      return TripMemberItem.fromJson(decoded);
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  Future<bool> removeTripMember(
    String accessToken,
    int tripId,
    int tripMemberId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .delete(
              Uri.parse('$base/trips/$tripId/members/$tripMemberId'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<List<TripTaskItem>> listTripTasks(
    String accessToken,
    int tripId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/trips/$tripId/tasks'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TripTaskItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<TripTaskItem?> createTripTask(
    String accessToken,
    int tripId, {
    required String title,
    String? description,
    int? assignedTripMemberId,
    DateTime? dueDate,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final encodedBody = jsonEncode({
      'title': title.trim(),
      if (description != null && description.trim().isNotEmpty)
        'description': description.trim(),
      'assigned_trip_member_id': ?assignedTripMemberId,
      if (dueDate != null) 'due_date': _isoCalendarDate(dueDate),
    });
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .post(
            Uri.parse('$base/trips/$tripId/tasks'),
            headers: _authHeaders(tok),
            body: encodedBody,
          )
          .timeout(const Duration(seconds: 10)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (decoded is Map<String, dynamic>) {
        return TripTaskItem.fromJson(decoded);
      }
      return null;
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  static String _normalizeBackendTaskStatus(String raw) =>
      raw == 'in_progress' ? 'ongoing' : raw;

  Future<TripTaskItem?> updateTripTaskStatus(
    String accessToken,
    int tripId,
    int taskId, {
    required String status,
  }) async {
    try {
      return await updateTripTask(
        accessToken,
        tripId,
        taskId,
        status: _normalizeBackendTaskStatus(status),
      );
    } on LakbayApiException {
      return null;
    }
  }

  Future<TripTaskItem?> updateTripTask(
    String accessToken,
    int tripId,
    int taskId, {
    String? title,
    String? description,
    int? assignedTripMemberId,
    DateTime? dueDate,
    String? status,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final payload = <String, dynamic>{
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      'description': ?description,
      'assigned_trip_member_id': ?assignedTripMemberId,
      if (dueDate != null) 'due_date': _isoCalendarDate(dueDate),
      if (status != null) 'status': _normalizeBackendTaskStatus(status),
    };
    if (payload.isEmpty) return null;
    final encodedBody = jsonEncode(payload);
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .patch(
            Uri.parse('$base/trips/$tripId/tasks/$taskId'),
            headers: _authHeaders(tok),
            body: encodedBody,
          )
          .timeout(const Duration(seconds: 8)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 && decoded is Map<String, dynamic>) {
      return TripTaskItem.fromJson(decoded);
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  Future<bool> deleteTripTask(
    String accessToken,
    int tripId,
    int taskId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .delete(
              Uri.parse('$base/trips/$tripId/tasks/$taskId'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // ── Expenses & Budget Tracking ─────────────────────────────────────────────

  Future<List<TripExpenseItem>> listTripExpenses(
    String accessToken,
    int tripId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return const [];
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(
              Uri.parse('$base/trips/$tripId/expenses'),
              headers: _authHeaders(tok, json: false),
            )
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return const [];
      final decoded = _tryDecodeJson(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TripExpenseItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<TripExpenseSummary?> getTripExpenseSummary(
    String accessToken,
    int tripId, {
    int? adultCount,
    int childCount = 0,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    try {
      final qp = <String, String>{
        if (adultCount != null) 'adult_count': '$adultCount',
        'child_count': '$childCount',
      };
      final uri = Uri.parse('$base/trips/$tripId/expenses/summary')
          .replace(queryParameters: qp);
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .get(uri, headers: _authHeaders(tok, json: false))
            .timeout(const Duration(seconds: 8)),
      );
      if (res.statusCode != 200) return null;
      final decoded = _tryDecodeJson(res.body);
      if (decoded is Map<String, dynamic>) {
        return TripExpenseSummary.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<TripExpenseItem?> createTripExpense(
    String accessToken,
    int tripId, {
    required String title,
    required String category,
    required double amount,
    required int paidByTripMemberId,
    String? notes,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final encodedBody = jsonEncode({
      'title': title.trim(),
      'category': category,
      'amount': amount.toStringAsFixed(2),
      'paid_by_trip_member_id': paidByTripMemberId,
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
    });
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .post(
            Uri.parse('$base/trips/$tripId/expenses'),
            headers: _authHeaders(tok),
            body: encodedBody,
          )
          .timeout(const Duration(seconds: 10)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 || res.statusCode == 201) {
      if (decoded is Map<String, dynamic>) {
        return TripExpenseItem.fromJson(decoded);
      }
      return null;
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  Future<TripExpenseItem?> updateTripExpense(
    String accessToken,
    int tripId,
    int expenseId, {
    String? title,
    String? category,
    double? amount,
    int? paidByTripMemberId,
    DateTime? expenseDate,
    String? notes,
  }) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return null;
    final payload = <String, dynamic>{
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      'category': ?category,
      if (amount != null) 'amount': amount.toStringAsFixed(2),
      'paid_by_trip_member_id': ?paidByTripMemberId,
      if (expenseDate != null) 'expense_date': _isoCalendarDate(expenseDate),
      'notes': ?notes,
    };
    if (payload.isEmpty) return null;
    final encodedBody = jsonEncode(payload);
    final res = await _sendAuthorized(
      accessToken,
      (tok) => _client
          .patch(
            Uri.parse('$base/trips/$tripId/expenses/$expenseId'),
            headers: _authHeaders(tok),
            body: encodedBody,
          )
          .timeout(const Duration(seconds: 10)),
    );
    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode == 200 && decoded is Map<String, dynamic>) {
      return TripExpenseItem.fromJson(decoded);
    }
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
    );
  }

  Future<bool> voidTripExpense(
    String accessToken,
    int tripId,
    int expenseId,
  ) async {
    final base = _base;
    if (base.isEmpty || accessToken.isEmpty) return false;
    try {
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .delete(
              Uri.parse('$base/trips/$tripId/expenses/$expenseId'),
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
