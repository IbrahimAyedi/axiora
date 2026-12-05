import 'model_utils.dart';
import 'photo_evidence.dart';
// type mte3 document eli user scanneh

enum DocumentScanType {
  insurance,
  carteGrise,
  driverLicense,
  vehiclePhoto,
  other;
  // n7awlou enum l string bech yetkhazen fi Firestore

  String get value => switch (this) {
    DocumentScanType.insurance => 'insurance',
    DocumentScanType.carteGrise => 'carte_grise',
    DocumentScanType.driverLicense => 'driver_license',
    DocumentScanType.vehiclePhoto => 'vehicle_photo',
    DocumentScanType.other => 'other',
  };
  // n7awlou string jeya mel Firestore l enum
  static DocumentScanType fromValue(String? value) {
    return DocumentScanType.values.firstWhere(
      (type) => type.value == value,
      orElse: () => DocumentScanType.other,
    );
  }
}

// status mte3 scan: pending, processing, completed wala failed
enum DocumentScanStatus {
  pending,
  processing,
  completed,
  failed;

  String get value => name;

  static DocumentScanStatus fromValue(String? value) {
    return DocumentScanStatus.values.firstWhere(
      (status) => status.value == value,
      orElse: () => DocumentScanStatus.pending,
    );
  }
}

// Upload synchronization is intentionally separate from OCR processing.
enum DocumentUploadStatus {
  local,
  uploading,
  uploaded,
  failed;

  String get value => name;

  static DocumentUploadStatus fromValue(
    Object? value, {
    required String? fileUrl,
  }) {
    if (value is String) {
      for (final status in DocumentUploadStatus.values) {
        if (status.value == value) return status;
      }
    }
    return fileUrl != null && fileUrl.trim().isNotEmpty
        ? DocumentUploadStatus.uploaded
        : DocumentUploadStatus.local;
  }
}

enum ProfileType {
  insurance,
  vehicle,
  driver;

  String get value => name;
  // n7awlou string l ProfileType, w ken null nraj3ou null
  static ProfileType? fromNullableValue(String? value) {
    if (value == null || value.isEmpty) return null;

    return ProfileType.values.firstWhere(
      (type) => type.value == value,
      orElse: () => ProfileType.insurance,
    );
  }
}

// model ymathel scan document wala image fi app
class DocumentScan {
  const DocumentScan({
    required this.id,
    required this.userId,
    required this.scanType,
    required this.status,
    this.uploadStatus = DocumentUploadStatus.local,
    required this.source,
    required this.createdAt,
    required this.updatedAt,
    this.fileUrl,
    this.localFilePath,
    this.thumbnailUrl,
    this.cloudinaryPublicId,
    this.evidence,
    this.ocrRawText,
    this.extractedData,
    this.confidenceScore,
    this.qualityScore,
    this.ocrWarnings = const [],
    this.fieldConfidence = const {},
    this.ocrEngine,
    this.processingMs,
    this.relatedProfileId,
    this.relatedProfileType,
    this.notes,
    this.errorMessage,
    this.processedAt,
  });
  // basic scan info
  final String id;
  final String userId;
  final DocumentScanType scanType;
  final DocumentScanStatus status;
  final DocumentUploadStatus uploadStatus;
  final String source;
  // file/image paths
  final String? fileUrl;
  final String? localFilePath;
  final String? thumbnailUrl;
  final String? cloudinaryPublicId;
  final PhotoEvidence? evidence;
  // OCR result w data extracted
  final String? ocrRawText;
  final Map<String, dynamic>? extractedData;
  // confidence w quality scores
  final double? confidenceScore;
  final double? qualityScore;
  final List<String> ocrWarnings;
  final Map<String, double> fieldConfidence;
  final String? ocrEngine;
  final int? processingMs;
  // profile linked b scan, exemple driver/vehicle/insurance
  final String? relatedProfileId;
  final ProfileType? relatedProfileType;
  final String? notes;
  final String? errorMessage;
  final DateTime? processedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  DocumentScan copyWith({
    String? id,
    String? userId,
    DocumentScanType? scanType,
    DocumentScanStatus? status,
    DocumentUploadStatus? uploadStatus,
    String? source,
    Object? fileUrl = unset,
    Object? localFilePath = unset,
    Object? thumbnailUrl = unset,
    Object? cloudinaryPublicId = unset,
    Object? evidence = unset,
    Object? ocrRawText = unset,
    Object? extractedData = unset,
    Object? confidenceScore = unset,
    Object? qualityScore = unset,
    List<String>? ocrWarnings,
    Map<String, double>? fieldConfidence,
    Object? ocrEngine = unset,
    Object? processingMs = unset,
    Object? relatedProfileId = unset,
    Object? relatedProfileType = unset,
    Object? notes = unset,
    Object? errorMessage = unset,
    Object? processedAt = unset,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return DocumentScan(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      scanType: scanType ?? this.scanType,
      status: status ?? this.status,
      uploadStatus: uploadStatus ?? this.uploadStatus,
      source: source ?? this.source,
      fileUrl: identical(fileUrl, unset) ? this.fileUrl : fileUrl as String?,
      localFilePath: identical(localFilePath, unset)
          ? this.localFilePath
          : localFilePath as String?,
      thumbnailUrl: identical(thumbnailUrl, unset)
          ? this.thumbnailUrl
          : thumbnailUrl as String?,
      cloudinaryPublicId: identical(cloudinaryPublicId, unset)
          ? this.cloudinaryPublicId
          : cloudinaryPublicId as String?,
      evidence: identical(evidence, unset) ? this.evidence : evidence as PhotoEvidence?,
      ocrRawText: identical(ocrRawText, unset)
          ? this.ocrRawText
          : ocrRawText as String?,
      extractedData: identical(extractedData, unset)
          ? this.extractedData
          : mapCopy(extractedData as Map<String, dynamic>?),
      confidenceScore: identical(confidenceScore, unset)
          ? this.confidenceScore
          : confidenceScore as double?,
      qualityScore: identical(qualityScore, unset)
          ? this.qualityScore
          : qualityScore as double?,
      ocrWarnings: ocrWarnings ?? this.ocrWarnings,
      fieldConfidence: fieldConfidence ?? this.fieldConfidence,
      ocrEngine: identical(ocrEngine, unset)
          ? this.ocrEngine
          : ocrEngine as String?,
      processingMs: identical(processingMs, unset)
          ? this.processingMs
          : processingMs as int?,
      relatedProfileId: identical(relatedProfileId, unset)
          ? this.relatedProfileId
          : relatedProfileId as String?,
      relatedProfileType: identical(relatedProfileType, unset)
          ? this.relatedProfileType
          : relatedProfileType as ProfileType?,
      notes: identical(notes, unset) ? this.notes : notes as String?,
      errorMessage: identical(errorMessage, unset)
          ? this.errorMessage
          : errorMessage as String?,
      processedAt: identical(processedAt, unset)
          ? this.processedAt
          : processedAt as DateTime?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  // fromJson t7awel data jeya mel Firestore l DocumentScan
  static DocumentScan? tryFromJson(Object? value) {
    if (value is! Map) return null;
    try {
      return DocumentScan.fromJson(Map<String, dynamic>.from(value));
    } catch (_) {
      return null;
    }
  }

  factory DocumentScan.fromJson(Map<String, dynamic> json) {
    return DocumentScan(
      id: json['id'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      scanType: DocumentScanType.fromValue(json['scanType'] as String?),
      status: DocumentScanStatus.fromValue(json['status'] as String?),
      uploadStatus: DocumentUploadStatus.fromValue(
        json['uploadStatus'],
        fileUrl: json['fileUrl'] as String?,
      ),
      source: json['source'] as String? ?? 'camera',
      fileUrl: json['fileUrl'] as String?,
      localFilePath: json['localFilePath'] as String?,
      thumbnailUrl: json['thumbnailUrl'] as String?,
      cloudinaryPublicId: json['cloudinaryPublicId'] as String?,
      evidence: PhotoEvidence.fromJson(json['evidence'], ownerUid: json['userId'] as String? ?? '', scanId: json['id'] as String? ?? ''),
      ocrRawText: json['ocrRawText'] as String?,
      extractedData: mapCopy(mapFromJson(json['extractedData'])),
      confidenceScore: doubleFromJson(json['confidenceScore']),
      qualityScore: doubleFromJson(json['qualityScore']),
      ocrWarnings: stringListFromJson(json['ocrWarnings']),
      fieldConfidence: _fieldConfidenceFromJson(json['fieldConfidence']),
      ocrEngine: json['ocrEngine'] as String?,
      processingMs: json['processingMs'] as int?,
      relatedProfileId: json['relatedProfileId'] as String?,
      relatedProfileType: ProfileType.fromNullableValue(
        json['relatedProfileType'] as String?,
      ),
      notes: json['notes'] as String?,
      errorMessage: json['errorMessage'] as String?,
      processedAt: dateTimeFromJson(json['processedAt']),
      createdAt: dateTimeFromJson(json['createdAt']) ?? DateTime.now(),
      updatedAt: dateTimeFromJson(json['updatedAt']) ?? DateTime.now(),
    );
  }
  // toJson t7awel DocumentScan l Map bech yetkhazen fi Firestore
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'scanType': scanType.value,
      'status': status.value,
      'uploadStatus': uploadStatus.value,
      'source': source,
      'fileUrl': fileUrl,
      'localFilePath': localFilePath,
      'thumbnailUrl': thumbnailUrl,
      'cloudinaryPublicId': cloudinaryPublicId,
      if (evidence != null) 'evidence': evidence!.toJson(),
      'ocrRawText': ocrRawText,
      'extractedData': extractedData,
      'confidenceScore': confidenceScore,
      'qualityScore': qualityScore,
      'ocrWarnings': ocrWarnings,
      'fieldConfidence': fieldConfidence,
      'ocrEngine': ocrEngine,
      'processingMs': processingMs,
      'relatedProfileId': relatedProfileId,
      'relatedProfileType': relatedProfileType?.value,
      'notes': notes,
      'errorMessage': errorMessage,
      'processedAt': processedAt?.toIso8601String(),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  static Map<String, double> _fieldConfidenceFromJson(dynamic value) {
    final map = mapFromJson(value);
    if (map == null) return const {};
    final result = <String, double>{};
    for (final entry in map.entries) {
      final parsed = doubleFromJson(entry.value);
      if (parsed != null) result[entry.key] = parsed;
    }
    return Map<String, double>.unmodifiable(result);
  }
}
