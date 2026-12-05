import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:smart_constat/core/network/local_ai_client.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import '../../support/local_backend_fixtures.dart';

void main() {
  late Directory directory;
  late Box<String> box;
  late Transport transport;
  late LocalBackend backend;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('axiora-local-ai-');
    Hive.init(directory.path); box = await Hive.openBox<String>('ai');
    transport = Transport()..target = {
      'mode': LocalBackendConfig.environment,
      'database': LocalBackendConfig.database,
      'databasePort': LocalBackendConfig.databasePort,
      'httpPort': LocalBackendConfig.httpPort,
    };
    transport.handler = (_) async => (200, {'user': {'uid': 'owner'}, 'token': 'opaque-test-session'}, null);
    backend = LocalBackend(Dio(BaseOptions(baseUrl: LocalBackendConfig.baseUrl))..httpClientAdapter = transport, box);
    await backend.login('test@example.invalid', 'password'); transport.calls.clear();
  });
  tearDown(() async { await box.close(); await directory.delete(recursive: true); });
  test('Fastify session is sent only to exact backend AI paths and never persisted', () async {
    final client = createLocalAiClient(backend)..httpClientAdapter = transport;
    transport.handler = (request) async {
      expect(request.headers['Authorization'], 'Bearer opaque-test-session');
      return (200, {'ok': true}, null);
    };
    await client.get('${LocalBackendConfig.baseUrl}/ai/damage/api/classes');
    expect(box.values.join(), isNot(contains('opaque-test-session')));
    expect(transport.calls.map((r) => r.path), ['/dev/target', '${LocalBackendConfig.baseUrl}/ai/damage/api/classes']);
    for (final url in ['http://127.0.0.1:5051/api/classes', 'https://example.invalid/ai/damage/api/classes', '${LocalBackendConfig.baseUrl}/auth/me']) {
      transport.calls.clear();
      await expectLater(client.get(url), throwsA(isA<DioException>()));
      expect(transport.calls, isEmpty);
    }
    client.close();
  });
}
