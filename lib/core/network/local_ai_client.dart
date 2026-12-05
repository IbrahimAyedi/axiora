import 'package:dio/dio.dart';

import '../services/local_backend.dart';

/// Uses the existing Fastify session. Never sends it to Python or another origin.
Dio createLocalAiClient(LocalBackend backend) {
  final client = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 180),
    sendTimeout: const Duration(seconds: 30),
    followRedirects: false,
  ));
  client.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) async {
      try {
        final base = Uri.parse(LocalBackendConfig.baseUrl);
        final uri = options.uri;
        if (uri.scheme != base.scheme || uri.host != base.host ||
            uri.port != base.port || uri.userInfo.isNotEmpty ||
            !(uri.path.startsWith('/ai/documents/') || uri.path.startsWith('/ai/damage/'))) {
          throw const LocalBackendException('Destination IA refusee.');
        }
        final session = backend.aiSession;
        await backend.verifyTarget();
        if (backend.aiSession != session) {
          throw const LocalBackendException('Session modifiee.');
        }
        options.headers['Authorization'] = 'Bearer $session';
        options.extra['localAiSession'] = session;
        handler.next(options);
      } catch (_) {
        handler.reject(DioException(requestOptions: options, message: 'Session IA indisponible.'));
      }
    },
    onResponse: (response, handler) {
      try {
        if (response.requestOptions.extra['localAiSession'] != backend.aiSession) {
          throw const LocalBackendException('Session modifiee.');
        }
        response.requestOptions.extra.remove('localAiSession');
        handler.next(response);
      } catch (_) {
        handler.reject(DioException(requestOptions: response.requestOptions, message: 'Session modifiee.'));
      }
    },
  ));
  return client;
}
