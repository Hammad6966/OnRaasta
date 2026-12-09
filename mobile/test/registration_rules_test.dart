import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/core/validation/account_validation.dart';
import 'package:onraasta/models/registration_challenge.dart';

Map<String, dynamic> envelope({String delivery = 'development'}) => {
      'success': true,
      'verification': {
        'registrationToken': List.filled(64, 'a').join(),
        'serverTime': '2025-01-01T08:00:00Z',
        'expiresAt': '2025-01-01T08:05:00Z',
        'resendAt': '2025-01-01T08:01:00Z',
        'delivery': delivery,
      },
    };

void main() {
  test('registration validates Unicode names, email and the bcrypt byte limit',
      () {
    expect(nameError('آصف خان'), isNull);
    expect(nameError('<script>alert(1)</script>'), isNotNull);
    expect(emailError(''), isNotNull);
    expect(emailError('name@example.test'), isNull);
    expect(registrationPasswordError(List.filled(36, 'ü').join()), isNull);
    expect(registrationPasswordError(List.filled(37, 'ü').join()), isNotNull);
  });

  test('server times drive both countdowns despite a different device clock',
      () {
    final challenge = RegistrationChallenge.fromResponse(envelope());
    expect(challenge.localOnly, isTrue);
    expect(challenge.expiresAt.difference(challenge.resendAt),
        const Duration(minutes: 4));
    expect(challenge.expiresAt.difference(DateTime.now()).inSeconds,
        inInclusiveRange(299, 300));
    expect(
        RegistrationChallenge.fromResponse(envelope(delivery: 'twilio'))
            .localOnly,
        isFalse);
  });

  test('missing proof or unknown delivery cannot open the verification form',
      () {
    expect(() => RegistrationChallenge.fromResponse({'success': true}),
        throwsFormatException);
    expect(
        () => RegistrationChallenge.fromResponse(envelope(delivery: 'unknown')),
        throwsFormatException);
  });

  test('only the server-issued demo challenge accepts five digits', () {
    for (final delivery in ['demo', 'twilio', 'development']) {
      final challenge =
          RegistrationChallenge.fromResponse(envelope(delivery: delivery));
      expect(challenge.isDemo, delivery == 'demo');
      expect(challenge.codeLength, delivery == 'demo' ? 5 : 6);
      expect(challenge.localOnly, delivery == 'development');
    }
  });
}
