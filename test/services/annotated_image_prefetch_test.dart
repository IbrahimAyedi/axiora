import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/app/config/env_config.dart';
import 'package:smart_constat/core/network/authenticated_image_cache.dart';
import 'package:smart_constat/features/constat/data/services/damage_prediction_service.dart';

class _PrefetchDio extends Fake implements Dio {
  static const resultUrl =
      'http://192.168.0.71:5000/api/results/request/001.jpg';

  @override
  Future<Response<T>> postUri<T>(
    Uri uri, {
    Object? data,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onSendProgress,
    void Function(int, int)? onReceiveProgress,
  }) async {
    return Response<Object?>(
          requestOptions: RequestOptions(path: uri.toString()),
          statusCode: 200,
          data: {
            'success': true,
            'results': [
              {
                'annotated_image_url': '/api/results/request/001.jpg',
                'damage_detected': true,
                'detections_count': 1,
                'detections': [],
              },
            ],
            'total_detections': 1,
          },
        )
        as Response<T>;
  }

  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    expect(path, resultUrl);
    expect(options?.responseType, ResponseType.bytes);
    return Response<List<int>>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: const [0xff, 0xd8, 0xff, 0xd9],
        )
        as Response<T>;
  }
}

void main() {
  setUp(() {
    ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'DAMAGE_API_BASE_URL': 'http://192.168.0.71:5000',
    });
    EnvConfig.setMockValuesForTest({'DAMAGE_PREDICT_CONF': '0.25'});
    AuthenticatedImageCache.clear();
  });

  tearDown(() {
    ApiConfig.clearMockValues();
    EnvConfig.clearMockValuesForTest();
    AuthenticatedImageCache.clear();
  });

  test('prediction prefetches protected annotation bytes for the UI', () async {
    final file = await File('test_annotation.jpg').writeAsBytes([1]);
    try {
      await DamagePredictionService(_PrefetchDio()).predict(file);
      expect(AuthenticatedImageCache.get(_PrefetchDio.resultUrl), const [
        0xff,
        0xd8,
        0xff,
        0xd9,
      ]);
    } finally {
      await file.delete();
    }
  });
}
