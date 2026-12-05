import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/network/ai_dio_factory.dart';

void main() {
  test('a valid Firebase login is preserved after an OCR rejection', () async {
    final auth = _Auth(_User());
    expect(await firebaseConfirmsInvalidSession(auth: auth), isFalse);
  });

  for (final code in [
    'network-request-failed',
    'unknown',
    'too-many-requests',
  ]) {
    test('$code does not authorize logging out', () async {
      final auth = _Auth(_User(error: FirebaseAuthException(code: code)));
      expect(await firebaseConfirmsInvalidSession(auth: auth), isFalse);
    });
  }

  for (final code in [
    'user-disabled',
    'user-not-found',
    'user-token-expired',
    'invalid-user-token',
  ]) {
    test('Firebase $code confirms an invalid session', () async {
      final auth = _Auth(_User(error: FirebaseAuthException(code: code)));
      expect(await firebaseConfirmsInvalidSession(auth: auth), isTrue);
    });
  }

  test('a delayed check cannot sign out a different account', () async {
    final user = _User(error: FirebaseAuthException(code: 'user-disabled'));
    final auth = _Auth(user);
    user.onReload = () => auth.user = _User(id: 'new-account');
    expect(await firebaseConfirmsInvalidSession(auth: auth), isFalse);
  });

  test('a signed-out user does not start another recovery', () async {
    expect(await firebaseConfirmsInvalidSession(auth: _Auth(null)), isFalse);
  });
}

class _Auth extends Fake implements FirebaseAuth {
  _Auth(this.user);
  User? user;

  @override
  User? get currentUser => user;
}

class _User extends Fake implements User {
  _User({this.id = 'saved-user', this.error});
  final String id;
  final FirebaseAuthException? error;
  void Function()? onReload;

  @override
  String get uid => id;

  @override
  Future<void> reload() async {
    onReload?.call();
    if (error != null) throw error!;
  }
}
