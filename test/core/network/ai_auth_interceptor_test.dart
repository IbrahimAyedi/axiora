import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/network/ai_dio_factory.dart';
import 'package:smart_constat/core/services/insurance_ocr_service.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  final List<Uint8List> requestBodies = [];
  final ResponseBody Function(RequestOptions request) responder;

  _RecordingAdapter(this.responder);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        body.addAll(chunk);
      }
    }
    requestBodies.add(Uint8List.fromList(body));
    requests.add(options);
    return responder(options);
  }
}

void main() {
  setUp(() {
    ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'OCR_API_BASE_URL': 'http://192.168.0.71:5050',
      'DAMAGE_API_BASE_URL': 'http://192.168.0.71:5000',
    });
  });

  tearDown(ApiConfig.clearMockValues);

  AiAuthInterceptor buildInterceptor(
    Future<String?> Function({required bool forceRefresh}) provider, {
    Future<void> Function()? terminalInvalidTokenHandler,
    Future<bool> Function()? sessionInvalidationCheck,
  }) {
    return AiAuthInterceptor(
      idTokenProvider: provider,
      terminalInvalidTokenHandler: terminalInvalidTokenHandler,
      sessionInvalidationCheck: sessionInvalidationCheck ?? () async => false,
    );
  }

  ResponseBody jsonResponse(String body, int statusCode) =>
      ResponseBody.fromString(
        body,
        statusCode,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  Dio buildDio(_RecordingAdapter adapter, AiAuthInterceptor interceptor) {
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    interceptor.attach(dio);
    dio.interceptors.add(interceptor);
    return dio;
  }

  test('attaches Bearer token ONLY to configured AI hosts', () async {
    String origin(RequestOptions request) =>
        '${request.uri.scheme}://${request.uri.host}:${request.uri.port}';
    final seenAuthHeaders = <String, String?>{};
    final adapter = _RecordingAdapter((request) {
      seenAuthHeaders[origin(request)] =
          request.headers['Authorization'] as String?;
      return ResponseBody.fromString(
        '{"ok":true}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    });

    final interceptor = buildInterceptor(
      ({required bool forceRefresh}) async => 'token-abc',
    );
    final dio = buildDio(adapter, interceptor);

    await dio.get<String>('http://192.168.0.71:5000/api/classes');
    await dio.get<String>('http://192.168.0.71:5050/api/documents/health');
    // Third-party host must NOT receive the Firebase token.
    await dio.get<String>('https://api.cloudinary.com/v1_1/demo/auto/upload');

    expect(seenAuthHeaders['http://192.168.0.71:5000'], 'Bearer token-abc');
    expect(seenAuthHeaders['http://192.168.0.71:5050'], 'Bearer token-abc');
    expect(seenAuthHeaders['https://api.cloudinary.com:443'], isNull);
  });

  test(
    'retries at most once after a 401 with a force-refreshed token',
    () async {
      var providerCalls = 0;
      var invalidations = 0;
      final adapter = _RecordingAdapter((request) {
        final auth = request.headers['Authorization'] as String?;
        if (auth == 'Bearer fresh-token') {
          return jsonResponse('{"ok":true}', 200);
        }
        return jsonResponse('{"code":"INVALID_TOKEN"}', 401);
      });

      final interceptor = buildInterceptor(({
        required bool forceRefresh,
      }) async {
        providerCalls += 1;
        return forceRefresh ? 'fresh-token' : 'stale-token';
      }, terminalInvalidTokenHandler: () async => invalidations += 1);
      final dio = buildDio(adapter, interceptor);

      final response = await dio.get<String>(
        'http://192.168.0.71:5000/api/predict',
      );
      expect(response.statusCode, 200);
      expect(adapter.requests.length, 2); // initial + one retry only
      expect(providerCalls, 2); // initial fetch + forced refresh
      expect(invalidations, 0);
      expect(
        adapter.requests[1].extra[AiAuthInterceptor.retriedExtraKey],
        isTrue,
      );
    },
  );

  test('does not loop when the retried request also returns 401', () async {
    var invalidations = 0;
    final adapter = _RecordingAdapter(
      (_) => jsonResponse('{"code":"INVALID_TOKEN"}', 401),
    );

    final interceptor = buildInterceptor(
      ({required bool forceRefresh}) async => 'some-token',
      terminalInvalidTokenHandler: () async => invalidations += 1,
    );
    final dio = buildDio(adapter, interceptor);

    await expectLater(
      dio.get<String>('http://192.168.0.71:5000/api/predict'),
      throwsA(isA<DioException>()),
    );
    expect(adapter.requests.length, 2); // original + single retry
    expect(invalidations, 0);
    expect(
      adapter.requests.last.extra[AiAuthInterceptor
          .terminalInvalidTokenExtraKey],
      isNot(true),
    );
  });

  test(
    'only Firebase confirmation allows a rejected token to end login',
    () async {
      var invalidations = 0;
      var firebaseChecks = 0;
      final adapter = _RecordingAdapter(
        (_) => jsonResponse('{"code":"INVALID_TOKEN"}', 401),
      );
      final interceptor = buildInterceptor(
        ({required bool forceRefresh}) async => 'fresh-token',
        sessionInvalidationCheck: () async {
          firebaseChecks++;
          return true;
        },
        terminalInvalidTokenHandler: () async => invalidations++,
      );
      final dio = buildDio(adapter, interceptor);
      await expectLater(
        dio.get<String>('http://192.168.0.71:5050/api/documents/extract'),
        throwsA(isA<DioException>()),
      );
      expect(adapter.requests, hasLength(2));
      expect(firebaseChecks, 1);
      expect(invalidations, 1);
    },
  );

  test(
    'a freshly signed-in session survives two OCR token rejections',
    () async {
      var signedIn = true;
      var firebaseChecks = 0;
      final refreshCalls = <bool>[];
      final adapter = _RecordingAdapter(
        (_) => jsonResponse('{"code":"INVALID_TOKEN"}', 401),
      );
      final interceptor = buildInterceptor(
        ({required bool forceRefresh}) async {
          refreshCalls.add(forceRefresh);
          return forceRefresh ? 'newly-issued-token' : 'login-token';
        },
        sessionInvalidationCheck: () async {
          firebaseChecks++;
          return false;
        },
        terminalInvalidTokenHandler: () async => signedIn = false,
      );
      final dio = buildDio(adapter, interceptor);
      final directory = await Directory.systemTemp.createTemp('ocr_session_');
      addTearDown(() => directory.delete(recursive: true));
      final image = File('${directory.path}/scan.jpg');
      await image.writeAsBytes([1, 2, 3]);
      final response = await InsuranceOcrService(
        dio: dio,
      ).extractInsurance(image);
      expect(response.success, isFalse);
      expect(response.errorCode, 'OCR_AUTH_REJECTED');
      expect(refreshCalls, [false, true]);
      expect(firebaseChecks, 1);
      expect(signedIn, isTrue);
      expect(adapter.requests, hasLength(2));
    },
  );

  for (final terminalBody in ['{"code":"ACCOUNT_DISABLED"}', 'not-json']) {
    test(
      'retried 401 with $terminalBody does not invalidate session',
      () async {
        var invalidations = 0;
        final adapter = _RecordingAdapter((request) {
          final body = request.extra[AiAuthInterceptor.retriedExtraKey] == true
              ? terminalBody
              : '{"code":"INVALID_TOKEN"}';
          return jsonResponse(body, 401);
        });
        final interceptor = buildInterceptor(
          ({required bool forceRefresh}) async => 'token',
          terminalInvalidTokenHandler: () async => invalidations += 1,
        );
        final dio = buildDio(adapter, interceptor);

        await expectLater(
          dio.get<String>('http://192.168.0.71:5000/api/predict'),
          throwsA(isA<DioException>()),
        );

        expect(adapter.requests, hasLength(2));
        expect(invalidations, 0);
      },
    );
  }

  test(
    'initial different 401 code cannot trigger terminal invalidation',
    () async {
      var invalidations = 0;
      final adapter = _RecordingAdapter((request) {
        final body = request.extra[AiAuthInterceptor.retriedExtraKey] == true
            ? '{"code":"INVALID_TOKEN"}'
            : '{"code":"ACCOUNT_DISABLED"}';
        return jsonResponse(body, 401);
      });
      final interceptor = buildInterceptor(
        ({required bool forceRefresh}) async => 'token',
        terminalInvalidTokenHandler: () async => invalidations += 1,
      );
      final dio = buildDio(adapter, interceptor);

      await expectLater(
        dio.get<String>('http://192.168.0.71:5000/api/predict'),
        throwsA(isA<DioException>()),
      );

      expect(adapter.requests, hasLength(2));
      expect(invalidations, 0);
    },
  );

  for (final statusCode in [403, 404, 408, 429, 500, 503]) {
    test('$statusCode never retries or invalidates the session', () async {
      var invalidations = 0;
      final adapter = _RecordingAdapter(
        (_) => jsonResponse('{"code":"OTHER"}', statusCode),
      );
      final interceptor = buildInterceptor(
        ({required bool forceRefresh}) async => 'token',
        terminalInvalidTokenHandler: () async => invalidations += 1,
      );
      final dio = buildDio(adapter, interceptor);

      await expectLater(
        dio.get<String>('http://192.168.0.71:5000/api/predict'),
        throwsA(isA<DioException>()),
      );

      expect(adapter.requests, hasLength(1));
      expect(invalidations, 0);
    });
  }

  test('non-AI 401 never retries or invalidates the session', () async {
    var invalidations = 0;
    final adapter = _RecordingAdapter(
      (_) => jsonResponse('{"code":"INVALID_TOKEN"}', 401),
    );
    final interceptor = buildInterceptor(
      ({required bool forceRefresh}) async => 'token',
      terminalInvalidTokenHandler: () async => invalidations += 1,
    );
    final dio = buildDio(adapter, interceptor);

    await expectLater(
      dio.get<String>('https://example.com/api/documents/extract'),
      throwsA(isA<DioException>()),
    );

    expect(adapter.requests, hasLength(1));
    expect(invalidations, 0);
  });

  for (final failureType in [
    DioExceptionType.connectionError,
    DioExceptionType.receiveTimeout,
  ]) {
    test('$failureType never invalidates the session', () async {
      var invalidations = 0;
      final adapter = _RecordingAdapter((request) {
        throw DioException(requestOptions: request, type: failureType);
      });
      final interceptor = buildInterceptor(
        ({required bool forceRefresh}) async => 'token',
        terminalInvalidTokenHandler: () async => invalidations += 1,
      );
      final dio = buildDio(adapter, interceptor);

      await expectLater(
        dio.get<String>('http://192.168.0.71:5000/api/predict'),
        throwsA(isA<DioException>()),
      );

      expect(adapter.requests, hasLength(1));
      expect(invalidations, 0);
    });
  }

  test(
    '401 upload retry resends multipart bytes with the refreshed token',
    () async {
      final adapter = _RecordingAdapter(
        (request) => ResponseBody.fromString(
          '{}',
          request.headers['Authorization'] == 'Bearer fresh' ? 200 : 401,
        ),
      );
      final interceptor = buildInterceptor(
        ({required bool forceRefresh}) async =>
            forceRefresh ? 'fresh' : 'expired',
      );
      final dio = buildDio(adapter, interceptor);
      final form = FormData.fromMap({
        'document_type': 'insurance',
        'image': MultipartFile.fromBytes([1, 2, 3], filename: 'synthetic.jpg'),
      });
      final response = await dio.post<String>(
        'http://192.168.0.71:5050/api/documents/extract',
        data: form,
      );
      expect(response.statusCode, 200);
      expect(adapter.requests, hasLength(2));
      expect(form.isFinalized, isTrue);
      for (final body in adapter.requestBodies) {
        final text = latin1.decode(body);
        expect(text, contains('name="document_type"'));
        expect(text, contains('insurance'));
        expect(text, contains('name="image"'));
        expect(text, contains('filename="synthetic.jpg"'));
        expect(body, containsAllInOrder([1, 2, 3]));
      }
    },
  );

  test('never retries non-401 responses', () async {
    final adapter = _RecordingAdapter(
      (_) => ResponseBody.fromString('{"code":"RATE_LIMITED"}', 429),
    );

    final interceptor = buildInterceptor(
      ({required bool forceRefresh}) async => 'token',
    );
    final dio = buildDio(adapter, interceptor);

    await expectLater(
      dio.get<String>('http://192.168.0.71:5000/api/predict'),
      throwsA(
        isA<DioException>().having(
          (e) => e.response?.statusCode,
          'status',
          429,
        ),
      ),
    );
    expect(adapter.requests.length, 1);
  });
}
