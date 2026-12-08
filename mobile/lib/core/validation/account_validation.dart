import 'dart:convert';

bool plainAccountText(String value, int min, int max) =>
    value.trim().length >= min &&
    value.length <= max &&
    !RegExp(r'[<>\x00-\x1f\x7f]').hasMatch(value);

String? nameError(String? value) => plainAccountText(value ?? '', 2, 100)
    ? null
    : 'Enter a name of 2–100 characters without markup.';

String? emailError(String? value) {
  final email = value ?? '';
  return email.length <= 254 &&
          RegExp(r'^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$').hasMatch(email.trim())
      ? null
      : 'Enter a valid email address.';
}

String? registrationPasswordError(String? value) {
  final password = value ?? '';
  if (password.trim().length < 8) {
    return 'Password must contain at least 8 characters.';
  }
  if (utf8.encode(password).length > 72 || password.contains('\x00')) {
    return 'Use a password of up to 72 UTF-8 bytes.';
  }
  return null;
}
