import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/features/splash/presentation/screens/splash_screen.dart';

void main() {
  testWidgets('waits for saved login even when remember me was unchecked', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'remember_me': false});
    final auth = _RestoringAuth();
    await _openSplash(tester, auth);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Restored home'), findsNothing);
    expect(find.text('Se connecter'), findsNothing);

    auth.restore(_SavedUser());
    await tester.pumpAndSettle();
    expect(find.text('Restored home'), findsOneWidget);
    expect(auth.signOutCalls, 0);
  });

  testWidgets('restored unverified login goes to email verification', (
    tester,
  ) async {
    final auth = _RestoringAuth();
    await _openSplash(tester, auth);
    await tester.pump(const Duration(seconds: 1));

    auth.restore(_SavedUser(verified: false));
    await tester.pumpAndSettle();
    expect(find.text('Verify email'), findsOneWidget);
    expect(auth.signOutCalls, 0);
  });

  testWidgets('shows welcome actions when no saved user exists', (
    tester,
  ) async {
    final auth = _RestoringAuth();
    await _openSplash(tester, auth);
    await tester.pump(const Duration(seconds: 1));

    auth.restore(null);
    await tester.pumpAndSettle();
    expect(find.text('Se connecter'), findsOneWidget);
    expect(find.text('Restored home'), findsNothing);
    expect(auth.signOutCalls, 0);
  });

  testWidgets('temporary auth error preserves an available saved user', (
    tester,
  ) async {
    final auth = _RestoringAuth()..user = _SavedUser();
    await _openSplash(tester, auth);
    await tester.pump(const Duration(seconds: 1));

    auth.changes.addError(StateError('temporarily unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('Restored home'), findsOneWidget);
    expect(auth.signOutCalls, 0);
  });
}

Future<void> _openSplash(WidgetTester tester, _RestoringAuth auth) async {
  // Enough room for the welcome screen without changing its production layout.
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2;
  final router = GoRouter(
    routes: [
      GoRoute(
        path: RouteNames.splashPath,
        builder: (_, _) => const SplashScreen(),
      ),
      GoRoute(
        path: RouteNames.homePath,
        builder: (_, _) => const Scaffold(body: Text('Restored home')),
      ),
      GoRoute(
        path: RouteNames.emailVerificationPath,
        builder: (_, _) => const Scaffold(body: Text('Verify email')),
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    await auth.changes.close();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appSessionAuthProvider.overrideWithValue(auth)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
}

class _RestoringAuth extends Fake implements FirebaseAuth {
  final changes = StreamController<User?>.broadcast();
  User? user;
  int signOutCalls = 0;

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() => changes.stream;

  void restore(User? savedUser) {
    user = savedUser;
    changes.add(savedUser);
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    user = null;
  }
}

class _SavedUser extends Fake implements User {
  _SavedUser({this.verified = true});
  final bool verified;

  @override
  bool get emailVerified => verified;
}
