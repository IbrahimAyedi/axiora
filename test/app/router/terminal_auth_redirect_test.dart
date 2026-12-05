import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_constat/app/router/app_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/features/auth/presentation/screens/login_screen.dart';

void main() {
  testWidgets('signed-out session is routed to Login', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final auth = _SignedOutAuth();
    final container = ProviderContainer(
      overrides: [appSessionAuthProvider.overrideWithValue(auth)],
    );
    final router = container.read(appRouterProvider);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      container.dispose();
      await auth.close();
    });

    router.go(RouteNames.homePath);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();

    expect(find.byType(LoginScreen), findsOneWidget);
  });
}

class _SignedOutAuth extends Fake implements FirebaseAuth {
  final _changes = StreamController<User?>.broadcast();

  @override
  User? get currentUser => null;

  @override
  Stream<User?> authStateChanges() => _changes.stream;

  Future<void> close() => _changes.close();
}
