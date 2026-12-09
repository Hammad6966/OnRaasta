import '../../services/auth_service.dart';
import '../../services/api_service.dart';
import '../../models/registration_challenge.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/screen_section.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../core/widgets/onraasta_input.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _isLoading = false;

  @override
  void dispose() {
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // ── Login ─────────────────────────────────────────────────────────────────────

  Future<void> _handleLogin() async {
    if (_isLoading || !_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);
    try {
      final user = await AuthService.instance.authenticate('/auth/login', {
        'phone': _phoneController.text.trim(),
        'password': _passwordController.text
      });
      if (!mounted) return;
      final role = user['role'] as String;
      context.go(role == 'mechanic' ? '/mechanic-home' : '/user-home');
    } on DioException catch (e) {
      if (!mounted) return;
      final data = e.response?.data;
      if (data is Map && data['code'] == 'REGISTRATION_UNVERIFIED') {
        await _resumeVerification();
        return;
      }
      final message = data is Map && data['message'] is String
          ? data['message'] as String
          : 'Sign in failed. Please try again.';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: AppColors.darkError,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on SessionFailure catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _resumeVerification() async {
    final phone = _phoneController.text.trim();
    try {
      final response = await ApiService.instance.dio.post(
          '/auth/resume-registration',
          data: {'phone': phone, 'password': _passwordController.text});
      final challenge = RegistrationChallenge.fromResponse(response.data);
      if (mounted) {
        context.push('/otp', extra: {'phone': phone, 'challenge': challenge});
      }
    } on DioException catch (error) {
      final data = error.response?.data;
      final seconds = error.response?.headers.value('retry-after');
      final message = data is Map && data['message'] is String
          ? data['message'] as String
          : 'Unable to resume phone verification.';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(seconds == null ? message : '$message ($seconds s)')));
      }
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(leading: BackButton(onPressed: () {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/splash');
        }
      })),
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        const IconTile(Icons.directions_car_rounded),
                        const SizedBox(width: 12),
                        Flexible(
                            child: Text.rich(
                                TextSpan(text: 'On', children: [
                                  TextSpan(
                                      text: 'Raasta',
                                      style: TextStyle(
                                          color: theme.colorScheme.secondary)),
                                ]),
                                style: theme.textTheme.titleLarge)),
                      ]),
                      const SizedBox(height: 28),
                      Semantics(
                          header: true,
                          child: Text('Welcome back',
                              style: theme.textTheme.headlineLarge)),
                      const SizedBox(height: 6),
                      Text('Sign in to your OnRaasta account.',
                          style: theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        autofillHints: const [
                          AutofillHints.telephoneNumberNational
                        ],
                        textInputAction: TextInputAction.next,
                        maxLength: 10,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        decoration: const InputDecoration(
                            labelText: 'Phone number',
                            prefixText: '+92  ',
                            hintText: '3001234567',
                            counterText: ''),
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return 'Phone is required';
                          }
                          if (value.length != 10) {
                            return 'Must be exactly 10 digits';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),
                      OnRaastaInput(
                        controller: _passwordController,
                        label: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        obscureText: _obscurePassword,
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword
                              ? 'Show password'
                              : 'Hide password',
                          onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword),
                          icon: Icon(_obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined),
                        ),
                        validator: (v) => v == null || v.isEmpty
                            ? 'Password is required'
                            : null,
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          onPressed: () => ScaffoldMessenger.of(context)
                              .showSnackBar(const SnackBar(
                            content: Text(
                                'Password reset is unavailable. Phone verification can be resumed with your registration password.'),
                          )),
                          child: const Text('Forgot password?'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      OnRaastaButton(
                          label: 'Sign In →',
                          isLoading: _isLoading,
                          onPressed: _handleLogin),
                      const SizedBox(height: 12),
                      Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text("Don't have an account?"),
                            TextButton(
                                onPressed: () =>
                                    context.push('/role-selection'),
                                child: const Text('Sign Up')),
                          ]),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
