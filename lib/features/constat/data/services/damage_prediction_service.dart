import '../../../../core/network/local_ai_client.dart';
import '../../../../core/services/local_backend.dart';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_constants.dart';
import '../../../../app/config/api_config.dart';
import '../../../../app/config/env_config.dart';
import '../../../../core/network/ai_dio_factory.dart';
import '../../../../core/network/authenticated_image_cache.dart';
import '../models/damage_prediction.dart';
import '../models/vehicle_make_normalizer.dart';

// provider mte3 damage prediction service
// yوفر instance men DamagePredictionService
final damagePredictionServiceProvider = Provider<DamagePredictionService>((
  ref,
) {
  final backend = LocalBackendConfig.enabled
      ? ref.read(localBackendProvider)
      : null;
  return DamagePredictionService(
    backend == null ? AiDio.create() : createLocalAiClient(backend),
    backend: backend,
  );
});

// exception custom lel damage prediction
class DamagePredictionException implements Exception {
  const DamagePredictionException(this.message);

  // message mte3 error
  final String message;

  @override
  String toString() => message;
}

// service yconnecti app m3a damage detection API
class DamagePredictionService {
  const DamagePredictionService(this._dio, {LocalBackend? backend})
    : _backend = backend;

  // Dio client bech nبعثou HTTP request
  final Dio _dio;
  final LocalBackend? _backend;

  // teb3ath image lel API w trajja3 prediction result
  Future<DamagePrediction> predict(
    File imageFile, {
    String? vehicleMake,
    String? vehicleModel,
    String? vehicleYear,
    String? vehicleVin,
    String? region,
    String? constatId,
    String? scanId,
    String? label,
  }) async {
    // njibou API URL mel .env
    final linked = _backend != null && constatId != null && scanId != null;
    final baseline = linked ? _backend.journal('/constats/$constatId') : null;
    if (linked && baseline == null) {
      throw const DamagePredictionException(
        'La preuve doit être enregistrée avant l’analyse.',
      );
    }
    final endpointUrl = linked
        ? '${LocalBackendConfig.baseUrl}/ai/damage/constats/$constatId/evidence/$scanId'
        : await ApiConfig.damagePredictUrl;

    // n7awlou URL l Uri
    final endpoint = Uri.tryParse(endpointUrl);

    // nverifiw eli URL valid w absolute
    if (endpoint == null || !endpoint.hasScheme || endpoint.host.isEmpty) {
      throw const DamagePredictionException(
        'DAMAGE_PREDICT_URL doit être une URL absolue valide. Vérifiez le fichier .env.',
      );
    }

    // njibou confidence threshold mel .env
    final confidence = await EnvConfig.damagePredictionConfidence();

    // n7adhrou multipart form data fih image + conf + optional vehicle fields
    final vin = vehicleVin?.trim().toUpperCase() ?? '';
    final vinPrefix = RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(vin)
        ? '${vin.substring(0, 8)}*${vin.substring(9, 11)}'
        : null;

    final settings = {
      'vin_prefix': ?vinPrefix,
      'conf': confidence.toString(),
      if (vehicleMake != null && vehicleMake.isNotEmpty)
        'make': normalizeVehicleMake(vehicleMake),
      if (vehicleModel != null && vehicleModel.isNotEmpty)
        'model': vehicleModel,
      if (vehicleYear != null && vehicleYear.isNotEmpty) 'year': vehicleYear,
      if (region != null && region.isNotEmpty) 'region': region,
    };
    final requestData = linked
        ? {...settings, 'label': ?label}
        : FormData.fromMap({
            ...settings,
            'include_base64': 'false',
            'images': await MultipartFile.fromFile(
              imageFile.path,
              filename: _fileName(imageFile.path),
            ),
          });

    try {
      // nبعثou POST request lel damage API
      final response = await _dio.postUri<Object?>(
        endpoint,
        data: requestData,
        options: Options(
          contentType: linked ? 'application/json' : 'multipart/form-data',
          responseType: ResponseType.json,

          // timeout mte3 upload
          sendTimeout: const Duration(
            seconds: AppConstants.receiveTimeoutInSeconds,
          ),

          // timeout mte3 response
          receiveTimeout: const Duration(
            seconds: AppConstants.receiveTimeoutInSeconds,
          ),
        ),
      );

      // ncheckiw HTTP status code
      final statusCode = response.statusCode ?? 0;
      if (statusCode < 200 || statusCode >= 300) {
        throw DamagePredictionException(
          'Le backend IA a retourné HTTP $statusCode.',
        );
      }

      // ndecodew response w n7awlouha l DamagePrediction model
      final data = _decodeResponse(response.data);
      if (linked) {
        await _backend.confirmPersistedDamage(
          constatId: constatId,
          scanId: scanId,
          baseline: baseline!,
          prediction: data,
        );
      }
      final prediction = DamagePrediction.fromJson(data, endpoint: endpoint);
      await _prefetchAnnotatedImage(prediction.annotatedImageUrl);
      return prediction;
    } on DioException catch (error) {
      // errors mte3 Dio n7awlouhom l message understandable
      throw DamagePredictionException(_dioErrorMessage(error));
    } on DamagePredictionException {
      rethrow;
    } catch (error) {
      throw DamagePredictionException(
        'Impossible d\'analyser la photo. $error',
      );
    }
  }

  Future<void> _prefetchAnnotatedImage(String? url) async {
    if (url == null || url.isEmpty) return;
    try {
      final response = await _dio.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = response.data;
      if (bytes != null && bytes.isNotEmpty) {
        AuthenticatedImageCache.put(url, bytes);
      }
    } on Exception {
      // Prediction data remains usable. AuthAwareImage performs the normal
      // protected fetch as a fallback if this immediate prefetch is transient.
    }
  }

  // tdecode response: Map wala JSON String
  Map<String, dynamic> _decodeResponse(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);

    // ken response string, nعملou jsonDecode
    if (data is String) {
      final decoded = jsonDecode(data);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }

    throw const DamagePredictionException(
      'Le backend IA a retourné une réponse dans un format inattendu.',
    );
  }

  // t7awel DioException l message واضح
  String _dioErrorMessage(DioException error) {
    final statusCode = error.response?.statusCode;

    // Stable security-code mapping first; never echo raw backend internals.
    if (statusCode == 401) {
      if (error.requestOptions.extra[AiAuthInterceptor.retriedExtraKey] ==
              true &&
          error.requestOptions.extra[AiAuthInterceptor
                  .terminalInvalidTokenExtraKey] !=
              true) {
        return 'Le serveur d’analyse a rejeté l’authentification après renouvellement. '
            'Vous restez connecté. Vérifiez la configuration du serveur.';
      }
      return 'Session expirée. Veuillez vous reconnecter.';
    }
    if (statusCode == 403) {
      return 'Accès refusé. Confirmez votre adresse e-mail puis réessayez.';
    }
    if (statusCode == 413) {
      return 'L\'image est trop volumineuse.';
    }
    if (statusCode == 415 || statusCode == 422) {
      final body = error.response?.data;
      if (body is Map && body['code'] == 'NO_IMAGE_DETAIL') {
        return 'La photo ne contient pas de détail exploitable. Reprenez une photo du véhicule.';
      }
      return 'Format d\'image non supporté ou endommagé.';
    }
    if (statusCode == 429) {
      return 'Trop de demandes. Réessayez dans un instant.';
    }
    if (statusCode == 503) {
      final body = error.response?.data;
      if (body is Map && body['code'] == 'AUTH_SERVICE_UNAVAILABLE') {
        return 'Le service d’authentification du serveur d’analyse est indisponible. '
            'Vous restez connecté. Vérifiez la configuration du serveur.';
      }
      return 'Le service d\'analyse est occupé. Réessayez plus tard.';
    }

    // ken fama HTTP status code, nرجعou message m3a details mel server
    if (statusCode != null) {
      final details = _extractServerMessage(error.response?.data);
      return details == null
          ? 'Le backend IA a retourné HTTP $statusCode.'
          : 'Le backend IA a retourné HTTP $statusCode : $details';
    }

    // messages حسب type mte3 Dio error
    return switch (error.type) {
      DioExceptionType.connectionTimeout =>
        'Délai de connexion dépassé. Vérifiez que le backend est accessible.',
      DioExceptionType.sendTimeout =>
        'L\'envoi de la photo a expiré. Réessayez avec une image plus petite.',
      DioExceptionType.receiveTimeout =>
        'Le backend IA met trop de temps à répondre. Réessayez dans un moment.',
      DioExceptionType.connectionError =>
        'Impossible de contacter le backend IA. Vérifiez l\'URL dans .env et que le serveur est démarré.',
      DioExceptionType.badCertificate =>
        'Certificat SSL du backend non reconnu.',
      DioExceptionType.cancel => 'Analyse annulée.',
      DioExceptionType.badResponse || DioExceptionType.unknown =>
        'Erreur lors de l\'analyse. ${error.message ?? 'Erreur inconnue'}',
    };
  }

  // tخرج message/error/detail mel server response
  String? _extractServerMessage(Object? data) {
    if (data is Map) {
      final message = data['message'] ?? data['error'] ?? data['detail'];
      return message?.toString();
    }
    if (data is String && data.trim().isNotEmpty) return data.trim();
    return null;
  }

  // tخرج file name men path
  String _fileName(String path) {
    return path.split(RegExp(r'[\\/]')).last;
  }
}
