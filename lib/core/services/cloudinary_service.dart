import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/env_config.dart';

// provider mte3 Cloudinary service
final cloudinaryServiceProvider = Provider<CloudinaryService>((ref) {
  return CloudinaryService(Dio());
});

// exception custom lel upload Cloudinary
class CloudinaryUploadException implements Exception {
  const CloudinaryUploadException(this.message);

  final String message;

  @override
  String toString() => message;
}

// result mte3 upload: secure_url w public_id
class CloudinaryUploadResult {
  const CloudinaryUploadResult({
    required this.secureUrl,
    required this.publicId,
  });

  final String secureUrl;
  final String publicId;
}

// service yconnecti app m3a Cloudinary unsigned upload API
class CloudinaryService {
  const CloudinaryService(this._dio);

  final Dio _dio;

  // teb3ath file (image wala PDF) lel Cloudinary w trajja3 secure_url + public_id
  Future<CloudinaryUploadResult> uploadFile(
    File file, {
    required String folder,
  }) async {
    if (!await file.exists()) {
      throw const CloudinaryUploadException('Le fichier local est introuvable.');
    }

    final cloudName = await EnvConfig.cloudinaryCloudName();
    final uploadPreset = await EnvConfig.cloudinaryUploadPreset();

    final endpoint = Uri.parse(
      'https://api.cloudinary.com/v1_1/$cloudName/auto/upload',
    );

    final formData = FormData.fromMap({
      'file': await MultipartFile.fromFile(
        file.path,
        filename: _fileName(file.path),
      ),
      'upload_preset': uploadPreset,
      'folder': folder,
    });

    try {
      final response = await _dio.postUri<Object?>(
        endpoint,
        data: formData,
        options: Options(
          contentType: 'multipart/form-data',
          responseType: ResponseType.json,
        ),
      );

      final statusCode = response.statusCode ?? 0;
      if (statusCode < 200 || statusCode >= 300) {
        throw CloudinaryUploadException(
          'Cloudinary a retourné HTTP $statusCode.',
        );
      }

      final data = _decodeResponse(response.data);
      final secureUrl = data['secure_url'] as String?;
      final publicId = data['public_id'] as String?;

      if (secureUrl == null || publicId == null) {
        throw const CloudinaryUploadException(
          'Réponse Cloudinary invalide : secure_url ou public_id manquant.',
        );
      }

      return CloudinaryUploadResult(secureUrl: secureUrl, publicId: publicId);
    } on DioException catch (error) {
      throw CloudinaryUploadException(_dioErrorMessage(error));
    } on CloudinaryUploadException {
      rethrow;
    } catch (error) {
      throw CloudinaryUploadException(
        'Échec de l\'envoi des images. $error',
      );
    }
  }

  // tdecode response: Map wala JSON String
  Map<String, dynamic> _decodeResponse(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);

    throw const CloudinaryUploadException(
      'Cloudinary a retourné une réponse dans un format inattendu.',
    );
  }

  // t7awel DioException l message clair
  String _dioErrorMessage(DioException error) {
    final statusCode = error.response?.statusCode;

    if (statusCode != null) {
      final details = _extractServerMessage(error.response?.data);
      return details == null
          ? 'Cloudinary a retourné HTTP $statusCode.'
          : 'Cloudinary a retourné HTTP $statusCode : $details';
    }

    return switch (error.type) {
      DioExceptionType.connectionTimeout =>
        'Délai de connexion dépassé lors de l\'envoi vers Cloudinary.',
      DioExceptionType.sendTimeout =>
        'L\'envoi de l\'image a expiré. Réessayez avec une image plus petite.',
      DioExceptionType.receiveTimeout =>
        'Cloudinary met trop de temps à répondre. Réessayez dans un moment.',
      DioExceptionType.connectionError =>
        'Impossible de contacter Cloudinary. Vérifiez votre connexion internet.',
      DioExceptionType.badCertificate =>
        'Certificat SSL de Cloudinary non reconnu.',
      DioExceptionType.cancel => 'Envoi annulé.',
      DioExceptionType.badResponse ||
      DioExceptionType.unknown =>
        'Erreur lors de l\'envoi. ${error.message ?? 'Erreur inconnue'}',
    };
  }

  // tخرج message/error mel server response
  String? _extractServerMessage(Object? data) {
    if (data is Map) {
      final error = data['error'];
      if (error is Map) return error['message']?.toString();
      return data['message']?.toString();
    }
    return null;
  }

  // tخرج file name men path
  String _fileName(String path) {
    return path.split(RegExp(r'[\\/]')).last;
  }
}
