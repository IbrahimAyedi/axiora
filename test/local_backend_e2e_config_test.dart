import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'dart:io';
import 'package:smart_constat/core/services/local_backend.dart';
import 'support/local_backend_fixtures.dart';

void main() {
  test(
    'E2E target and cache are explicitly separated from integration fixtures',
    () async {
      expect(LocalBackendConfig.enabled, true);
      expect(LocalBackendConfig.isE2E, true);
      expect(LocalBackendConfig.database, 'axiora_flutter_e2e');
      expect(LocalBackendConfig.databasePort, 55440);
      expect(LocalBackendConfig.httpPort, 3302);
      expect(LocalBackendConfig.baseUrl, 'http://127.0.0.1:3302');
      expect(LocalBackendConfig.boxName, 'constat_drafts_postgres_flutter_e2e');
      LocalBackendConfig.validate();
      final directory = await Directory.systemTemp.createTemp(
        'axiora-e2e-config-',
      );
      Hive.init(directory.path);
      final box = await Hive.openBox<String>('dev');
      try {
        final transport = Transport();
        final client = LocalBackend(
          Dio(BaseOptions(baseUrl: LocalBackendConfig.baseUrl))
            ..httpClientAdapter = transport,
          box,
        );
        // Existing fixture target must be refused before any business request.
        await expectLater(
          client.read('/profiles/primary'),
          throwsA(isA<LocalBackendException>()),
        );
        expect(transport.calls.map((c) => c.path), ['/dev/target']);
        transport.target.addAll({
          'mode': 'flutter-e2e',
          'database': 'axiora_flutter_e2e',
          'databasePort': 55440,
          'httpPort': 3302,
        });
        await client.verifyTarget();
        transport.target['databasePort'] = 5432;
        await expectLater(
          client.verifyTarget(),
          throwsA(isA<LocalBackendException>()),
        );
      } finally {
        await box.close();
        await directory.delete(recursive: true);
      }
    },
    skip: !LocalBackendConfig.isE2E,
  );
}
