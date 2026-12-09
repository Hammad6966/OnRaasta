class RegistrationChallenge {
  const RegistrationChallenge({
    required this.token,
    required this.expiresAt,
    required this.resendAt,
    required this.localOnly,
    this.isDemo = false,
  });

  final String token;
  final DateTime expiresAt, resendAt;
  final bool localOnly;
  final bool isDemo;

  int get codeLength => isDemo ? 5 : 6;

  factory RegistrationChallenge.fromResponse(dynamic response) {
    final data = response is Map ? response['verification'] : null;
    if (response is! Map || response['success'] != true || data is! Map) {
      throw const FormatException(
          'Verification is unavailable. Resume from sign-in.');
    }
    final token = data['registrationToken'];
    DateTime? date(Object? value) =>
        value is String ? DateTime.tryParse(value) : null;
    final expires = date(data['expiresAt']);
    final resend = date(data['resendAt']);
    final server = date(data['serverTime']);
    final delivery = data['delivery'];
    if (token is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(token) ||
        expires == null ||
        resend == null ||
        server == null ||
        expires.isBefore(server) ||
        !['twilio', 'development', 'demo'].contains(delivery)) {
      throw const FormatException(
          'Verification is unavailable. Resume from sign-in.');
    }
    final now = DateTime.now();
    return RegistrationChallenge(
      token: token,
      expiresAt: now.add(expires.difference(server)),
      resendAt: now.add(resend.difference(server)),
      localOnly: delivery == 'development',
      isDemo: delivery == 'demo',
    );
  }
}
