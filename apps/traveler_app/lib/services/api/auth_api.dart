part of '../lakbay_api_catalog_service.dart';

mixin _AuthApiMixin on _LakbayApiBase {
  Future<LakbayAuthSession> login({
    required String email,
    required String password,
  }) async {
    return _postAuth(
      path: '/auth/login',
      body: {'email': email.trim(), 'password': password},
      patient: true,
    );
  }

  Future<LakbayAuthSession> register({
    required String fullName,
    required String email,
    required String password,
    String? confirmPassword,
  }) async {
    return _postAuth(
      path: '/auth/register',
      body: {
        'full_name': fullName.trim(),
        'email': email.trim(),
        'password': password,
        'confirm_password': confirmPassword ?? password,
      },
      patient: true,
    );
  }

  Future<LakbayAuthSession> googleLogin({
    required String idToken,
    bool confirmNewAccount = false,
  }) async {
    return _postAuth(
      path: '/auth/google',
      body: {
        'id_token': idToken,
        // Only sent when the traveler confirmed, so an older server that does
        // not know the field behaves as before.
        if (confirmNewAccount) 'confirm_new_account': true,
      },
      patient: true,
    );
  }

  /// Asks the server to email a 6-digit code. The answer is the same whether or not
  /// the email has an account, so this succeeds for any address the server accepts.
  Future<void> requestPasswordReset({required String email}) async {
    await _postPasswordReset(
      '/auth/password-reset/request',
      {'email': email.trim()},
    );
  }

  /// Sets a new password with the emailed code. A wrong or expired code throws a
  /// [LakbayApiException] with code `invalid_reset_code`.
  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    await _postPasswordReset('/auth/password-reset/confirm', {
      'email': email.trim(),
      'code': code.trim(),
      'new_password': newPassword,
      'confirm_password': newPassword,
    });
  }

  Future<void> _postPasswordReset(
    String path,
    Map<String, dynamic> body,
  ) async {
    final base = _base;
    if (base.isEmpty) {
      throw const LakbayApiException(
        'Password reset is not available right now.',
      );
    }
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$base$path'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 45));
    } on TimeoutException {
      throw const LakbayApiException(
        'The server is taking too long to answer. It may be waking up, so please try again in a moment.',
      );
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    final decoded = _tryDecodeJson(res.body);
    throw LakbayApiException(
      _extractErrorMessage(decoded, res.statusCode),
      statusCode: res.statusCode,
      code: _extractErrorCode(decoded),
    );
  }

  Future<LakbayAuthSession> refreshSession(String refreshToken) async {
    return _postAuth(
      path: '/auth/refresh',
      body: {'refresh_token': refreshToken},
    );
  }

  Future<void> logout(String refreshToken) async {
    final base = _base;
    if (base.isEmpty || refreshToken.isEmpty) return;
    try {
      await _client
          .post(
            Uri.parse('$base/auth/logout'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': refreshToken}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      // Local logout still succeeds cleanly offline.
    }
  }

  /// [patient] is for a traveler who is waiting on the screen (sign in, register): the
  /// server may be waking up after a quiet spell, which can take longer than the usual
  /// 12 seconds, and a timeout reads as words instead of a raw exception.
  Future<LakbayAuthSession> _postAuth({
    required String path,
    required Map<String, dynamic> body,
    bool patient = false,
  }) async {
    final base = _base;
    if (base.isEmpty) {
      throw const LakbayApiException(
        'Sign-in is not available right now. Please try again later.',
      );
    }
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$base$path'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(Duration(seconds: patient ? 45 : 12));
    } on TimeoutException {
      if (!patient) rethrow;
      throw const LakbayApiException(
        'The server is taking too long to answer. It may be waking up, so please try again in a moment.',
      );
    }

    final decoded = _tryDecodeJson(res.body);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      if (res.statusCode == 409 &&
          error is Map &&
          error['code'] == 'google_account_not_registered') {
        final details = error['details'];
        throw GoogleAccountNotRegistered(
          email: details is Map ? (details['email'] ?? '').toString() : '',
          fullName: details is Map ? (details['full_name'] ?? '').toString() : '',
        );
      }
      throw LakbayApiException(
        _extractErrorMessage(decoded, res.statusCode),
        statusCode: res.statusCode,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const LakbayApiException('Unexpected authentication response.');
    }
    final user = decoded['user'] as Map<String, dynamic>? ?? const {};
    final tokens = decoded['tokens'] as Map<String, dynamic>? ?? const {};
    return LakbayAuthSession(
      accessToken: (tokens['access_token'] ?? '').toString(),
      refreshToken: (tokens['refresh_token'] ?? '').toString(),
      userId: (user['user_id'] as num?)?.toInt() ?? 0,
      fullName: (user['full_name'] ?? '').toString(),
      email: (user['email'] ?? '').toString(),
      role: (user['role'] ?? 'traveler').toString(),
    );
  }

}
