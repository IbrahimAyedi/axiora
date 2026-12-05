import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/services/document_ai_service.dart';

class _FakeDio extends Fake implements Dio {
  _FakeDio(this.handler);
  final Future<Response<dynamic>> Function(String path, Object? data) handler;

  @override
  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    void Function(int, int)? onSendProgress,
    void Function(int, int)? onReceiveProgress,
  }) async => (await handler(path, data)) as Response<T>;
}

void main() {
  setUp(
    () => ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'OCR_API_BASE_URL': 'http://localhost:5050',
    }),
  );
  tearDown(ApiConfig.clearMockValues);

  test('maps structured driving licence fields into current model', () async {
    final image = File('document_ai_driver_test.jpg')..writeAsBytesSync([1, 2]);
    addTearDown(() => image.deleteSync());
    final service = DocumentAiService(
      dio: _FakeDio((path, data) async {
        expect(path, 'http://localhost:5050/api/documents/extract');
        final form = data as FormData;
        expect(form.fields.single.value, 'driving_license');
        return Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'success': true,
            'document_type': 'driving_license',
            'confidence': 0.8,
            'fields': {
              'firstName': 'DEMO CITY',
              'lastName': 'USER CITY',
              'fullName': 'DEMO USER CITY',
              'birthPlace': 'CITY',
              'nationalId': '12 345 678',
              'licenseNumber': '01/999999',
              'dateOfBirth': '1990-01-01',
              'issueDate': '2020-02-03',
              'expiryDate': '2030-02-03',
              'category': 'B',
            },
          },
        );
      }),
    );
    final result = await service.extractDriverLicense(image);
    expect(result.displayName, 'USER DEMO');
    expect(result.firstName, 'DEMO');
    expect(result.lastName, 'USER');
    expect(result.birthPlace, 'CITY');
    expect(result.nationalId, '12345678');
    expect(result.licenseNumber, '01/999999');
    expect(result.dateOfBirth, '1990-01-01');
    expect(result.issueDate, '2020-02-03');
    expect(result.expiryDate, '2030-02-03');
    expect(result.category, 'B');
    expect(result.confidence, 0.8);
  });

  test(
    'maps the live Tunisian permis response and numbered raw fields',
    () async {
      final image = File('document_ai_live_permis_test.jpg')
        ..writeAsBytesSync([1, 2]);
      addTearDown(() => image.deleteSync());
      final service = DocumentAiService(
        dio: _FakeDio(
          (path, data) async => Response(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'success': true,
              'document_type': 'driving_license',
              'confidence': 0.92,
              'fields': {
                'firstName': 'IBRAHIM',
                'lastName': 'AYEDI',
                'fullName': 'IBRAHIM AYEDI',
                'birthPlace': 'SFAX',
                'nationalId': '02301413',
                'licenseNumber': null,
              },
              'raw_visible_fields': {
                '1': 'AYEDI',
                '2': 'IBRAHIM',
                '3': 'SFAX',
                '4d': '02/301413',
                '5': '11122760',
              },
            },
          ),
        ),
      );

      final result = await service.extractDriverLicense(image);
      expect(result.firstName, 'IBRAHIM');
      expect(result.lastName, 'AYEDI');
      expect(result.birthPlace, 'SFAX');
      expect(result.displayName, 'AYEDI IBRAHIM');
      expect(result.nationalId, '02301413');
      expect(result.licenseNumber, '11122760');
    },
  );
  for (final alias in [
    'licenseNumber',
    'licenceNumber',
    'permitNumber',
    'driverLicenseNumber',
  ]) {
    test('accepts the $alias permit-number alias', () async {
      final image = File('document_ai_alias_test.jpg')
        ..writeAsBytesSync([1, 2]);
      addTearDown(() => image.deleteSync());
      final service = DocumentAiService(
        dio: _FakeDio(
          (path, data) async => Response(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'success': true,
              'document_type': 'driving_license',
              'fields': {
                'firstName': 'IBRAHIM',
                'lastName': 'AYEDI',
                'birthPlace': 'SFAX',
                'nationalId': '02301413',
                alias: '11122760',
              },
            },
          ),
        ),
      );

      expect(
        (await service.extractDriverLicense(image)).licenseNumber,
        '11122760',
      );
    });
  }
  test('maps structured vehicle fields and rejects type mismatch', () async {
    final image = File('document_ai_vehicle_test.jpg')
      ..writeAsBytesSync([1, 2]);
    addTearDown(() => image.deleteSync());
    final mapped = DocumentAiService(
      dio: _FakeDio(
        (path, data) async => Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'success': true,
            'document_type': 'vehicle_registration',
            'confidence': 1,
            'fields': {
              'ownerName': 'DEMO USER',
              'plateNumber': '999 TU 999',
              'brand': 'TESTMOTOR',
              'model': 'DEMO-X',
              'vin': 'WVWZZZ1JZXW000001',
            },
          },
        ),
      ),
    );
    expect((await mapped.extractVehicleRegistration(image)).brand, 'TESTMOTOR');

    final mismatch = DocumentAiService(
      dio: _FakeDio(
        (path, data) async => Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'success': true,
            'document_type': 'insurance',
            'fields': <String, dynamic>{},
          },
        ),
      ),
    );
    await expectLater(
      mismatch.extractVehicleRegistration(image),
      throwsA(isA<DocumentAiException>()),
    );
  });

  for (final detectedType in ['vehicle_registration', 'insurance']) {
    test('$detectedType uploaded as permis is rejected', () async {
      final image = File('document_ai_mismatch_$detectedType.jpg')
        ..writeAsBytesSync([1, 2]);
      addTearDown(() => image.deleteSync());
      final service = DocumentAiService(
        dio: _FakeDio(
          (path, data) async => Response(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'success': true,
              'document_type': detectedType,
              'fields': <String, dynamic>{},
            },
          ),
        ),
      );

      await expectLater(
        service.extractDriverLicense(image),
        throwsA(
          isA<DocumentAiException>().having(
            (error) => error.code,
            'code',
            'DOCUMENT_TYPE_MISMATCH',
          ),
        ),
      );
    });
  }

  test('CIN reused as licence number is cleared deterministically', () async {
    final image = File('document_ai_id_collision.jpg')
      ..writeAsBytesSync([1, 2]);
    addTearDown(() => image.deleteSync());
    final service = DocumentAiService(
      dio: _FakeDio(
        (path, data) async => Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'success': true,
            'document_type': 'driving_license',
            'fields': {'nationalId': '12345678', 'licenseNumber': '12345678'},
          },
        ),
      ),
    );

    final result = await service.extractDriverLicense(image);
    expect(result.nationalId, '12345678');
    expect(result.licenseNumber, isNull);
  });

  test('invalid scanned CIN stays editable for verification', () async {
    final image = File('document_ai_invalid_cin.jpg')..writeAsBytesSync([1, 2]);
    addTearDown(() => image.deleteSync());
    final service = DocumentAiService(
      dio: _FakeDio(
        (path, data) async => Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'success': true,
            'document_type': 'driving_license',
            'fields': {
              'firstName': 'IBRAHIM SFAX',
              'lastName': 'AYEDI',
              'fullName': 'AYEDI IBRAHIM SFAX',
              'birthPlace': 'SFAX',
              'nationalId': '12 345 67',
            },
          },
        ),
      ),
    );

    final result = await service.extractDriverLicense(image);
    expect(result.displayName, 'AYEDI IBRAHIM');
    expect(result.firstName, 'IBRAHIM');
    expect(result.lastName, 'AYEDI');
    expect(result.birthPlace, 'SFAX');
    expect(result.nationalId, '1234567');
  });
}
