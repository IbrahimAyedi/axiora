import '../network/local_ai_client.dart';
import 'local_backend.dart';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/api_config.dart';
import '../models/insurance_ocr_response.dart';
import '../network/ai_dio_factory.dart';

final insuranceOcrServiceProvider = Provider<InsuranceOcrService>((ref) {
  return InsuranceOcrService(
    dio: LocalBackendConfig.enabled
        ? createLocalAiClient(ref.read(localBackendProvider))
        : null,
  );
});

/// Signals that centralized auth recovery is already signing the user out.
/// Callers must not replace that flow with a feature-level generic error.
class TerminalAuthRecoveryException implements Exception {
  const TerminalAuthRecoveryException();
}

/// Only stable codes are shown by the scan screen; raw server errors stay hidden.
class InsuranceOcrFailure implements Exception {
  const InsuranceOcrFailure(this.code);
  final String code;

  @override
  String toString() => 'Insurance OCR failed: $code';
}

class InsuranceOcrService {
  final Dio _dio;

  InsuranceOcrService({Dio? dio}) : _dio = dio ?? AiDio.create();

  Future<InsuranceOcrResponse> extractInsurance(
    File image, {
    String? externalDemoConsent,
  }) async {
    final url = await ApiConfig.ocrExtractUrl;

    try {
      final fileName = image.path.split('/').last;

      final formData = FormData.fromMap({
        'document_type': 'insurance',
        'external_demo_consent': ?externalDemoConsent,
        'image': await MultipartFile.fromFile(image.path, filename: fileName),
      });

      final response = await _dio.post(
        url,
        data: formData,
        options: Options(
          headers: {'Accept': 'application/json'},
          // Local document recovery plus one optional vision check can take
          // longer than the shared AI client's two-minute receive timeout.
          receiveTimeout: const Duration(seconds: 180),
        ),
      );

      return InsuranceOcrResponse.fromJson(response.data);
    } on DioException catch (e) {
      if (e.requestOptions.extra[AiAuthInterceptor
              .terminalInvalidTokenExtraKey] ==
          true) {
        throw const TerminalAuthRecoveryException();
      }
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        return InsuranceOcrResponse(
          success: false,
          errorCode: 'TIMEOUT',
          error:
              'Connection timed out. Please check your network and try again.',
        );
      } else if (e.type == DioExceptionType.connectionError) {
        return InsuranceOcrResponse(
          success: false,
          errorCode: 'CONNECTION_ERROR',
          error: 'Could not connect to the configured OCR service.',
        );
      } else if (e.response != null) {
        final data = e.response?.data;
        final statusCode = e.response?.statusCode;
        // Stable security-code mapping; never surface raw backend internals.
        if (statusCode == 401) {
          final rejectedFreshToken =
              e.requestOptions.extra[AiAuthInterceptor.retriedExtraKey] == true;
          return InsuranceOcrResponse(
            success: false,
            errorCode: rejectedFreshToken
                ? 'OCR_AUTH_REJECTED'
                : 'AUTH_REQUIRED',
            error: rejectedFreshToken
                ? 'Le serveur OCR refuse la connexion. Votre session est conservée.'
                : 'Authentification requise pour le service OCR.',
          );
        }
        if (statusCode == 403) {
          return InsuranceOcrResponse(
            success: false,
            errorCode: 'ACCESS_DENIED',
            error:
                'Accès refusé. Confirmez votre adresse e-mail puis réessayez.',
          );
        }
        if (statusCode == 413) {
          return InsuranceOcrResponse(
            success: false,
            error: 'L\'image est trop volumineuse.',
          );
        }
        if (statusCode == 415 || statusCode == 422) {
          final code = data is Map ? data['code']?.toString() : null;
          return InsuranceOcrResponse(
            success: false,
            errorCode: code,
            error: 'Format d\'image non supporté ou endommagé.',
          );
        }
        if (statusCode == 429) {
          return InsuranceOcrResponse(
            success: false,
            errorCode: 'PROVIDER_RATE_LIMITED',
            error: 'Trop de demandes. Réessayez dans un instant.',
          );
        }
        if (statusCode == 503) {
          return InsuranceOcrResponse(
            success: false,
            errorCode: data is Map && data['code'] == 'AUTH_SERVICE_UNAVAILABLE'
                ? 'AUTH_SERVICE_UNAVAILABLE'
                : 'SERVICE_UNAVAILABLE',
            error: 'Le service d\'analyse est occupé. Réessayez plus tard.',
          );
        }
        if (data is Map<String, dynamic> && data['error'] != null) {
          return InsuranceOcrResponse(
            success: false,
            error: data['error'] as String,
          );
        }
        return InsuranceOcrResponse(
          success: false,
          error: 'Server returned an error: ${e.response?.statusCode}',
        );
      }
      return InsuranceOcrResponse(
        success: false,
        error: 'An unexpected network error occurred.',
      );
    } catch (_) {
      return InsuranceOcrResponse(
        success: false,
        error: 'Failed to process the insurance document.',
      );
    }
  }
}
