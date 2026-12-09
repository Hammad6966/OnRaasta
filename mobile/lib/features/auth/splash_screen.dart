import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/api_constants.dart';
import '../../services/auth_service.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../core/widgets/screen_section.dart';

class SplashScreen extends StatefulWidget {
  final AuthService? auth;
  const SplashScreen({super.key, this.auth});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  bool _checking = true;
  String? _recoveryError;
  AuthService get _auth => widget.auth ?? AuthService.instance;
  final _storage = const FlutterSecureStorage();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAuth());
  }

  Future<void> _loadSavedIp() async {
    if (ApiConstants.hasConfiguredServer) return;
    final savedIp = await _storage.read(key: 'server_ip');
    if (savedIp != null && ApiConstants.validServerHost(savedIp)) {
      ApiConstants.serverIp = savedIp;
    } else {
      await _showIpDialog();
    }
  }

  Future<void> _showIpDialog() async {
    final controller = TextEditingController(text: ApiConstants.serverIp);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Server IP address'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
                'Enter the IP address of the server on your local network.'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: 'Server address', hintText: '192.168.x.x'),
            ),
          ],
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          OnRaastaButton(
            label: 'Connect',
            onPressed: () async {
              final ip = controller.text.trim();
              if (!ApiConstants.validServerHost(ip)) return;
              ApiConstants.serverIp = ip;
              await _storage.write(key: 'server_ip', value: ip);
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
          ),
        ],
      ),
    );
    controller.dispose();
  }

  Future<void> _checkAuth() async {
    if (!mounted) return;
    setState(() {
      _checking = true;
      _recoveryError = null;
    });
    await _loadSavedIp();
    if (!mounted) return;
    final state = await _auth.recover();
    if (!mounted) return;
    if (state == SessionStatus.authenticated) {
      context.go(_auth.role == 'mechanic' ? '/mechanic-home' : '/user-home');
      return;
    }
    setState(() {
      _checking = false;
      if (state == SessionStatus.offline) {
        _recoveryError =
            'Unable to validate your saved session. Check your connection and retry.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - 48)
                            .clamp(0, double.infinity)
                            .toDouble()),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 380),
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Center(
                                  child:
                                      IconTile(Icons.directions_car_rounded)),
                              const SizedBox(height: 16),
                              Text.rich(
                                  TextSpan(text: 'On', children: [
                                    TextSpan(
                                        text: 'Raasta',
                                        style: TextStyle(
                                            color:
                                                theme.colorScheme.secondary)),
                                  ]),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.headlineLarge),
                              const SizedBox(height: 8),
                              Text('Roadside assistance',
                                  style: theme.textTheme.bodyLarge,
                                  textAlign: TextAlign.center),
                              const SizedBox(height: 28),
                              if (_checking)
                                const Center(
                                    child: CircularProgressIndicator(
                                        semanticsLabel:
                                            'Checking your session')),
                              if (_recoveryError case final error?) ...[
                                ScreenNotice(
                                    icon: Icons.cloud_off_outlined,
                                    message: error,
                                    error: true),
                                const SizedBox(height: 12),
                                OnRaastaButton(
                                    label: 'Retry session recovery',
                                    onPressed: _checkAuth),
                                TextButton(
                                    onPressed: () async {
                                      await _auth.clearTokens();
                                      if (context.mounted) context.go('/login');
                                    },
                                    child: const Text('Sign in instead')),
                              ],
                              if (!_checking && _recoveryError == null) ...[
                                OnRaastaButton(
                                    label: 'Get Started →',
                                    onPressed: () =>
                                        context.push('/role-selection')),
                                const SizedBox(height: 10),
                                OnRaastaButton(
                                    label: 'I already have an account',
                                    isPrimary: false,
                                    onPressed: () => context.push('/login')),
                              ],
                              const SizedBox(height: 20),
                              Text(
                                  'By continuing you agree to our Terms & Privacy Policy',
                                  style: theme.textTheme.bodySmall,
                                  textAlign: TextAlign.center),
                            ]),
                      ),
                    ),
                  ),
                )),
      ),
    );
  }
}
