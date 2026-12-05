import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/network/ai_dio_factory.dart';
import 'package:smart_constat/core/services/insurance_ocr_service.dart';

class MockDio extends Fake implements Dio {
  final Future<Response<dynamic>> Function(
    String path, {
    Object? data,
    Options? options,
  })
  onPost;

  MockDio({required this.onPost});

  @override
  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onSendProgress,
    void Function(int, int)? onReceiveProgress,
  }) async {
    final res = await onPost(path, data: data, options: options);
    return res as Response<T>;
  }
}

void main() {
  setUp(() {
    ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'OCR_API_BASE_URL': 'http://localhost:5050',
    });
  });

  tearDown(() {
    ApiConfig.clearMockValues();
  });

  test('InsuranceOcrService sends correct multipart request', () async {
    bool postCalled = false;
    final mockDio = MockDio(
      onPost: (path, {data, options}) async {
        postCalled = true;
        expect(path, 'http://localhost:5050/api/documents/extract');
        expect(data, isA<FormData>());

        final formData = data as FormData;
        expect(formData.fields.length, 1);
        expect(formData.fields[0].key, 'document_type');
        expect(formData.fields[0].value, 'insurance');

        expect(formData.files.length, 1);
        expect(formData.files[0].key, 'image');
        expect(formData.files[0].value.filename, 'test_image.jpg');

        return Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'success': true,
            'fields': {'companyName': 'AXA'},
          },
        );
      },
    );

    final service = InsuranceOcrService(dio: mockDio);
    final file = File('test_image.jpg');
    // Create a dummy file for the test
    await file.writeAsBytes([0, 1, 2]);

    final response = await service.extractInsurance(file);
    expect(postCalled, isTrue);
    expect(response.success, isTrue);
    expect(response.fields?.companyName, 'AXA');

    await file.delete();
  });

  test(
    'InsuranceOcrService handles DioException correctly (timeout)',
    () async {
      final mockDio = MockDio(
        onPost: (path, {data, options}) async {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.connectionTimeout,
          );
        },
      );

      final service = InsuranceOcrService(dio: mockDio);
      final file = File('test_image.jpg');
      await file.writeAsBytes([0, 1, 2]);

      final response = await service.extractInsurance(file);
      expect(response.success, isFalse);
      expect(response.error, contains('timed out'));

      await file.delete();
    },
  );

  test('InsuranceOcrService handles 400 with backend error message', () async {
    final mockDio = MockDio(
      onPost: (path, {data, options}) async {
        throw DioException(
          requestOptions: RequestOptions(path: path),
          response: Response(
            requestOptions: RequestOptions(path: path),
            statusCode: 400,
            data: {'error': 'Invalid image format'},
          ),
          type: DioExceptionType.badResponse,
        );
      },
    );

    final service = InsuranceOcrService(dio: mockDio);
    final file = File('test_image.jpg');
    await file.writeAsBytes([0, 1, 2]);

    final response = await service.extractInsurance(file);
    expect(response.success, isFalse);
    expect(response.error, 'Invalid image format');

    await file.delete();
  });

  test(
    '503 authentication failure is distinct from a busy OCR service',
    () async {
      final file = File('test_auth_image.jpg');
      await file.writeAsBytes([0, 1, 2]);
      addTearDown(() async {
        if (await file.exists()) await file.delete();
      });
      final mockDio = MockDio(
        onPost: (path, {data, options}) async {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.badResponse,
            response: Response(
              requestOptions: RequestOptions(path: path),
              statusCode: 503,
              data: {
                'code': 'AUTH_SERVICE_UNAVAILABLE',
                'error': 'Private backend diagnostic',
              },
            ),
          );
        },
      );
      final response = await InsuranceOcrService(
        dio: mockDio,
      ).extractInsurance(file);
      expect(response.errorCode, 'AUTH_SERVICE_UNAVAILABLE');
      expect(response.error, isNot(contains('Private backend diagnostic')));
    },
  );

  test(
    'terminal auth recovery is not mapped to a generic OCR response',
    () async {
      final request = RequestOptions(
        path: 'http://localhost:5050/api/documents/extract',
        extra: {AiAuthInterceptor.terminalInvalidTokenExtraKey: true},
      );
      final mockDio = MockDio(
        onPost: (path, {data, options}) async {
          throw DioException(
            requestOptions: request,
            response: Response<dynamic>(
              requestOptions: request,
              statusCode: 401,
              data: {'code': 'INVALID_TOKEN'},
            ),
            type: DioExceptionType.badResponse,
          );
        },
      );
      final service = InsuranceOcrService(dio: mockDio);
      final file = File('test_image.jpg');
      await file.writeAsBytes([0, 1, 2]);
      addTearDown(() async {
        if (await file.exists()) await file.delete();
      });

      await expectLater(
        service.extractInsurance(file),
        throwsA(isA<TerminalAuthRecoveryException>()),
      );
    },
  );

  test('insurance scan preserves document type mismatch code', () async {
    final request = RequestOptions(
      path: 'http://localhost:5050/api/documents/extract',
    );
    final mockDio = MockDio(
      onPost: (path, {data, options}) async {
        throw DioException(
          requestOptions: request,
          response: Response<dynamic>(
            requestOptions: request,
            statusCode: 422,
            data: {'code': 'DOCUMENT_TYPE_MISMATCH'},
          ),
          type: DioExceptionType.badResponse,
        );
      },
    );
    final file = File('test_insurance_mismatch.jpg');
    await file.writeAsBytes([0, 1, 2]);
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });

    final response = await InsuranceOcrService(
      dio: mockDio,
    ).extractInsurance(file);

    expect(response.success, isFalse);
    expect(response.errorCode, 'DOCUMENT_TYPE_MISMATCH');
  });
}
