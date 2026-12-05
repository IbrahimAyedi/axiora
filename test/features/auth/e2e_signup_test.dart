import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_constat/app/router/app_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/features/auth/presentation/screens/login_screen.dart';
import 'package:smart_constat/features/auth/presentation/screens/register_screen.dart';
import '../../support/local_backend_fixtures.dart';

void main() {
  const e2e = LocalBackendConfig.enabled && LocalBackendConfig.isE2E;
  late Directory directory;
  late Box<String> box;
  late Transport transport;
  late LocalBackend backend;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('axiora-signup-mock-');
    Hive.init(directory.path);
    box = await Hive.openBox<String>('signup');
    transport = Transport()
      ..target = {
        'mode': LocalBackendConfig.environment,
        'database': LocalBackendConfig.database,
        'databasePort': LocalBackendConfig.databasePort,
        'httpPort': LocalBackendConfig.httpPort,
      };
    transport.handler = (_) async => (
      202,
      <String, dynamic>{'message': 'Registration request received'},
      null,
    );
    backend = LocalBackend(
      Dio(BaseOptions(baseUrl: LocalBackendConfig.baseUrl))
        ..httpClientAdapter = transport,
      box,
    );
  });
  tearDown(() async {
    await box.close();
    await directory.delete(recursive: true);
  });

  Future<ProviderContainer> showRouter(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [
        localBackendProvider.overrideWithValue(backend),
        appSessionAuthProvider.overrideWithValue(_SignedOutAuth()),
      ],
    );
    final router = container.read(appRouterProvider);
    router.go(RouteNames.loginPath);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      container.dispose();
    });
    final link = find.text('Créer un compte');
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> fill(
    WidgetTester tester, {
    String password = 'mock-only-password',
  }) async {
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'operator@example.invalid');
    await tester.enterText(fields.at(1), password);
    await tester.enterText(fields.at(2), password);
    final submit = find.text('Créer mon compte');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Sign Up navigation preserves Firebase default and isolates local availability',
    (tester) async {
      await showRouter(tester);
      if (LocalBackendConfig.enabled && !LocalBackendConfig.isE2E) {
        expect(find.byType(RegisterScreen), findsNothing);
      } else {
        expect(find.byType(RegisterScreen), findsOneWidget);
        expect(find.byType(TextFormField), findsNWidgets(e2e ? 3 : 7));
      }
      expect(transport.calls, isEmpty);
      expect(Firebase.apps, isEmpty);
    },
  );

  test(
    'registration is refused outside explicitly enabled E2E before HTTP',
    () async {
      await expectLater(
        backend.register('operator@example.invalid', 'mock-only-password'),
        throwsA(isA<LocalBackendException>()),
      );
      expect(transport.calls, isEmpty);
    },
    skip: e2e,
  );

  group('E2E mock registration', skip: !e2e, () {
    testWidgets(
      '202 acknowledges only, returns to Login without session, token or durable writes',
      (tester) async {
        final container = await showRouter(tester);
        final passwordFields = tester
            .widgetList<EditableText>(find.byType(EditableText))
            .where((field) => field.obscureText);
        expect(passwordFields.length, 2);
        await fill(tester);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(
          find.textContaining('La création du compte n’est pas confirmée'),
          findsOneWidget,
        );
        expect(container.read(localAuthProvider), isNull);
        expect(backend.owner, isNull);
        expect(box.isEmpty, true);
        expect(transport.calls.map((c) => c.path), [
          '/dev/target',
          '/auth/register',
        ]);
        expect(transport.calls.last.data, {
          'email': 'operator@example.invalid',
          'password': 'mock-only-password',
        });
        expect(
          transport.calls.last.headers.containsKey('authorization'),
          false,
        );
        expect(Firebase.apps, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('invalid local password does not contact backend', (
      tester,
    ) async {
      await showRouter(tester);
      await fill(tester, password: 'short');
      expect(transport.calls, isEmpty);
      expect(find.byType(RegisterScreen), findsOneWidget);
    });

    testWidgets(
      'failure keeps email, clears masked passwords and never logs in',
      (tester) async {
        transport.handler = (_) async =>
            (429, <String, dynamic>{'error': 'mock private details'}, null);
        final container = await showRouter(tester);
        await fill(tester);
        expect(find.byType(RegisterScreen), findsOneWidget);
        final fields = tester
            .widgetList<TextFormField>(find.byType(TextFormField))
            .toList();
        expect(fields.first.controller!.text, 'operator@example.invalid');
        expect(fields.skip(1).every((f) => f.controller!.text.isEmpty), true);
        expect(container.read(localAuthProvider), isNull);
        expect(find.textContaining('Trop de tentatives'), findsOneWidget);
        expect(find.textContaining('mock private details'), findsNothing);
        expect(box.isEmpty, true);
      },
    );

    test(
      'wrong mode, database, database port or backend port prevents POST',
      () async {
        final good = Map<String, dynamic>.from(transport.target);
        for (final change in [
          {'mode': 'isolated-dev'},
          {'database': 'DBAXIORA'},
          {'databasePort': 5432},
          {'databasePort': 55439},
          {'httpPort': 3301},
        ]) {
          transport.target = {...good, ...change};
          transport.calls.clear();
          await expectLater(
            backend.register('operator@example.invalid', 'mock-only-password'),
            throwsA(isA<LocalBackendException>()),
          );
          expect(transport.calls.map((c) => c.path), ['/dev/target']);
        }
        transport.calls.clear();
        backend.http.options.baseUrl = 'http://127.0.0.1:3301';
        await expectLater(
          backend.register('operator@example.invalid', 'mock-only-password'),
          throwsA(isA<LocalBackendException>()),
        );
        expect(transport.calls, isEmpty);
      },
    );

    for (final status in [200, 400, 429, 500]) {
      test(
        'status $status cannot imply account creation or leak raw response',
        () async {
          transport.handler = (_) async => (
            status,
            <String, dynamic>{'error': 'mock private details'},
            null,
          );
          await expectLater(
            backend.register('operator@example.invalid', 'mock-only-password'),
            throwsA(
              isA<LocalBackendException>().having(
                (e) => e.message.contains('mock private details'),
                'private response suppressed',
                false,
              ),
            ),
          );
          expect(box.isEmpty, true);
          expect(backend.owner, isNull);
        },
      );
    }
  });
}

class _SignedOutAuth extends Fake implements FirebaseAuth {
  @override
  User? get currentUser => null;
  @override
  Stream<User?> authStateChanges() => const Stream.empty();
}
