import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/app/config/env_config.dart';
import 'package:smart_constat/core/network/ai_dio_factory.dart';
import 'package:smart_constat/features/constat/data/services/damage_prediction_service.dart';

class MockDio extends Fake implements Dio {
  final Future<Response<dynamic>> Function(
    Uri uri, {
    Object? data,
    Options? options,
  })
  onPostUri;

  MockDio({required this.onPostUri});

  @override
  Future<Response<T>> postUri<T>(
    Uri uri, {
    Object? data,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onSendProgress,
    void Function(int, int)? onReceiveProgress,
  }) async {
    final res = await onPostUri(uri, data: data, options: options);
    return res as Response<T>;
  }
}

void main() {
  setUp(() {
    ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'DAMAGE_API_BASE_URL': 'http://192.168.0.71:5000',
    });
    EnvConfig.setMockValuesForTest({'DAMAGE_PREDICT_CONF': '0.3'});
  });

  tearDown(() {
    ApiConfig.clearMockValues();
    EnvConfig.clearMockValuesForTest();
  });

  test(
    'predict preserves multipart contract incl. include_base64=false',
    () async {
      Uri? capturedUri;
      FormData? capturedForm;
      final mockDio = MockDio(
        onPostUri: (uri, {data, options}) async {
          capturedUri = uri;
          capturedForm = data! as FormData;
          return Response(
            requestOptions: RequestOptions(path: uri.toString()),
            statusCode: 200,
            data: {
              'success': true,
              'request_id': 'abc',
              'results': [
                {
                  'annotated_image': '001_x_detected.jpg',
                  'damage_detected': true,
                  'detections_count': 1,
                  'detections': [],
                },
              ],
              'total_detections': 1,
            },
          );
        },
      );

      final service = DamagePredictionService(mockDio);
      final file = File('test_car.jpg');
      await file.writeAsBytes([1, 2, 3]);

      try {
        await service.predict(file, vehicleMake: 'Peugeot', region: 'Tunis');
      } finally {
        await file.delete();
      }

      expect(capturedUri.toString(), 'http://192.168.0.71:5000/api/predict');
      final fields = {for (final f in capturedForm!.fields) f.key: f.value};
      expect(fields['conf'], '0.3');
      expect(fields['include_base64'], 'false');
      expect(fields['make'], 'Peugeot');
      expect(fields['region'], 'Tunis');
      expect(capturedForm!.files.length, 1);
      expect(capturedForm!.files[0].key, 'images');
    },
  );

  test('maps security status codes to stable friendly messages', () async {
    final cases = <int, String>{
      401: 'Session expirée',
      403: 'Accès refusé',
      413: 'trop volumineuse',
      422: 'non supporté ou endommagé',
      429: 'Trop de demandes',
      503: 'occupé',
    };

    for (final entry in cases.entries) {
      final mockDio = MockDio(
        onPostUri: (uri, {data, options}) async {
          throw DioException(
            requestOptions: RequestOptions(path: uri.toString()),
            response: Response(
              requestOptions: RequestOptions(path: uri.toString()),
              statusCode: entry.key,
              data: {'code': 'WHATEVER', 'error': 'internal python traceback'},
            ),
            type: DioExceptionType.badResponse,
          );
        },
      );
      final service = DamagePredictionService(mockDio);
      final file = File('test_car_${entry.key}.jpg');
      await file.writeAsBytes([1]);
      try {
        await service.predict(file);
        fail('expected exception for ${entry.key}');
      } on DamagePredictionException catch (e) {
        expect(e.message, contains(entry.value), reason: 'status ${entry.key}');
        // Never leaks raw backend internals.
        expect(e.message.contains('traceback'), isFalse);
      } finally {
        await file.delete();
      }
    }
  });

  test(
    'server auth failures do not tell a valid session to sign in again',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'damage-auth-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = await File('${directory.path}/photo.jpg').writeAsBytes([1]);
      for (final terminal in [false, true]) {
        final client = MockDio(
          onPostUri: (uri, {data, options}) async {
            final request = RequestOptions(
              path: uri.toString(),
              extra: {
                AiAuthInterceptor.retriedExtraKey: true,
                AiAuthInterceptor.terminalInvalidTokenExtraKey: terminal,
              },
            );
            throw DioException(
              requestOptions: request,
              response: Response(
                requestOptions: request,
                statusCode: 401,
                data: {'code': 'INVALID_TOKEN'},
              ),
              type: DioExceptionType.badResponse,
            );
          },
        );
        await expectLater(
          DamagePredictionService(client).predict(file),
          throwsA(
            isA<DamagePredictionException>().having(
              (error) => error.message,
              'message',
              contains(terminal ? 'Session expirée' : 'Vous restez connecté'),
            ),
          ),
        );
      }

      final client = MockDio(
        onPostUri: (uri, {data, options}) async {
          final request = RequestOptions(path: uri.toString());
          throw DioException(
            requestOptions: request,
            response: Response(
              requestOptions: request,
              statusCode: 503,
              data: {
                'code': 'AUTH_SERVICE_UNAVAILABLE',
                'error': 'private details',
              },
            ),
            type: DioExceptionType.badResponse,
          );
        },
      );
      await expectLater(
        DamagePredictionService(client).predict(file),
        throwsA(
          isA<DamagePredictionException>().having(
            (error) => error.message,
            'message',
            contains('Vous restez connecté'),
          ),
        ),
      );
    },
  );
}
