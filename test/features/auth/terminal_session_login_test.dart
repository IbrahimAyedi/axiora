import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_constat/core/services/auth_session_recovery_service.dart';
import 'package:smart_constat/features/auth/presentation/screens/login_screen.dart';

void main() {
  testWidgets('login displays the terminal session reason exactly once', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final recovery = AuthSessionRecoveryCoordinator(signOut: () async {});
    await recovery.invalidateTerminalSession();

    await tester.pumpWidget(
      MaterialApp(home: LoginScreen(sessionRecovery: recovery)),
    );
    await tester.pump();

    expect(
      find.text(AuthSessionRecoveryCoordinator.sessionExpiredMessage),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(home: LoginScreen(sessionRecovery: recovery)),
    );
    await tester.pump();

    expect(
      find.text(AuthSessionRecoveryCoordinator.sessionExpiredMessage),
      findsNothing,
    );
  });
}
