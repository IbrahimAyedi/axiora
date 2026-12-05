import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/services/document_ai_service.dart';

class _PermitDio extends Fake implements Dio {
  _PermitDio(this.body);
  final Map<String, dynamic> body;

  @override
  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async => Response<T>(
    requestOptions: RequestOptions(path: path),
    statusCode: 200,
    data: body as T,
  );
}

void main() {
  late Directory temporary;
  late File image;
  setUp(() {
    ApiConfig.setMockValues({
      'APP_FLAVOR': 'dev',
      'OCR_API_BASE_URL': 'http://localhost:5050',
    });
    temporary = Directory.systemTemp.createTempSync('axiora_synthetic_permit_');
    image = File('${temporary.path}/synthetic.jpg')..writeAsBytesSync([1, 2]);
  });
  tearDown(() {
    image.deleteSync();
    temporary.deleteSync();
    ApiConfig.clearMockValues();
  });

  for (final source in ['canonical', 'numbered', 'unreadable', 'cin']) {
    test('synthetic permit number mapping: $source', () async {
      final service = DocumentAiService(
        dio: _PermitDio({
          'success': true,
          'document_type': 'driving_license',
          'fields': {
            'firstName': 'DEMO',
            'lastName': 'TEST',
            'nationalId': '12345678',
            'licenseNumber': switch (source) {
              'canonical' => '00123456',
              'cin' => '12345678',
              _ => null,
            },
          },
          'raw_visible_fields': {if (source == 'numbered') '5': '00123456'},
        }),
      );
      final result = await service.extractDriverLicense(image);
      expect(
        result.licenseNumber,
        source == 'canonical' || source == 'numbered' ? '00123456' : isNull,
      );
    });
  }
}
