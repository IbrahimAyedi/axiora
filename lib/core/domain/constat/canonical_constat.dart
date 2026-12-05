import 'package:flutter/foundation.dart';
import 'canonical_business_status.dart';
import 'scan_reference.dart';

@immutable
class CanonicalConstat {
  const CanonicalConstat({
    required this.id,
    required this.partyAUid,
    this.partyBUid,
    required this.participantUids,
    required this.businessStatus,
    this.accidentDateTime,
    this.accidentLocation,
    this.accidentLatitude,
    this.accidentLongitude,
    this.accidentDescription,
    this.notes,
    this.extractedEntities,
    this.driverSnapshot,
    this.vehicleSnapshot,
    this.insuranceSnapshot,
    this.partyBDriverSnapshot,
    this.partyBVehicleSnapshot,
    this.partyBInsuranceSnapshot,
    this.partyBTargetInsuranceSnapshot,
    this.photoReferences = const [],
    this.supportingDocumentReferences = const [],
    this.partyAConfirmedAt,
    this.partyBConfirmedAt,
    this.createdAt,
    this.updatedAt,
    this.submittedAt,
    this.adminReviewStatus,
    this.adminReviewComment,
    this.adminReviewedAt,
    this.adminReviewedByUid,
    this.schemaVersion = 1,
  });

  final String id;
  final String partyAUid;
  final String? partyBUid;
  final List<String> participantUids;
  final CanonicalBusinessStatus businessStatus;

  // Shared payload
  final DateTime? accidentDateTime;
  final String? accidentLocation;
  final double? accidentLatitude;
  final double? accidentLongitude;
  final String? accidentDescription;
  final String? notes;
  final List<Map<String, dynamic>>? extractedEntities;

  // Party A payload
  final Map<String, dynamic>? driverSnapshot;
  final Map<String, dynamic>? vehicleSnapshot;
  final Map<String, dynamic>? insuranceSnapshot;

  // Party B payload
  final Map<String, dynamic>? partyBDriverSnapshot;
  final Map<String, dynamic>? partyBVehicleSnapshot;
  final Map<String, dynamic>? partyBInsuranceSnapshot;
  final Map<String, dynamic>? partyBTargetInsuranceSnapshot; // Entered by A

  // References
  final List<ScanReference> photoReferences;
  final List<ScanReference> supportingDocumentReferences;

  // Lifecycle
  final DateTime? partyAConfirmedAt;
  final DateTime? partyBConfirmedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? submittedAt;

  // Admin metadata
  final String? adminReviewStatus;
  final String? adminReviewComment;
  final DateTime? adminReviewedAt;
  final String? adminReviewedByUid;

  final int schemaVersion;

  CanonicalConstat copyWith({
    String? id,
    String? partyAUid,
    Object? partyBUid = _unset,
    List<String>? participantUids,
    CanonicalBusinessStatus? businessStatus,
    Object? accidentDateTime = _unset,
    Object? accidentLocation = _unset,
    Object? accidentLatitude = _unset,
    Object? accidentLongitude = _unset,
    Object? accidentDescription = _unset,
    Object? notes = _unset,
    Object? extractedEntities = _unset,
    Object? driverSnapshot = _unset,
    Object? vehicleSnapshot = _unset,
    Object? insuranceSnapshot = _unset,
    Object? partyBDriverSnapshot = _unset,
    Object? partyBVehicleSnapshot = _unset,
    Object? partyBInsuranceSnapshot = _unset,
    Object? partyBTargetInsuranceSnapshot = _unset,
    List<ScanReference>? photoReferences,
    List<ScanReference>? supportingDocumentReferences,
    Object? partyAConfirmedAt = _unset,
    Object? partyBConfirmedAt = _unset,
    DateTime? createdAt,
    DateTime? updatedAt,
    Object? submittedAt = _unset,
    Object? adminReviewStatus = _unset,
    Object? adminReviewComment = _unset,
    Object? adminReviewedAt = _unset,
    Object? adminReviewedByUid = _unset,
    int? schemaVersion,
  }) {
    return CanonicalConstat(
      id: id ?? this.id,
      partyAUid: partyAUid ?? this.partyAUid,
      partyBUid: identical(partyBUid, _unset)
          ? this.partyBUid
          : partyBUid as String?,
      participantUids:
          participantUids ?? List.unmodifiable(this.participantUids),
      businessStatus: businessStatus ?? this.businessStatus,
      accidentDateTime: identical(accidentDateTime, _unset)
          ? this.accidentDateTime
          : accidentDateTime as DateTime?,
      accidentLocation: identical(accidentLocation, _unset)
          ? this.accidentLocation
          : accidentLocation as String?,
      accidentLatitude: identical(accidentLatitude, _unset)
          ? this.accidentLatitude
          : accidentLatitude as double?,
      accidentLongitude: identical(accidentLongitude, _unset)
          ? this.accidentLongitude
          : accidentLongitude as double?,
      accidentDescription: identical(accidentDescription, _unset)
          ? this.accidentDescription
          : accidentDescription as String?,
      notes: identical(notes, _unset) ? this.notes : notes as String?,
      extractedEntities: identical(extractedEntities, _unset)
          ? this.extractedEntities
          : (extractedEntities as List<Map<String, dynamic>>?)
                ?.map((e) => Map<String, dynamic>.from(e))
                .toList(),
      driverSnapshot: identical(driverSnapshot, _unset)
          ? this.driverSnapshot
          : _mapCopy(driverSnapshot as Map<String, dynamic>?),
      vehicleSnapshot: identical(vehicleSnapshot, _unset)
          ? this.vehicleSnapshot
          : _mapCopy(vehicleSnapshot as Map<String, dynamic>?),
      insuranceSnapshot: identical(insuranceSnapshot, _unset)
          ? this.insuranceSnapshot
          : _mapCopy(insuranceSnapshot as Map<String, dynamic>?),
      partyBDriverSnapshot: identical(partyBDriverSnapshot, _unset)
          ? this.partyBDriverSnapshot
          : _mapCopy(partyBDriverSnapshot as Map<String, dynamic>?),
      partyBVehicleSnapshot: identical(partyBVehicleSnapshot, _unset)
          ? this.partyBVehicleSnapshot
          : _mapCopy(partyBVehicleSnapshot as Map<String, dynamic>?),
      partyBInsuranceSnapshot: identical(partyBInsuranceSnapshot, _unset)
          ? this.partyBInsuranceSnapshot
          : _mapCopy(partyBInsuranceSnapshot as Map<String, dynamic>?),
      partyBTargetInsuranceSnapshot:
          identical(partyBTargetInsuranceSnapshot, _unset)
          ? this.partyBTargetInsuranceSnapshot
          : _mapCopy(partyBTargetInsuranceSnapshot as Map<String, dynamic>?),
      photoReferences:
          photoReferences ?? List.unmodifiable(this.photoReferences),
      supportingDocumentReferences:
          supportingDocumentReferences ??
          List.unmodifiable(this.supportingDocumentReferences),
      partyAConfirmedAt: identical(partyAConfirmedAt, _unset)
          ? this.partyAConfirmedAt
          : partyAConfirmedAt as DateTime?,
      partyBConfirmedAt: identical(partyBConfirmedAt, _unset)
          ? this.partyBConfirmedAt
          : partyBConfirmedAt as DateTime?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      submittedAt: identical(submittedAt, _unset)
          ? this.submittedAt
          : submittedAt as DateTime?,
      adminReviewStatus: identical(adminReviewStatus, _unset)
          ? this.adminReviewStatus
          : adminReviewStatus as String?,
      adminReviewComment: identical(adminReviewComment, _unset)
          ? this.adminReviewComment
          : adminReviewComment as String?,
      adminReviewedAt: identical(adminReviewedAt, _unset)
          ? this.adminReviewedAt
          : adminReviewedAt as DateTime?,
      adminReviewedByUid: identical(adminReviewedByUid, _unset)
          ? this.adminReviewedByUid
          : adminReviewedByUid as String?,
      schemaVersion: schemaVersion ?? this.schemaVersion,
    );
  }

  factory CanonicalConstat.fromJson(Map<String, dynamic> json) {
    return CanonicalConstat(
      id: json['id'] as String? ?? '',
      partyAUid: json['partyAUid'] as String? ?? '',
      partyBUid: json['partyBUid'] as String?,
      participantUids:
          (json['participantUids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      businessStatus: CanonicalBusinessStatus.fromValue(
        json['businessStatus'] as String?,
      ),
      accidentDateTime: _dateTimeFromJson(json['accidentDateTime']),
      accidentLocation: json['accidentLocation'] as String?,
      accidentLatitude: (json['accidentLatitude'] as num?)?.toDouble(),
      accidentLongitude: (json['accidentLongitude'] as num?)?.toDouble(),
      accidentDescription: json['accidentDescription'] as String?,
      notes: json['notes'] as String?,
      extractedEntities: (json['extractedEntities'] as List<dynamic>?)
          ?.map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      driverSnapshot: _mapCopy(_mapFromJson(json['driverSnapshot'])),
      vehicleSnapshot: _mapCopy(_mapFromJson(json['vehicleSnapshot'])),
      insuranceSnapshot: _mapCopy(_mapFromJson(json['insuranceSnapshot'])),
      partyBDriverSnapshot: _mapCopy(
        _mapFromJson(json['partyBDriverSnapshot']),
      ),
      partyBVehicleSnapshot: _mapCopy(
        _mapFromJson(json['partyBVehicleSnapshot']),
      ),
      partyBInsuranceSnapshot: _mapCopy(
        _mapFromJson(json['partyBInsuranceSnapshot']),
      ),
      partyBTargetInsuranceSnapshot: _mapCopy(
        _mapFromJson(json['partyBTargetInsuranceSnapshot']),
      ),
      photoReferences:
          (json['photoReferences'] as List<dynamic>?)
              ?.map(
                (e) =>
                    ScanReference.fromJson(Map<String, dynamic>.from(e as Map)),
              )
              .toList() ??
          [],
      supportingDocumentReferences:
          (json['supportingDocumentReferences'] as List<dynamic>?)
              ?.map(
                (e) =>
                    ScanReference.fromJson(Map<String, dynamic>.from(e as Map)),
              )
              .toList() ??
          [],
      partyAConfirmedAt: _dateTimeFromJson(json['partyAConfirmedAt']),
      partyBConfirmedAt: _dateTimeFromJson(json['partyBConfirmedAt']),
      createdAt: _dateTimeFromJson(json['createdAt']),
      updatedAt: _dateTimeFromJson(json['updatedAt']),
      submittedAt: _dateTimeFromJson(json['submittedAt']),
      adminReviewStatus: json['adminReviewStatus'] as String?,
      adminReviewComment: json['adminReviewComment'] as String?,
      adminReviewedAt: _dateTimeFromJson(json['adminReviewedAt']),
      adminReviewedByUid: json['adminReviewedByUid'] as String?,
      schemaVersion: json['schemaVersion'] as int? ?? 1,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'partyAUid': partyAUid,
      'partyBUid': partyBUid,
      'participantUids': participantUids,
      'businessStatus': businessStatus.value,
      'accidentDateTime': accidentDateTime?.toIso8601String(),
      'accidentLocation': accidentLocation,
      'accidentLatitude': accidentLatitude,
      'accidentLongitude': accidentLongitude,
      'accidentDescription': accidentDescription,
      'notes': notes,
      'extractedEntities': extractedEntities,
      'driverSnapshot': driverSnapshot,
      'vehicleSnapshot': vehicleSnapshot,
      'insuranceSnapshot': insuranceSnapshot,
      'partyBDriverSnapshot': partyBDriverSnapshot,
      'partyBVehicleSnapshot': partyBVehicleSnapshot,
      'partyBInsuranceSnapshot': partyBInsuranceSnapshot,
      'partyBTargetInsuranceSnapshot': partyBTargetInsuranceSnapshot,
      'photoReferences': photoReferences.map((e) => e.toJson()).toList(),
      'supportingDocumentReferences': supportingDocumentReferences
          .map((e) => e.toJson())
          .toList(),
      'partyAConfirmedAt': partyAConfirmedAt?.toIso8601String(),
      'partyBConfirmedAt': partyBConfirmedAt?.toIso8601String(),
      'createdAt': createdAt?.toIso8601String(),
      'updatedAt': updatedAt?.toIso8601String(),
      'submittedAt': submittedAt?.toIso8601String(),
      'adminReviewStatus': adminReviewStatus,
      'adminReviewComment': adminReviewComment,
      'adminReviewedAt': adminReviewedAt?.toIso8601String(),
      'adminReviewedByUid': adminReviewedByUid,
      'schemaVersion': schemaVersion,
    };
  }
}

const Object _unset = Object();

Map<String, dynamic>? _mapCopy(Map<String, dynamic>? source) {
  if (source == null) return null;
  return Map<String, dynamic>.from(source);
}

Map<String, dynamic>? _mapFromJson(dynamic source) {
  if (source is Map) return Map<String, dynamic>.from(source);
  return null;
}

DateTime? _dateTimeFromJson(dynamic source) {
  if (source == null) return null;
  if (source is String) return DateTime.tryParse(source);
  return null;
}
