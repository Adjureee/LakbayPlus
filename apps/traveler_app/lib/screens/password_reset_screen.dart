import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../services/lakbay_api_catalog_service.dart';
import '../theme/lakbay_theme.dart';
import 'auth_screen.dart' show AuthTextField;

/// Sets a new password with a 6-digit code sent by email.
///
/// Step 1 asks for the email and sends the code. Step 2 takes the code and the new
/// password together, because the server checks the code only when the password is
/// set. Pops with `true` once the password was changed.
class PasswordResetScreen extends StatefulWidget {
  final LakbayApiCatalogService api;
  final String initialEmail;

  /// How long before "Send a new code" is allowed again. The server enforces the
  /// same wait; this only keeps the button honest.
  final int resendSeconds;

  const PasswordResetScreen({
    super.key,
    required this.api,
    this.initialEmail = '',
    this.resendSeconds = 60,
  });

  @override
  State<PasswordResetScreen> createState() => _PasswordResetScreenState();
}

class _PasswordResetScreenState extends State<PasswordResetScreen> {
  static final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]{2,}$');

  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _codeSent = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  String _sentTo = '';
  int _waitLeft = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _emailCtrl.text = widget.initialEmail;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _startWait() {
    _timer?.cancel();
    setState(() => _waitLeft = widget.resendSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _waitLeft = _waitLeft > 0 ? _waitLeft - 1 : 0);
      if (_waitLeft == 0) t.cancel();
    });
  }

  String _words(Object e) {
    if (e is LakbayApiException) return e.message;
    if (e is http.ClientException) {
      return "Couldn't reach Lakbay+. Check your connection and try again.";
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _sendCode() async {
    if (_busy) return;
    final email = _emailCtrl.text.trim();
    if (!_emailPattern.hasMatch(email)) {
      setState(() => _error = 'Please enter a valid email address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.requestPasswordReset(email: email);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _codeSent = true;
        _sentTo = email;
        _codeCtrl.clear();
      });
      _startWait();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _words(e);
      });
    }
  }

  Future<void> _resend() async {
    if (_busy || _waitLeft > 0) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.requestPasswordReset(email: _sentTo);
      if (!mounted) return;
      setState(() => _busy = false);
      _startWait();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('We sent a new code.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _words(e);
      });
    }
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    final code = _codeCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = 'Enter the 6-digit code from your email.');
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'Password must be at least 8 characters long.');
      return;
    }
    if (password != _confirmCtrl.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.confirmPasswordReset(
        email: _sentTo,
        code: code,
        newPassword: password,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _words(e);
      });
    }
  }

  void _useAnotherEmail() {
    _timer?.cancel();
    setState(() {
      _codeSent = false;
      _error = null;
      _waitLeft = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LakbayColors.canvasBg,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: _busy ? null : () => Navigator.of(context).maybePop(false),
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 20,
                  color: LakbayColors.tealDeep,
                ),
                tooltip: 'Back',
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _codeSent ? _codeStep() : _emailStep(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heading(String title, String body) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'FigGrotesk',
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: Color(0xFF1F1629),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            body,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              height: 1.4,
              color: Color(0xFF6B6570),
            ),
          ),
          const SizedBox(height: 28),
        ],
      );

  Widget _errorBox() => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Container(
          key: const ValueKey('reset-error'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.redAccent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.redAccent.withValues(alpha: 0.25)),
          ),
          child: Text(
            _error!,
            style: const TextStyle(
              color: Colors.redAccent,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );

  Widget _primaryButton(String label, VoidCallback onPressed, Key key) =>
      Padding(
        padding: const EdgeInsets.only(top: 24),
        child: SizedBox(
          height: 56,
          child: ElevatedButton(
            key: key,
            onPressed: _busy ? null : onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: LakbayColors.primary,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(32),
              ),
            ),
            child: _busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    label,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      );

  List<Widget> _emailStep() => [
        _heading(
          'Reset your password',
          "Enter the email you signed up with and we'll send you a 6-digit code.",
        ),
        AuthTextField(
          key: const ValueKey('reset-email'),
          controller: _emailCtrl,
          hintText: 'Email',
          keyboardType: TextInputType.emailAddress,
          borderColor: LakbayColors.cardBorder,
        ),
        if (_error != null) _errorBox(),
        _primaryButton('Send code', _sendCode, const ValueKey('reset-send')),
      ];

  List<Widget> _codeStep() => [
        _heading(
          'Check your email',
          'We sent a 6-digit code to $_sentTo. It works for 15 minutes.',
        ),
        AuthTextField(
          key: const ValueKey('reset-code'),
          controller: _codeCtrl,
          hintText: '6-digit code',
          keyboardType: TextInputType.number,
          borderColor: LakbayColors.cardBorder,
          autofocus: true,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
        ),
        const SizedBox(height: 14),
        AuthTextField(
          key: const ValueKey('reset-password'),
          controller: _passwordCtrl,
          hintText: 'New password',
          obscureText: _obscure,
          borderColor: LakbayColors.cardBorder,
          suffixIcon: IconButton(
            onPressed: () => setState(() => _obscure = !_obscure),
            style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: Icon(
              _obscure
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              color: const Color(0xFF3E3A45),
              size: 22,
            ),
            tooltip: _obscure ? 'Show password' : 'Hide password',
          ),
        ),
        const SizedBox(height: 14),
        AuthTextField(
          key: const ValueKey('reset-confirm'),
          controller: _confirmCtrl,
          hintText: 'Confirm new password',
          obscureText: _obscure,
          borderColor: LakbayColors.cardBorder,
        ),
        if (_error != null) _errorBox(),
        _primaryButton(
          'Change password',
          _changePassword,
          const ValueKey('reset-submit'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const ValueKey('reset-resend'),
          onPressed: _busy || _waitLeft > 0 ? null : _resend,
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          child: Text(
            _waitLeft > 0 ? 'Send a new code in ${_waitLeft}s' : 'Send a new code',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        TextButton(
          key: const ValueKey('reset-other-email'),
          onPressed: _busy ? null : _useAnotherEmail,
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          child: const Text(
            'Use a different email',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ];
}
