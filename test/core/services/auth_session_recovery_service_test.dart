import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/auth_session_recovery_service.dart';

void main() {
  test('concurrent terminal failures perform one effective sign-out', () async {
    final signOutCompleter = Completer<void>();
    var signOutCalls = 0;
    final recovery = AuthSessionRecoveryCoordinator(
      signOut: () {
        signOutCalls += 1;
        return signOutCompleter.future;
      },
    );

    final attempts = [
      recovery.invalidateTerminalSession(),
      recovery.invalidateTerminalSession(),
      recovery.invalidateTerminalSession(),
    ];

    expect(signOutCalls, 1);
    signOutCompleter.complete();
    await Future.wait(attempts);
    expect(signOutCalls, 1);
  });

  test('terminal login reason is consumed exactly once', () async {
    final recovery = AuthSessionRecoveryCoordinator(signOut: () async {});

    await recovery.invalidateTerminalSession();

    expect(
      recovery.consumePendingLoginMessage(),
      AuthSessionRecoveryCoordinator.sessionExpiredMessage,
    );
    expect(recovery.consumePendingLoginMessage(), isNull);
  });

  test('a successful interactive login permits one later recovery', () async {
    var signOutCalls = 0;
    final recovery = AuthSessionRecoveryCoordinator(
      signOut: () async => signOutCalls += 1,
    );

    await recovery.invalidateTerminalSession();
    await recovery.invalidateTerminalSession();
    expect(signOutCalls, 1);

    recovery.markAuthenticated();
    await recovery.invalidateTerminalSession();
    expect(signOutCalls, 2);
  });
}
