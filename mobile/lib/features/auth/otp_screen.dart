import '../../services/auth_service.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/onraasta_theme.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../core/widgets/onraasta_logo.dart';
import '../../core/widgets/screen_section.dart';
import '../../services/api_service.dart';
import '../../models/registration_challenge.dart';

class OtpScreen extends StatefulWidget {
  final String phone;
  final RegistrationChallenge challenge;

  const OtpScreen({super.key, required this.phone, required this.challenge});

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final List<TextEditingController> _controllers =
      List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());

  bool _isLoading = false;
  late RegistrationChallenge _challenge = widget.challenge;
  DateTime? _retryAfter;
  bool _unusable = false;
  int _invalidAttempts = 0;
  Timer? _timer;
  int _secondsUntil(DateTime date) => math.max(
      0, (date.difference(DateTime.now()).inMilliseconds / 1000).ceil());
  int get _resendSeconds => math.max(_secondsUntil(_challenge.resendAt),
      _retryAfter == null ? 0 : _secondsUntil(_retryAfter!));
  int get _expirySeconds => _secondsUntil(_challenge.expiresAt);

  // ── Lifecycle ────────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  // ── Timer ────────────────────────────────────────────────────────────────────

  // ── OTP input logic ───────────────────────────────────────────────────────────

  void _onOtpChanged(String value, int index) {
    if (value.length == 1 && index < _challenge.codeLength - 1) {
      _focusNodes[index + 1].requestFocus();
    } else if (value.isEmpty && index > 0) {
      _focusNodes[index - 1].requestFocus();
    }
    setState(() {}); // Refresh box border/fill
  }

  // ── Verify ────────────────────────────────────────────────────────────────────

  Future<void> _handleVerify() async {
    final otp =
        _controllers.take(_challenge.codeLength).map((c) => c.text).join();
    if (_isLoading ||
        otp.length != _challenge.codeLength ||
        _expirySeconds == 0 ||
        _unusable) {
      return;
    }

    setState(() => _isLoading = true);
    try {
      final user = await AuthService.instance.authenticate('/auth/verify-otp', {
        'phone': widget.phone,
        'otp': otp,
        'registrationToken': _challenge.token
      });
      if (!mounted) return;
      final role = user['role'] as String;
      context.go(role == 'mechanic' ? '/mechanic-home' : '/user-home');
    } on DioException catch (e) {
      if (!mounted) return;
      final message = e.response?.data?['message'] as String? ??
          'Invalid OTP. Please try again.';
      _showSnackBar(message, isError: true);
      for (final c in _controllers) {
        c.clear();
      }
      _focusNodes[0].requestFocus();
      setState(() {
        final status = e.response?.statusCode;
        if (status == 400) _invalidAttempts++;
        if (status == 410 || status == 429) _unusable = true;
      });
    } on SessionFailure catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ── Resend ───────────────────────────────────────────────────────────────────

  Future<void> _resendOtp() async {
    if (_isLoading || _resendSeconds > 0) return;
    setState(() => _isLoading = true);
    try {
      final response = await ApiService.instance.dio.post('/auth/resend-otp',
          data: {'phone': widget.phone, 'registrationToken': _challenge.token});
      final challenge = RegistrationChallenge.fromResponse(response.data);
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _retryAfter = null;
        _unusable = false;
        for (final controller in _controllers) {
          controller.clear();
        }
      });
      _focusNodes[0].requestFocus();
      _showSnackBar(
          switch (challenge) {
            RegistrationChallenge(isDemo: true) =>
              'Demo verification restarted. No SMS is sent.',
            RegistrationChallenge(localOnly: true) =>
              'Development verification restarted.',
            _ => 'A new code was requested.',
          },
          isError: false);
    } on DioException catch (e) {
      if (!mounted) return;
      final seconds =
          int.tryParse(e.response?.headers.value('retry-after') ?? '');
      if (seconds != null && seconds > 0) {
        setState(
            () => _retryAfter = DateTime.now().add(Duration(seconds: seconds)));
      }
      final message =
          e.response?.data?['message'] as String? ?? 'Failed to resend OTP.';
      _showSnackBar(message, isError: true);
    } on FormatException catch (e) {
      if (mounted) _showSnackBar(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────────────

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message,
            style: GoogleFonts.dmSans(
                color: isError
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.success)),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String get _maskedPhone {
    if (widget.phone.length < 10) return '+92 ${widget.phone}';
    return '+92 ${widget.phone.substring(0, 3)} ****${widget.phone.substring(7)}';
  }

  // ── OTP box ──────────────────────────────────────────────────────────────────

  Widget _buildOtpBox(int index) {
    final colors = Theme.of(context).colorScheme;
    final isFilled = _controllers[index].text.isNotEmpty;
    return SizedBox(
      width: 48,
      height: 60,
      child: Container(
        decoration: BoxDecoration(
          color: isFilled ? colors.primaryContainer : colors.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isFilled ? colors.primary : colors.outlineVariant,
            width: 1.5,
          ),
        ),
        child: Semantics(
            label: 'Code digit ${index + 1} of ${_challenge.codeLength}',
            child: TextFormField(
              controller: _controllers[index],
              focusNode: _focusNodes[index],
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              maxLength: 1,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: GoogleFonts.dmSans(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: colors.onSurface,
              ),
              decoration: const InputDecoration(
                counterText: '',
                semanticCounterText: '',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (v) => _onOtpChanged(v, index),
            )),
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),

              // Back button
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    onTap: () => context.pop(),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colors.surfaceContainer,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Icon(Icons.arrow_back,
                          color: colors.onSurface, size: 20),
                    ),
                  ),
                  const OnRaastaLogo(),
                ],
              ),

              const SizedBox(height: 32),

              Text(
                'Verify your number',
                style: GoogleFonts.syne(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),

              const SizedBox(height: 8),

              Text(
                switch (_challenge) {
                  RegistrationChallenge(isDemo: true) =>
                    'Enter the 5-digit demo code. No SMS is sent.',
                  RegistrationChallenge(localOnly: true) =>
                    'Enter the development code. No SMS is sent.',
                  _ => 'Enter the 6-digit code requested for',
                },
                style: GoogleFonts.dmSans(
                  fontSize: 14,
                  color: colors.onSurfaceVariant,
                ),
              ),
              Text(
                _maskedPhone,
                style: GoogleFonts.dmSans(
                  fontSize: 14,
                  color: colors.onSurface,
                ),
              ),

              const SizedBox(height: 40),

              SectionCard('Verification code', children: [
                // OTP boxes
                TweenAnimationBuilder<double>(
                  key: ValueKey(_invalidAttempts),
                  tween: Tween(begin: 0, end: _invalidAttempts == 0 ? 0 : 1),
                  duration: const Duration(milliseconds: 300),
                  builder: (_, fraction, child) => Transform.translate(
                    offset: Offset(
                        math.sin(fraction * math.pi * 6) * (1 - fraction) * 10,
                        0),
                    child: child,
                  ),
                  child: Center(
                      child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: Row(children: [
                      for (var index = 0;
                          index < _challenge.codeLength;
                          index++)
                        Expanded(
                            child: Padding(
                          padding: EdgeInsets.only(
                              right: index < _challenge.codeLength - 1 ? 5 : 0),
                          child: _buildOtpBox(index),
                        )),
                    ]),
                  )),
                ),
                const SizedBox(height: 12),
                Text(_expirySeconds == 0
                    ? 'Code expired'
                    : _unusable
                        ? 'Request a new code to continue'
                        : 'Code expires in ${_expirySeconds ~/ 60}:${(_expirySeconds % 60).toString().padLeft(2, '0')}'),
              ]),

              const SizedBox(height: 40),

              OnRaastaButton(
                label: 'Verify OTP →',
                isLoading: _isLoading,
                isDisabled: _expirySeconds == 0 || _unusable,
                onPressed: _handleVerify,
              ),

              const SizedBox(height: 24),

              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text("Didn't receive code?"),
                  if (_resendSeconds > 0)
                    Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text('Resend in ${_resendSeconds}s'))
                  else
                    TextButton(
                        onPressed: _isLoading ? null : _resendOtp,
                        child: const Text('Resend OTP')),
                ],
              ),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}
