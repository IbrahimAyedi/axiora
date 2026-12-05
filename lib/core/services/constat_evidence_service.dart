import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/document_scan.dart';
import '../models/photo_evidence.dart';
import 'local_backend.dart';

final constatEvidenceServiceProvider = Provider<ConstatEvidenceService>(
  (ref) => ConstatEvidenceService(localBackend: ref.read(localBackendProvider)),
);

typedef EvidenceCallable =
    Future<Map<String, dynamic>> Function(
      String name,
      Map<String, dynamic> data,
    );

class ConstatEvidenceService {
  ConstatEvidenceService({EvidenceCallable? invoke, LocalBackend? localBackend})
    : _invoke = invoke ?? _call,
      _localBackend = localBackend;
  final EvidenceCallable _invoke;
  final LocalBackend? _localBackend;

  static Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> data,
  ) async {
    final result = await FirebaseFunctions.instance
        .httpsCallable(
          name,
          options: HttpsCallableOptions(timeout: const Duration(seconds: 120)),
        )
        .call<dynamic>(data);
    if (result.data is! Map) {
      throw const FormatException('Invalid evidence response');
    }
    return Map<String, dynamic>.from(result.data as Map);
  }

  Future<DocumentScan> upload({
    required String constatId,
    required DocumentScan scan,
    String? correctionRequestId,
    int position = 0,
  }) async {
    final local = scan.localFilePath;
    if (local == null || local.isEmpty) {
      throw const FileSystemException('Original image unavailable');
    }
    final file = File(local);
    final length = await file.length();
    if (length <= 0 || length > 8 * 1024 * 1024) {
      throw const FormatException('Unsupported evidence size');
    }
    if (LocalBackendConfig.enabled) {
      final bytes = await file.readAsBytes();
      final contentType = _contentType(bytes);
      if (contentType == null) {
        throw const FormatException('Unsupported evidence type');
      }
      final result =
          await (_localBackend ??
                  (throw StateError('Local backend unavailable')))
              .uploadEvidence(
                constatId: constatId,
                scanId: scan.id,
                scanType: scan.scanType.value,
                purpose: scan.scanType == DocumentScanType.vehiclePhoto
                    ? 'photo'
                    : 'supporting_document',
                position: position,
                correctionRequestId: correctionRequestId,
                contentType: contentType,
                base64: base64Encode(bytes),
              );
      final evidence = PhotoEvidence.fromJson(
        result['evidence'],
        ownerUid: scan.userId,
        scanId: scan.id,
      );
      if (evidence == null || evidence.constatId != constatId) {
        throw const FormatException('Invalid evidence identity');
      }
      return scan.copyWith(
        evidence: evidence,
        uploadStatus: DocumentUploadStatus.uploaded,
        fileUrl: null,
        thumbnailUrl: null,
        cloudinaryPublicId: null,
        updatedAt: DateTime.now(),
      );
    }
    final result = await _invoke('uploadConstatEvidence', {
      'constatId': constatId,
      'scanId': scan.id,
      'correctionRequestId': ?correctionRequestId,
      'source': scan.source,
      'label': scan.extractedData?['label'],
      'extractedData': scan.extractedData,
      'base64': base64Encode(await file.readAsBytes()),
    });
    final uploaded = DocumentScan.fromJson(result);
    if (uploaded.id != scan.id ||
        uploaded.userId != scan.userId ||
        uploaded.evidence?.constatId != constatId) {
      throw const FormatException('Invalid evidence identity');
    }
    return scan.copyWith(
      evidence: uploaded.evidence,
      uploadStatus: DocumentUploadStatus.uploaded,
      fileUrl: null,
      thumbnailUrl: null,
      cloudinaryPublicId: null,
      updatedAt: DateTime.now(),
    );
  }

  Future<Uint8List> read(DocumentScan scan) async {
    final evidence = scan.evidence;
    if (evidence == null) {
      throw const FormatException('Durable original unavailable');
    }
    if (LocalBackendConfig.enabled) {
      final response =
          await (_localBackend ??
                  (throw StateError('Local backend unavailable')))
              .readEvidence(constatId: evidence.constatId, scanId: scan.id, ownerUid: scan.userId);
      final bytes = Uint8List.fromList(response.data ?? const []);
      if (bytes.length != evidence.byteLength) {
        throw const FormatException('Invalid evidence length');
      }
      return bytes;
    }
    final result = await _invoke('readConstatEvidence', {
      'ownerUid': scan.userId,
      'constatId': evidence.constatId,
      'scanId': scan.id,
    });
    final encoded = result['base64'];
    if (encoded is! String ||
        encoded.length > 11184812 ||
        result['contentType'] != evidence.contentType) {
      throw const FormatException('Invalid evidence response');
    }
    final bytes = base64Decode(encoded);
    if (bytes.length != evidence.byteLength) {
      throw const FormatException('Invalid evidence length');
    }
    return bytes;
  }

  String? _contentType(List<int> bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        List.generate(8, (index) => bytes[index]).toString() ==
            const [137, 80, 78, 71, 13, 10, 26, 10].toString()) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
      return 'image/webp';
    }
    return null;
  }
}
