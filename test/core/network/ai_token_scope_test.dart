import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/network/ai_dio_factory.dart';

class _StubAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  final int statusCode;

  _StubAdapter({this.statusCode = 200});

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString('{"ok":true}', statusCode);
  }
}

AiAuthInterceptor _interceptorWith(String? token) =>
    AiAuthInterceptor(
      idTokenProvider: ({required bool forceRefresh}) async => token,
    );

Dio _dioWith(_StubAdapter adapter, AiAuthInterceptor interceptor) {
  final dio = Dio();
  dio.httpClientAdapter = adapter;
  interceptor.attach(dio);
  dio.interceptors.add(interceptor);
  return dio;
}

/// Part 6 regression guards:
/// 1. The AI auth interceptor must NEVER attach a Firebase bearer token to
///    Cloudinary (third-party) requests.
/// 2. Token attachment uses EXACT ORIGIN matching (scheme + host + effective
///    port). Same-host/wrong-port and same-host/wrong-scheme URLs never
///    receive tokens — including stale/historical image URLs routed through
///    AuthAwareImage's AiDio client.
void main() {
  setUp(() {
    ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'OCR_API_BASE_URL': 'http://192.168.0.71:5050',
      'DAMAGE_API_BASE_URL': 'http://192.168.0.71:5000',
    });
  });

  tearDown(() {
    ApiConfig.clearMockValues();
  });

  test('A+B: exact configured origins receive the Firebase token', () async {
    final adapter = _StubAdapter();
    final dio = _dioWith(adapter, _interceptorWith('secret-token'));

    await dio.get<String>('http://192.168.0.71:5000/api/predict');
    await dio.get<String>('http://192.168.0.71:5050/api/documents/extract');

    expect(adapter.requests[0].headers['Authorization'], 'Bearer secret-token');
    expect(adapter.requests[1].headers['Authorization'], 'Bearer secret-token');
  });

  test(
      'C: same host, WRONG PORT does NOT receive a Firebase token',
      () async {
    final adapter = _StubAdapter();
    final dio = _dioWith(adapter, _interceptorWith('secret-token'));

    await dio.get<String>('http://192.168.0.71:9999/api/predict');

    expect(adapter.requests.single.headers['Authorization'], isNull);
  });

  test(
      'D: same host+port, WRONG SCHEME (https) does NOT receive a token',
      () async {
    final adapter = _StubAdapter();
    final dio = _dioWith(adapter, _interceptorWith('secret-token'));

    await dio.get<String>('https://192.168.0.71:5000/api/predict');

    expect(adapter.requests.single.headers['Authorization'], isNull);
  });

  test('E: Cloudinary receives NO Firebase token', () async {
    final adapter = _StubAdapter();
    final dio = _dioWith(adapter, _interceptorWith('secret-token'));

    await dio.get<String>('https://api.cloudinary.com/v1_1/demo/auto/upload');

    expect(adapter.requests.single.headers['Authorization'], isNull);
  });

  test('F: completely unrelated host receives NO Firebase token', () async {
    final adapter = _StubAdapter();
    final dio = _dioWith(adapter, _interceptorWith('secret-token'));

    await dio.get<String>('https://evil.example.com/steal');

    expect(adapter.requests.single.headers['Authorization'], isNull);
  });

  test('G: 401 retry occurs ONLY for an exact configured AI origin',
      () async {
    // Exact configured origin -> retry happens.
    final aiAdapter = _StubAdapter(statusCode: 401);
    final aiDio = _dioWith(aiAdapter, _interceptorWith('stale-token'));
    await expectLater(
      aiDio.get<String>('http://192.168.0.71:5000/api/predict'),
      throwsA(isA<DioException>()),
    );
    expect(aiAdapter.requests.length, 2); // initial + one forced-refresh retry

    // Same host, WRONG PORT -> no token attached, no retry.
    final wrongPortAdapter = _StubAdapter(statusCode: 401);
    final wrongPortDio =
        _dioWith(wrongPortAdapter, _interceptorWith('stale-token'));
    await expectLater(
      wrongPortDio.get<String>('http://192.168.0.71:9999/api/predict'),
      throwsA(isA<DioException>()),
    );
    expect(wrongPortAdapter.requests.length, 1); // no retry
    expect(wrongPortAdapter.requests.single.headers['Authorization'], isNull);
  });

  test(
      'H: 401 from a same-host/non-AI port does NOT trigger token refresh',
      () async {
    var providerCalls = 0;
    final adapter = _StubAdapter(statusCode: 401);
    final countingInterceptor = AiAuthInterceptor(
      idTokenProvider: ({required bool forceRefresh}) async {
        providerCalls += 1;
        return forceRefresh ? 'fresh-token' : 'stale-token';
      },
    );
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    countingInterceptor.attach(dio);
    dio.interceptors.add(countingInterceptor);

    await expectLater(
      dio.get<String>('http://192.168.0.71:9999/api/predict'),
      throwsA(isA<DioException>()),
    );

    expect(adapter.requests.length, 1);
    expect(providerCalls, 0); // not even an initial fetch for non-AI origins
  });

  test(
      'default ports are normalized (https:443 / http:80 are the same origin)',
      () async {
    ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'OCR_API_BASE_URL': 'https://damage.example.com',
      'DAMAGE_API_BASE_URL': 'http://192.168.0.71',
    });
    final adapter = _StubAdapter();
    final dio = _dioWith(adapter, _interceptorWith('secret-token'));

    await dio.get<String>('https://damage.example.com/api/predict');
    await dio.get<String>('https://damage.example.com:443/api/classes');
    await dio.get<String>('http://192.168.0.71/health');
    await dio.get<String>('http://192.168.0.71:80/api/x');

    for (final request in adapter.requests) {
      expect(request.headers['Authorization'], 'Bearer secret-token');
    }

    ApiConfig.clearMockValues();
  });

  test(
      'AuthAwareImage path: stale/historical URLs sharing the AI host but on '
      'another port/scheme NEVER receive Firebase Authorization',
      () async {
    final adapter = _StubAdapter();
    final dio = _dioWith(adapter, _interceptorWith('secret-token'));

    // Persisted historical records may contain arbitrary URLs like these.
    await dio.get<List<int>>(
      'http://192.168.0.71:9999/api/results/old.png',
      options: Options(responseType: ResponseType.bytes),
    );
    await dio.get<List<int>>(
      'https://192.168.0.71:5000/api/results/old.png',
      options: Options(responseType: ResponseType.bytes),
    );

    expect(adapter.requests[0].headers['Authorization'], isNull);
    expect(adapter.requests[1].headers['Authorization'], isNull);
  });

  test('canonicalOrigin normalizes scheme/host/port correctly', () {
    expect(
      AiAuthInterceptor.canonicalOrigin(
          Uri.parse('HTTP://Example.COM:80/path')),
      'http://example.com:80',
    );
    expect(
      AiAuthInterceptor.canonicalOrigin(Uri.parse('https://example.com')),
      'https://example.com:443',
    );
    expect(
      AiAuthInterceptor.canonicalOrigin(Uri.parse('https://example.com:443')),
      'https://example.com:443',
    );
    expect(
      AiAuthInterceptor.canonicalOrigin(Uri.parse('http://example.com:8080')),
      'http://example.com:8080',
    );
    expect(AiAuthInterceptor.canonicalOrigin(Uri.parse('/relative')), isNull);
    expect(AiAuthInterceptor.canonicalOrigin(Uri.parse('ftp://x')), isNull);
  });
}

