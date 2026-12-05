import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/features/profile/presentation/screens/insurance_change_request_screen.dart';

import '../support/local_backend_fixtures.dart';

void main() {
  testWidgets(
    'Fastify insurance form submits server contract and refreshes pending and rejected states',
    (tester) async {
      final scratch = Directory.systemTemp.createTempSync(
        'axiora-insurance-test-',
      );
      Hive.init(scratch.path);
      final box = (await tester.runAsync(
        () => Hive.openBox<String>('insurance'),
      ))!;
      addTearDown(() async {
        await box.close();
        scratch.deleteSync(recursive: true);
      });

      final transport = Transport()
        ..target = {
          'mode': LocalBackendConfig.environment,
          'database': LocalBackendConfig.database,
          'databasePort': LocalBackendConfig.databasePort,
          'httpPort': LocalBackendConfig.httpPort,
        };
      final backend = LocalBackend(
        Dio(BaseOptions(baseUrl: LocalBackendConfig.baseUrl))
          ..httpClientAdapter = transport,
        box,
      );
      String? status;
      transport.handler = (options) async {
        if (options.path == '/auth/login') {
          return (
            200,
            {
              'user': {'uid': 'demo-user'},
              'token': 'test-token',
            },
            null,
          );
        }
        if (options.path == '/insurance-change' && options.method == 'POST') {
          expect(options.headers['authorization'], 'Bearer test-token');
          final payload = options.data as Map;
          expect(payload['expectedContract'], 'OLD-01');
          expect(payload['requestedContract'], 'NEW-02');
          expect(payload['idempotencyKey'], matches(RegExp(r'^[0-9a-f]{32}$')));
          expect(payload.containsKey('user_uid'), isFalse);
          status = 'pending';
        }
        if (options.path == '/insurance-change') {
          return (
            200,
            {
              'activeContract': 'OLD-01',
              'request': status == null
                  ? null
                  : {'id': 'demo-request', 'status': status},
            },
            null,
          );
        }
        fail('Unexpected path: ${options.path}');
      };

      await tester.runAsync(
        () => backend.login('user@example.invalid', 'test-password'),
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const InsuranceChangeRequestScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localBackendProvider.overrideWithValue(backend)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('OLD-01'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(1), 'NEW-02');
      final submit = find.text('Envoyer la demande');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Demande en attente'), findsOneWidget);

      status = 'rejected';
      await tester.tap(find.text('Actualiser'));
      await tester.pumpAndSettle();
      expect(find.text('Dernière demande rejetée.'), findsOneWidget);
      expect(find.text('OLD-01'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !LocalBackendConfig.enabled,
  );
}
