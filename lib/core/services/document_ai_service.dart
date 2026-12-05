import '../network/local_ai_client.dart';
import 'local_backend.dart';
import 'ocr_service.dart';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/api_config.dart';
import '../models/insurance_ocr_response.dart';
import '../models/ocr_result.dart';
import '../network/ai_dio_factory.dart';
import '../utils/constat_field_validation.dart';

const localVisionPilotEnabled = bool.fromEnvironment('USE_LOCAL_VISION_PILOT');

final documentAiServiceProvider = Provider<DocumentAiService>((ref) {
  return DocumentAiService(
    localVisionOnly: localVisionPilotEnabled,
    dio: LocalBackendConfig.enabled
        ? createLocalAiClient(ref.read(localBackendProvider))
        : null,
  );
});

class DocumentAiException implements Exception {
  const DocumentAiException(this.code);
  final String code;

  @override
  String toString() => 'Document extraction failed: $code';
}

String documentScanErrorMessage(Object error, String type) {
  final code = error is DocumentAiException ? error.code : null;
  return switch (code) {
    'DOCUMENT_TYPE_MISMATCH' => documentTypeMismatchMessage(type),
    'SYNTHETIC_DOCUMENT_REQUIRED' =>
      'Cette image n’a pas été envoyée. Faites approuver l’empreinte de la photo fictive ou choisissez un JPEG de test approuvé.',
    'SYNTHETIC_PHOTO_ALREADY_USED' =>
      'L’autorisation de cette photo a déjà été utilisée.',
    'AI_BUSY' || 'PROVIDER_RATE_LIMITED' || 'LOCAL_VISION_BUSY' =>
      'Le service Vision est temporairement saturé. Réessayez dans un instant.',
    'AUTH_REQUIRED' => 'Session expirée. Veuillez vous reconnecter.',
    'TIMEOUT' || 'LOCAL_VISION_TIMEOUT' || 'PROVIDER_TIMEOUT' =>
      'Le service Vision a mis trop de temps à répondre. Réessayez.',
    'NO_READABLE_FIELDS' =>
      'Aucune information lisible. Reprenez une photo nette du document entier.',
    'LOCAL_VISION_NOT_ENABLED' || 'LOCAL_VISION_REQUIRED' =>
      'Le pilote Vision local est indisponible. Réessayez ou saisissez les informations manuellement.',
    'INVALID_RESPONSE' || 'INVALID_MODEL_RESPONSE' =>
      'Le service Vision a renvoyé un résultat illisible. Réessayez.',
    _ =>
      'Le service Vision est indisponible. Réessayez ou saisissez les informations manuellement.',
  };
}

String localDocumentScanErrorMessage(Object error, String type) =>
    switch (error) {
      DocumentAiException() => documentScanErrorMessage(error, type),
      LocalDocumentOcrFailure.wrongType => documentTypeMismatchMessage(type),
      LocalDocumentOcrFailure.noFields =>
        'Aucune information lisible. Reprenez une photo nette du document entier.',
      _ =>
        'La lecture sur cet appareil a échoué. Réessayez ou saisissez les informations manuellement.',
    };

String documentTypeMismatchMessage(
  String expectedType,
) => switch (expectedType) {
  'driving_license' =>
    'Le document d\u00e9tect\u00e9 ne correspond pas au permis de conduire. V\u00e9rifiez le document et r\u00e9essayez.',
  'insurance' =>
    'Le document d\u00e9tect\u00e9 ne correspond pas \u00e0 une attestation d\u2019assurance. V\u00e9rifiez le document et r\u00e9essayez.',
  'vehicle_registration' =>
    'Le document d\u00e9tect\u00e9 ne correspond pas \u00e0 une carte grise. V\u00e9rifiez le document et r\u00e9essayez.',
  _ =>
    'Le document d\u00e9tect\u00e9 ne correspond pas au document attendu. V\u00e9rifiez le document et r\u00e9essayez.',
};

class DocumentAiService implements DocumentScanner {
  DocumentAiService({Dio? dio, this.localVisionOnly = false})
    : _dio = dio ?? AiDio.create();

  final Dio _dio;
  final bool localVisionOnly;

  @override
  Future<DriverLicenseData> readDriverLicense(File image) =>
      extractDriverLicense(image);

  @override
  Future<VehicleDocumentData> readVehicleRegistration(File image) =>
      extractVehicleRegistration(image);

  @override
  Future<InsuranceOcrResponse> readInsurance(File image) async {
    final result = await _extract(image, 'insurance', null);
    return InsuranceOcrResponse.fromJson(result.data);
  }

  Future<DriverLicenseData> extractDriverLicense(
    File image, {
    String? externalDemoConsent,
  }) async {
    final result = await _extract(
      image,
      'driving_license',
      externalDemoConsent,
    );
    final fields = result.fields;
    final visible = result.rawVisibleFields;
    final birthPlace =
        fields.stringAny(const [
          'birthPlace',
          'birth_place',
          'placeOfBirth',
          'place',
        ]) ??
        visible.stringAny(const [
          'birthPlace',
          'birth_place',
          'placeOfBirth',
          'place',
          '3',
        ]);
    final firstName = personalNameWithoutLocation(
      fields.stringAny(const [
            'firstName',
            'first_name',
            'givenName',
            'given_name',
            'prenom',
          ]) ??
          visible.stringAny(const [
            'firstName',
            'first_name',
            'givenName',
            'given_name',
            'prenom',
            '2',
          ]),
      birthPlace,
    );
    final lastName = personalNameWithoutLocation(
      fields.stringAny(const [
            'lastName',
            'last_name',
            'surname',
            'familyName',
            'family_name',
            'nom',
          ]) ??
          visible.stringAny(const [
            'lastName',
            'last_name',
            'surname',
            'familyName',
            'family_name',
            'nom',
            '1',
          ]),
      birthPlace,
    );
    final cleanedFullName = personalNameWithoutLocation(
      fields.stringAny(const ['fullName', 'full_name', 'displayName', 'name']),
      birthPlace,
    );
    final nationalId = _nationalId(
      fields.stringAny(const ['nationalId', 'national_id', 'cin', 'CIN']) ??
          visible.stringAny(const [
            'nationalId',
            'national_id',
            'cin',
            'CIN',
            '4d',
          ]),
    );
    final mappedLicenseNumber = _licenseNumber(
      fields.stringAny(const [
        'licenseNumber',
        'licenceNumber',
        'license_number',
        'licence_number',
        'permitNumber',
        'permit_number',
        'driverLicenseNumber',
      ]),
      nationalId,
    );
    final licenseNumber =
        mappedLicenseNumber ??
        _licenseNumber(
          visible.stringAny(const [
            'licenseNumber',
            'licenceNumber',
            'license_number',
            'licence_number',
            'permitNumber',
            'permit_number',
            'driverLicenseNumber',
            'numeroPermis',
            'numero_permis',
            '5',
          ]),
          nationalId,
        );
    return DriverLicenseData(
      fullName: composeDriverDisplayName(
        firstName: firstName,
        lastName: lastName,
        fullName: cleanedFullName,
        birthPlace: birthPlace,
      ),
      firstName: firstName,
      lastName: lastName,
      dateOfBirth: fields.string('dateOfBirth'),
      birthPlace: birthPlace,
      licenseNumber: licenseNumber,
      nationalId: nationalId,
      issueDate: fields.string('issueDate'),
      issuingCountry: fields.string('issuingCountry'),
      issuingAuthority: fields.string('issuingAuthority'),
      expiryDate: fields.string('expiryDate'),
      address: fields.string('address'),
      category: fields.string('category'),
      confidence: result.confidence,
      uncertainFields: result.uncertainFields,
    );
  }

  Future<VehicleDocumentData> extractVehicleRegistration(
    File image, {
    String? externalDemoConsent,
  }) async {
    final result = await _extract(
      image,
      'vehicle_registration',
      externalDemoConsent,
    );
    final fields = result.fields;
    return VehicleDocumentData(
      ownerName: fields.string('ownerName'),
      plateNumber: fields.string('plateNumber'),
      vin: fields.string('vin'),
      registrationNumber: fields.string('registrationNumber'),
      brand: fields.string('brand'),
      model: fields.string('model'),
      manufacturerType: fields.string('vehicleType'),
      registrationDate: fields.string('registrationDate'),
      confidence: result.confidence,
      uncertainFields: result.uncertainFields,
    );
  }

  Future<_DocumentAiResult> _extract(
    File image,
    String expectedType,
    String? externalDemoConsent,
  ) async {
    if (localVisionOnly &&
        (!LocalBackendConfig.enabled || !LocalBackendConfig.aiEnabled)) {
      throw const DocumentAiException('LOCAL_VISION_NOT_ENABLED');
    }
    final url = await ApiConfig.ocrExtractUrl;
    try {
      final response = await _dio.post<dynamic>(
        url,
        data: FormData.fromMap({
          'document_type': expectedType,
          if (localVisionOnly)
            'local_vision_only': '1'
          else
            'external_demo_consent': ?externalDemoConsent,
          'image': await MultipartFile.fromFile(
            image.path,
            filename: image.uri.pathSegments.last,
          ),
        }),
        options: Options(
          headers: const {'Accept': 'application/json'},
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      final data = response.data;
      if (data is! Map || data['success'] != true || data['fields'] is! Map) {
        throw const DocumentAiException('INVALID_RESPONSE');
      }
      if (localVisionOnly && data['engine'] != 'qwen3-vl-local-pilot') {
        throw const DocumentAiException('LOCAL_VISION_REQUIRED');
      }
      final detected = data['document_type']?.toString();
      if (detected != expectedType) {
        throw const DocumentAiException('DOCUMENT_TYPE_MISMATCH');
      }
      return _DocumentAiResult(
        data: Map<String, dynamic>.from(data),
        fields: Map<String, dynamic>.from(data['fields'] as Map),
        rawVisibleFields: data['raw_visible_fields'] is Map
            ? Map<String, dynamic>.from(data['raw_visible_fields'] as Map)
            : const {},
        confidence: localVisionOnly ? 0 : _confidence(data['confidence']),
        uncertainFields: {
          if (data['warnings'] case final List warnings)
            for (final warning in warnings.whereType<String>())
              if (warning.startsWith('invalid_date:') ||
                  warning.startsWith('missing_required:') ||
                  warning.startsWith('unverified_identifier:'))
                warning.split(':').last
              else if (warning == 'malformed_vin')
                'vin'
              else if (warning == 'license_number_confused_with_national_id')
                'licenseNumber',
        },
      );
    } on DocumentAiException {
      rethrow;
    } on DioException catch (error) {
      final body = error.response?.data;
      final code = body is Map ? body['code']?.toString() : null;
      if (code != null && code.isNotEmpty) throw DocumentAiException(code);
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        throw const DocumentAiException('TIMEOUT');
      }
      throw const DocumentAiException('CONNECTION_ERROR');
    } catch (_) {
      throw const DocumentAiException('INVALID_RESPONSE');
    }
  }

  static double _confidence(dynamic value) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '') ?? 0;
    return parsed.clamp(0, 1).toDouble();
  }

  static String? _nationalId(String? value) {
    if (value == null) return null;
    final normalized = normalizeCinPrefill(value);
    return normalized.isEmpty ? null : normalized;
  }

  static String? _licenseNumber(String? value, String? nationalId) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final compact = value.replaceAll(RegExp(r'\D'), '');
    if (nationalId != null && compact == nationalId) return null;
    return trimmed;
  }
}

class _DocumentAiResult {
  const _DocumentAiResult({
    required this.data,
    required this.fields,
    required this.rawVisibleFields,
    required this.confidence,
    required this.uncertainFields,
  });
  final Map<String, dynamic> data;
  final Map<String, dynamic> fields;
  final Map<String, dynamic> rawVisibleFields;
  final double confidence;
  final Set<String> uncertainFields;
}

extension on Map<String, dynamic> {
  String? string(String key) {
    final value = this[key]?.toString().trim();
    return value == null || value.isEmpty || value.toLowerCase() == 'null'
        ? null
        : value;
  }

  String? stringAny(List<String> keys) {
    for (final key in keys) {
      final value = string(key);
      if (value != null) return value;
    }
    return null;
  }
}
