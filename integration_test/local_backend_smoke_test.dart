import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smart_constat/bootstrap.dart';
import 'package:smart_constat/core/services/local_backend.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android reaches identity-verified isolated backend; protected routes require real login',
    (tester) async {
      expect(LocalBackendConfig.enabled, true);
      LocalBackendConfig.validate();
      final http = Dio(
        BaseOptions(
          baseUrl: LocalBackendConfig.baseUrl,
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      final target = await http.get<Map<String, dynamic>>('/dev/target');
      expect(target.data, {
        'mode': LocalBackendConfig.environment,
        'database': LocalBackendConfig.database,
        'databasePort': LocalBackendConfig.databasePort,
        'httpPort': LocalBackendConfig.httpPort,
      });
      for (final path in ['/profiles/primary', '/constats']) {
        await expectLater(
          http.get<dynamic>(path),
          throwsA(
            isA<DioException>().having(
              (error) => error.response?.statusCode,
              'missing session',
              401,
            ),
          ),
        );
      }
      http.close();
    },
  );
  testWidgets(
    'local DEV starts on original login screen without Firebase initialization',
    (tester) async {
      await bootstrap();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Se connecter'), findsOneWidget);
      // Target identity is checked over HTTP above; the login design has no
      // technical database badge.
      expect(
        LocalBackendConfig.databasePort,
        LocalBackendConfig.isE2E ? 55440 : 55439,
      );
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(Firebase.apps, isEmpty);
      expect(tester.takeException(), isNull);
      if (LocalBackendConfig.isE2E) {
        final signUp = find.text('Créer un compte');
        await tester.ensureVisible(signUp);
        await tester.tap(signUp);
        await tester.pumpAndSettle();
        expect(find.text('Créer mon compte'), findsOneWidget);
        expect(find.byType(TextFormField), findsNWidgets(3));
        expect(find.textContaining('Inscription E2E'), findsOneWidget);
        expect(Firebase.apps, isEmpty);
        expect(tester.takeException(), isNull);
        // Navigation only: never submit a real registration from an automated test.
      }
    },
  );
}
