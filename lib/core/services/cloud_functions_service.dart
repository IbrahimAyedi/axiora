import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

/// A user-safe error returned by a trusted Cloud Functions operation.
class CloudFunctionsServiceException implements Exception {
  const CloudFunctionsServiceException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Centralized client boundary for trusted Part 5 backend operations.
class CloudFunctionsService {
  CloudFunctionsService._();

  static final CloudFunctionsService instance = CloudFunctionsService._();

  FirebaseFunctions get _functions => FirebaseFunctions.instance;

  Future<Map<String, dynamic>> _invoke(
    String functionName,
    Map<String, dynamic> data,
  ) async {
    try {
      final result = await _functions
          .httpsCallable(functionName)
          .call<dynamic>(data);
      final value = result.data;
      if (value is Map) return Map<String, dynamic>.from(value);
      throw const CloudFunctionsServiceException(
        'invalid-response',
        'Réponse serveur invalide. Veuillez réessayer.',
      );
    } on FirebaseFunctionsException catch (error) {
      // Keep backend details in debug logs only. UI callers receive a stable,
      // localized message and never render raw internal exception text.
      debugPrint(
        '[CloudFunctions] $functionName failed with code ${error.code}',
      );
      throw CloudFunctionsServiceException(
        error.code,
        _messageForCode(error.code),
      );
    } on CloudFunctionsServiceException {
      rethrow;
    } catch (error) {
      debugPrint(
        '[CloudFunctions] $functionName transport failure: '
        '${error.runtimeType}',
      );
      throw const CloudFunctionsServiceException(
        'unavailable',
        'Service temporairement indisponible. Veuillez réessayer.',
      );
    }
  }

  String _messageForCode(String code) {
    return switch (code) {
      'already-exists' => "Ce numéro d'assurance est déjà enregistré.",
      'invalid-argument' => 'Les données envoyées sont invalides.',
      'failed-precondition' =>
        "L'opération n'est plus valide. Actualisez les données puis réessayez.",
      'unauthenticated' => 'Votre session a expiré. Reconnectez-vous.',
      'permission-denied' =>
        "Vous n'êtes pas autorisé à effectuer cette action.",
      'not-found' => "L'élément demandé est introuvable.",
      'aborted' =>
        "L'opération a été modifiée simultanément. Actualisez puis réessayez.",
      _ => 'Une erreur serveur est survenue. Veuillez réessayer.',
    };
  }

  Future<Map<String, dynamic>> registerUser({
    required String firstName,
    required String lastName,
    required String phone,
    required String insuranceNumber,
  }) {
    return _invoke('registerUser', {
      'firstName': firstName,
      'lastName': lastName,
      'phone': phone,
      'insuranceNumber': insuranceNumber,
    });
  }

  Future<Map<String, dynamic>> adminDecision({
    required String constatId,
    required String decision,
    String? comment,
  }) {
    return _invoke('adminDecision', {
      'constatId': constatId,
      'decision': decision,
      if (comment != null && comment.isNotEmpty) 'comment': comment,
    });
  }

  Future<Map<String, dynamic>> approveInsuranceChange({
    required String requestId,
    String? adminComment,
  }) {
    return _invoke('approveInsuranceChange', {
      'requestId': requestId,
      if (adminComment != null && adminComment.isNotEmpty)
        'adminComment': adminComment,
    });
  }

  Future<Map<String, dynamic>> rejectInsuranceChange({
    required String requestId,
    required String adminComment,
  }) {
    return _invoke('rejectInsuranceChange', {
      'requestId': requestId,
      'adminComment': adminComment,
    });
  }

  /// Explicit debug-only binding for local development; production is never
  /// hard-coded to localhost.
  void useEmulator(String host, int port) {
    if (kDebugMode) {
      _functions.useFunctionsEmulator(host, port);
      debugPrint('[CloudFunctions] Using emulator at $host:$port');
    }
  }
}
