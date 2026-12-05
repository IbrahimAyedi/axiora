import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/bootstrap.dart';

void main() {
  test('recognizes the Auth emulator invalid refresh token response', () {
    final error = FirebaseAuthException(
      code: 'internal-error',
      message: 'An internal error has occurred. [ INVALID_REFRESH_TOKEN ].',
    );

    expect(isInvalidQaAuthSession(error), isTrue);
  });

  test('does not clear a persisted session for a transient network error', () {
    final error = FirebaseAuthException(
      code: 'network-request-failed',
      message: 'The network request failed.',
    );

    expect(isInvalidQaAuthSession(error), isFalse);
  });
}
