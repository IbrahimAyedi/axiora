import 'model_utils.dart';
import 'official_constat_form.dart';

// status mte3 constat: draft wala submitted
enum ConstatStatus {
  draft,
  submitted;

  // n7awlou enum l string bech yetkhazen fi Firestore
  String get value => name;
  // n7awlou string jeya mel Firestore l enum
  static ConstatStatus fromValue(String? value) {
    return ConstatStatus.values.firstWhere(
      (status) => status.value == value,
      orElse: () => ConstatStatus.draft,
    );
  }
}

class Constat {
  const Constat({
    required this.id,
    required this.userId,
    required this.referenceNumber,
    required this.status,
    required this.photoScanIds,
    required this.supportingDocumentScanIds,
    required this.isAutoFilled,
    required this.createdAt,
    required this.updatedAt,
    this.accidentDateTime,
    this.accidentLocation,
    this.accidentLatitude,
    this.accidentLongitude,
    this.accidentDescription,
    this.notes,
    this.extractedEntities,
    this.driverProfileId,
    this.vehicleProfileId,
    this.insuranceProfileId,
    this.driverSnapshot,
    this.vehicleSnapshot,
    this.insuranceSnapshot,
    this.submittedAt,
    this.approvalStatus = 'none',
    this.approvalRequestedToUid,
    this.approvalRequestedToInsuranceNumber,
    this.approvalRequestedAt,
    this.approvalRespondedAt,
    this.approvalResponse,
    this.partyBDriverSnapshot,
    this.partyBVehicleSnapshot,
    this.partyBInsuranceSnapshot,
    this.partyBCompletedAt,
    this.partyBCompletedByUid,
    this.partyAInsuranceSnapshot,
    this.partyBTargetInsuranceSnapshot,
    this.photoScansSnapshot,
    this.adminReviewStatus,
    this.adminReviewComment,
    this.adminReviewedAt,
    this.adminReviewedByUid,
    this.partyBConfirmedByUid,
    this.partyBConfirmedAt,
    this.partyBRejectedByUid,
    this.partyBRejectedAt,
    this.partyBRejectionReason,
    this.correctionReason,
    this.correctionRequestedByUid,
    this.correctionRequestedAt,
    this.correctionResolvedAt,
    this.partyAReconfirmedAt,
    this.partyBCorrectionRequests,
    this.officialForm = const OfficialConstatForm(),
  });

  final String id;
  final String userId;
  final String referenceNumber;
  final ConstatStatus status;
  final DateTime? accidentDateTime;
  final String? accidentLocation;
  final double? accidentLatitude;
  final double? accidentLongitude;
  final String? accidentDescription;
  final String? notes;
  final List<Map<String, dynamic>>? extractedEntities;
  final String? driverProfileId;
  final String? vehicleProfileId;
  final String? insuranceProfileId;
  final Map<String, dynamic>? driverSnapshot;
  final Map<String, dynamic>? vehicleSnapshot;
  final Map<String, dynamic>? insuranceSnapshot;
  final List<String> photoScanIds;
  final List<String> supportingDocumentScanIds;
  // true ken data t3abbet automatiquement mel OCR
  final bool isAutoFilled;
  // dates mte3 lifecycle
  final DateTime? submittedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  // Approval workflow fields
  // approval workflow: none, pending, accepted, rejected
  static const pendingPartyBRegistration = 'pending_party_b_registration';
  final String approvalStatus;

  bool get awaitsPartyBRegistration =>
      status == ConstatStatus.submitted &&
      approvalStatus == pendingPartyBRegistration;

  String get workflowLabel {
    if (status == ConstatStatus.draft) return 'Brouillon';
    return switch (adminReviewStatus) {
      'approved' => 'Approuvé',
      'rejected' => 'Refusé par l’administration',
      _ => switch (approvalStatus) {
        pendingPartyBRegistration =>
          'En attente d’identification de la partie B',
        'pending' => 'En attente de confirmation B',
        'accepted' => 'Confirmé par B · En traitement administratif',
        'rejected' => 'Refusé par B',
        'correction' || 'correction_requested' => 'Correction demandée',
        _ => 'Soumis',
      },
    };
  }

  final String? approvalRequestedToUid;
  final String? approvalRequestedToInsuranceNumber;
  final DateTime? approvalRequestedAt;
  final DateTime? approvalRespondedAt;
  final String? approvalResponse; // 'accepted' or 'rejected'

  // Party B (second party) information fields
  final Map<String, dynamic>? partyBDriverSnapshot;
  final Map<String, dynamic>? partyBVehicleSnapshot;
  final Map<String, dynamic>? partyBInsuranceSnapshot;
  final DateTime? partyBCompletedAt;
  final String? partyBCompletedByUid;

  // Party A own insurance and Party B target insurance (entered by Party A)
  final Map<String, dynamic>? partyAInsuranceSnapshot;
  final Map<String, dynamic>? partyBTargetInsuranceSnapshot;

  // Compact snapshot of photo scans embedded at approval-request time so
  // Party B can view damage photos and cost estimation without needing direct
  // access to the owner's scans subcollection.
  final List<Map<String, dynamic>>? photoScansSnapshot;

  // New Part 3B metadata fields for distinct confirmation/rejection
  final String? partyBConfirmedByUid;
  final DateTime? partyBConfirmedAt;
  final String? partyBRejectedByUid;
  final DateTime? partyBRejectedAt;
  final String? partyBRejectionReason;

  // New Part 3B metadata fields for correction workflow
  final String? correctionReason;
  final String? correctionRequestedByUid;
  final DateTime? correctionRequestedAt;
  final DateTime? correctionResolvedAt;
  final DateTime? partyAReconfirmedAt;
  final List<PartyBCorrectionRequest>? partyBCorrectionRequests;
  final OfficialConstatForm officialForm;

  // Admin final-approval fields
  final String? adminReviewStatus; // null | 'approved' | 'rejected'
  final String? adminReviewComment;
  final DateTime? adminReviewedAt;
  final String? adminReviewedByUid;

  Constat copyWith({
    String? id,
    String? userId,
    String? referenceNumber,
    ConstatStatus? status,
    Object? accidentDateTime = unset,
    Object? accidentLocation = unset,
    Object? accidentLatitude = unset,
    Object? accidentLongitude = unset,
    Object? accidentDescription = unset,
    Object? notes = unset,
    Object? extractedEntities = unset,
    Object? driverProfileId = unset,
    Object? vehicleProfileId = unset,
    Object? insuranceProfileId = unset,
    Object? driverSnapshot = unset,
    Object? vehicleSnapshot = unset,
    Object? insuranceSnapshot = unset,
    List<String>? photoScanIds,
    List<String>? supportingDocumentScanIds,
    bool? isAutoFilled,
    Object? submittedAt = unset,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? approvalStatus,
    Object? approvalRequestedToUid = unset,
    Object? approvalRequestedToInsuranceNumber = unset,
    Object? approvalRequestedAt = unset,
    Object? approvalRespondedAt = unset,
    Object? approvalResponse = unset,
    Object? partyBDriverSnapshot = unset,
    Object? partyBVehicleSnapshot = unset,
    Object? partyBInsuranceSnapshot = unset,
    Object? partyBCompletedAt = unset,
    Object? partyBCompletedByUid = unset,
    Object? partyAInsuranceSnapshot = unset,
    Object? partyBTargetInsuranceSnapshot = unset,
    Object? photoScansSnapshot = unset,
    Object? adminReviewStatus = unset,
    Object? adminReviewComment = unset,
    Object? adminReviewedAt = unset,
    Object? adminReviewedByUid = unset,
    Object? partyBConfirmedByUid = unset,
    Object? partyBConfirmedAt = unset,
    Object? partyBRejectedByUid = unset,
    Object? partyBRejectedAt = unset,
    Object? partyBRejectionReason = unset,
    Object? correctionReason = unset,
    Object? correctionRequestedByUid = unset,
    Object? correctionRequestedAt = unset,
    Object? correctionResolvedAt = unset,
    Object? partyAReconfirmedAt = unset,
    Object? partyBCorrectionRequests = unset,
    OfficialConstatForm? officialForm,
  }) {
    return Constat(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      referenceNumber: referenceNumber ?? this.referenceNumber,
      status: status ?? this.status,
      accidentDateTime: identical(accidentDateTime, unset)
          ? this.accidentDateTime
          : accidentDateTime as DateTime?,
      accidentLocation: identical(accidentLocation, unset)
          ? this.accidentLocation
          : accidentLocation as String?,
      accidentLatitude: identical(accidentLatitude, unset)
          ? this.accidentLatitude
          : accidentLatitude as double?,
      accidentLongitude: identical(accidentLongitude, unset)
          ? this.accidentLongitude
          : accidentLongitude as double?,
      accidentDescription: identical(accidentDescription, unset)
          ? this.accidentDescription
          : accidentDescription as String?,
      notes: identical(notes, unset) ? this.notes : notes as String?,
      extractedEntities: identical(extractedEntities, unset)
          ? this.extractedEntities
          : (extractedEntities as List<Map<String, dynamic>>?)
                ?.map((e) => Map<String, dynamic>.from(e))
                .toList(),
      driverProfileId: identical(driverProfileId, unset)
          ? this.driverProfileId
          : driverProfileId as String?,
      vehicleProfileId: identical(vehicleProfileId, unset)
          ? this.vehicleProfileId
          : vehicleProfileId as String?,
      insuranceProfileId: identical(insuranceProfileId, unset)
          ? this.insuranceProfileId
          : insuranceProfileId as String?,
      driverSnapshot: identical(driverSnapshot, unset)
          ? this.driverSnapshot
          : mapCopy(driverSnapshot as Map<String, dynamic>?),
      vehicleSnapshot: identical(vehicleSnapshot, unset)
          ? this.vehicleSnapshot
          : mapCopy(vehicleSnapshot as Map<String, dynamic>?),
      insuranceSnapshot: identical(insuranceSnapshot, unset)
          ? this.insuranceSnapshot
          : mapCopy(insuranceSnapshot as Map<String, dynamic>?),
      photoScanIds: photoScanIds == null
          ? this.photoScanIds
          : stringListCopy(photoScanIds),
      supportingDocumentScanIds: supportingDocumentScanIds == null
          ? this.supportingDocumentScanIds
          : stringListCopy(supportingDocumentScanIds),
      isAutoFilled: isAutoFilled ?? this.isAutoFilled,
      submittedAt: identical(submittedAt, unset)
          ? this.submittedAt
          : submittedAt as DateTime?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      approvalStatus: approvalStatus ?? this.approvalStatus,
      approvalRequestedToUid: identical(approvalRequestedToUid, unset)
          ? this.approvalRequestedToUid
          : approvalRequestedToUid as String?,
      approvalRequestedToInsuranceNumber:
          identical(approvalRequestedToInsuranceNumber, unset)
          ? this.approvalRequestedToInsuranceNumber
          : approvalRequestedToInsuranceNumber as String?,
      approvalRequestedAt: identical(approvalRequestedAt, unset)
          ? this.approvalRequestedAt
          : approvalRequestedAt as DateTime?,
      approvalRespondedAt: identical(approvalRespondedAt, unset)
          ? this.approvalRespondedAt
          : approvalRespondedAt as DateTime?,
      approvalResponse: identical(approvalResponse, unset)
          ? this.approvalResponse
          : approvalResponse as String?,
      partyBDriverSnapshot: identical(partyBDriverSnapshot, unset)
          ? this.partyBDriverSnapshot
          : mapCopy(partyBDriverSnapshot as Map<String, dynamic>?),
      partyBVehicleSnapshot: identical(partyBVehicleSnapshot, unset)
          ? this.partyBVehicleSnapshot
          : mapCopy(partyBVehicleSnapshot as Map<String, dynamic>?),
      partyBInsuranceSnapshot: identical(partyBInsuranceSnapshot, unset)
          ? this.partyBInsuranceSnapshot
          : mapCopy(partyBInsuranceSnapshot as Map<String, dynamic>?),
      partyBCompletedAt: identical(partyBCompletedAt, unset)
          ? this.partyBCompletedAt
          : partyBCompletedAt as DateTime?,
      partyBCompletedByUid: identical(partyBCompletedByUid, unset)
          ? this.partyBCompletedByUid
          : partyBCompletedByUid as String?,
      partyAInsuranceSnapshot: identical(partyAInsuranceSnapshot, unset)
          ? this.partyAInsuranceSnapshot
          : mapCopy(partyAInsuranceSnapshot as Map<String, dynamic>?),
      partyBTargetInsuranceSnapshot:
          identical(partyBTargetInsuranceSnapshot, unset)
          ? this.partyBTargetInsuranceSnapshot
          : mapCopy(partyBTargetInsuranceSnapshot as Map<String, dynamic>?),
      photoScansSnapshot: identical(photoScansSnapshot, unset)
          ? this.photoScansSnapshot
          : (photoScansSnapshot as List<Map<String, dynamic>>?)
                ?.map((e) => Map<String, dynamic>.from(e))
                .toList(),
      adminReviewStatus: identical(adminReviewStatus, unset)
          ? this.adminReviewStatus
          : adminReviewStatus as String?,
      adminReviewComment: identical(adminReviewComment, unset)
          ? this.adminReviewComment
          : adminReviewComment as String?,
      adminReviewedAt: identical(adminReviewedAt, unset)
          ? this.adminReviewedAt
          : adminReviewedAt as DateTime?,
      adminReviewedByUid: identical(adminReviewedByUid, unset)
          ? this.adminReviewedByUid
          : adminReviewedByUid as String?,
      partyBConfirmedByUid: identical(partyBConfirmedByUid, unset)
          ? this.partyBConfirmedByUid
          : partyBConfirmedByUid as String?,
      partyBConfirmedAt: identical(partyBConfirmedAt, unset)
          ? this.partyBConfirmedAt
          : partyBConfirmedAt as DateTime?,
      partyBRejectedByUid: identical(partyBRejectedByUid, unset)
          ? this.partyBRejectedByUid
          : partyBRejectedByUid as String?,
      partyBRejectedAt: identical(partyBRejectedAt, unset)
          ? this.partyBRejectedAt
          : partyBRejectedAt as DateTime?,
      partyBRejectionReason: identical(partyBRejectionReason, unset)
          ? this.partyBRejectionReason
          : partyBRejectionReason as String?,
      correctionReason: identical(correctionReason, unset)
          ? this.correctionReason
          : correctionReason as String?,
      correctionRequestedByUid: identical(correctionRequestedByUid, unset)
          ? this.correctionRequestedByUid
          : correctionRequestedByUid as String?,
      correctionRequestedAt: identical(correctionRequestedAt, unset)
          ? this.correctionRequestedAt
          : correctionRequestedAt as DateTime?,
      correctionResolvedAt: identical(correctionResolvedAt, unset)
          ? this.correctionResolvedAt
          : correctionResolvedAt as DateTime?,
      partyAReconfirmedAt: identical(partyAReconfirmedAt, unset)
          ? this.partyAReconfirmedAt
          : partyAReconfirmedAt as DateTime?,
      partyBCorrectionRequests: identical(partyBCorrectionRequests, unset)
          ? this.partyBCorrectionRequests
          : partyBCorrectionRequests as List<PartyBCorrectionRequest>?,
      officialForm: officialForm ?? this.officialForm,
    );
  }

  factory Constat.fromJson(Map<String, dynamic> json) {
    return Constat(
      id: json['id'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      referenceNumber: json['referenceNumber'] as String? ?? '',
      status: ConstatStatus.fromValue(json['status'] as String?),
      accidentDateTime: _parseAccidentDateTime(json),
      accidentLocation: json['accidentLocation'] as String?,
      accidentLatitude: (json['accidentLatitude'] as num?)?.toDouble(),
      accidentLongitude: (json['accidentLongitude'] as num?)?.toDouble(),
      accidentDescription: json['accidentDescription'] as String?,
      notes: json['notes'] as String?,
      extractedEntities: (json['extractedEntities'] as List<dynamic>?)
          ?.map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      driverProfileId: json['driverProfileId'] as String?,
      vehicleProfileId: json['vehicleProfileId'] as String?,
      insuranceProfileId: json['insuranceProfileId'] as String?,
      driverSnapshot: mapCopy(mapFromJson(json['driverSnapshot'])),
      vehicleSnapshot: mapCopy(mapFromJson(json['vehicleSnapshot'])),
      insuranceSnapshot: mapCopy(mapFromJson(json['insuranceSnapshot'])),
      photoScanIds: stringListCopy(stringListFromJson(json['photoScanIds'])),
      supportingDocumentScanIds: stringListFromJson(
        json['supportingDocumentScanIds'],
      ),
      isAutoFilled: json['isAutoFilled'] as bool? ?? false,
      submittedAt: dateTimeFromJson(json['submittedAt']),
      createdAt: dateTimeFromJson(json['createdAt']) ?? DateTime.now(),
      updatedAt: dateTimeFromJson(json['updatedAt']) ?? DateTime.now(),
      approvalStatus: json['approvalStatus'] as String? ?? 'none',
      approvalRequestedToUid: json['approvalRequestedToUid'] as String?,
      approvalRequestedToInsuranceNumber:
          json['approvalRequestedToInsuranceNumber'] as String?,
      approvalRequestedAt: dateTimeFromJson(json['approvalRequestedAt']),
      approvalRespondedAt: dateTimeFromJson(json['approvalRespondedAt']),
      approvalResponse: json['approvalResponse'] as String?,
      partyBDriverSnapshot: mapCopy(mapFromJson(json['partyBDriverSnapshot'])),
      partyBVehicleSnapshot: mapCopy(
        mapFromJson(json['partyBVehicleSnapshot']),
      ),
      partyBInsuranceSnapshot: mapCopy(
        mapFromJson(json['partyBInsuranceSnapshot']),
      ),
      partyBCompletedAt: dateTimeFromJson(json['partyBCompletedAt']),
      partyBCompletedByUid: json['partyBCompletedByUid'] as String?,
      partyAInsuranceSnapshot: mapCopy(
        mapFromJson(json['partyAInsuranceSnapshot']),
      ),
      partyBTargetInsuranceSnapshot: mapCopy(
        mapFromJson(json['partyBTargetInsuranceSnapshot']),
      ),
      photoScansSnapshot: json['photoScansSnapshot'] is List
          ? (json['photoScansSnapshot'] as List)
                .map(mapFromJson)
                .whereType<Map<String, dynamic>>()
                .toList()
          : null,
      adminReviewStatus: json['adminReviewStatus'] as String?,
      adminReviewComment: json['adminReviewComment'] as String?,
      adminReviewedAt: dateTimeFromJson(json['adminReviewedAt']),
      adminReviewedByUid: json['adminReviewedByUid'] as String?,
      partyBConfirmedByUid: json['partyBConfirmedByUid'] as String?,
      partyBConfirmedAt: dateTimeFromJson(json['partyBConfirmedAt']),
      partyBRejectedByUid: json['partyBRejectedByUid'] as String?,
      partyBRejectedAt: dateTimeFromJson(json['partyBRejectedAt']),
      partyBRejectionReason: json['partyBRejectionReason'] as String?,
      correctionReason: json['correctionReason'] as String?,
      correctionRequestedByUid: json['correctionRequestedByUid'] as String?,
      correctionRequestedAt: dateTimeFromJson(json['correctionRequestedAt']),
      correctionResolvedAt: dateTimeFromJson(json['correctionResolvedAt']),
      partyAReconfirmedAt: dateTimeFromJson(json['partyAReconfirmedAt']),
      partyBCorrectionRequests: _parseCorrectionRequests(json),
      officialForm: _parseOfficialForm(json),
    );
  }

  static List<PartyBCorrectionRequest>? _parseCorrectionRequests(
    Map<String, dynamic> json,
  ) {
    if (json['partyBCorrectionRequests'] != null) {
      return (json['partyBCorrectionRequests'] as List)
          .map(
            (e) => PartyBCorrectionRequest.fromJson(e as Map<String, dynamic>),
          )
          .toList();
    }
    // Legacy mapping: map singleton fields if they exist
    final reason = json['correctionReason'] as String?;
    if (reason != null && reason.trim().isNotEmpty) {
      return [
        PartyBCorrectionRequest(
          id: 'legacy_${dateTimeFromJson(json['correctionRequestedAt'])?.millisecondsSinceEpoch ?? 0}',
          requestedByUid:
              json['correctionRequestedByUid'] as String? ?? 'unknown',
          requestedAt:
              dateTimeFromJson(json['correctionRequestedAt']) ?? DateTime.now(),
          reason: reason,
          resolvedAt: dateTimeFromJson(json['correctionResolvedAt']),
          resolvedByUid: null,
        ),
      ];
    }
    return null;
  }

  static OfficialConstatForm _parseOfficialForm(Map<String, dynamic> json) {
    final form = mapFromJson(json['officialForm']) ?? const <String, dynamic>{};
    final base = OfficialConstatForm.fromJson(form);
    final hasSavedType =
        mapFromJson(form['partyA'])?.containsKey('vehicleTypeOrModel') == true;
    final legacyDriverA = mapFromJson(json['driverSnapshot']);
    final legacyVehicleA = mapFromJson(json['vehicleSnapshot']);
    final legacyInsuranceA =
        mapFromJson(json['partyAInsuranceSnapshot']) ??
        mapFromJson(json['insuranceSnapshot']);
    final partyA = base.partyA
        .mergeConfirmedSources(
          driver: legacyDriverA,
          vehicle: legacyVehicleA,
          insurance: legacyInsuranceA,
          // Compatibility only: old guided-flow drafts stored a manually entered
          // contact phone in driverSnapshot. Current Permis OCR never supplies it.
          confirmedInsuredPhoneNumber: legacyDriverA?['phoneNumber']
              ?.toString(),
        )
        .copyWith(
          // An explicit blank in a current draft is distinct from a legacy model.
          vehicleTypeOrModel: hasSavedType
              ? base.partyA.vehicleTypeOrModel
              : null,
        );
    final hydratedBase = base.copyWith(partyA: partyA);
    final legacyPartyB = mapFromJson(json['partyBDriverSnapshot']);
    if (legacyPartyB == null) return hydratedBase;
    final nestedOfficial = mapFromJson(legacyPartyB['officialParty']);
    if (nestedOfficial != null) {
      return hydratedBase.copyWith(
        partyB: OfficialPartyForm.fromJson(nestedOfficial),
      );
    }
    if (hydratedBase.partyB.signature.isNotEmpty) return hydratedBase;
    final bridged = OfficialPartyForm.fromJson({
      ...hydratedBase.partyB.toJson(),
      ...legacyPartyB,
    });
    return hydratedBase.copyWith(partyB: bridged);
  }

  static DateTime? _parseAccidentDateTime(Map<String, dynamic> json) {
    final official = mapFromJson(json['officialForm']);
    return dateTimeFromJson(
      json['accidentDateTime'] ??
          json['accidentDate'] ??
          json['dateTime'] ??
          official?['accidentDateTime'],
    );
  }

  // toJson t7awel Constat l Map bech yetkhazen fi Firestore
  Map<String, dynamic> toJson({bool includeReconstruction = true}) {
    return {
      'id': id,
      'userId': userId,
      'referenceNumber': referenceNumber,
      'status': status.value,
      'accidentDateTime': accidentDateTime?.toIso8601String(),
      'accidentLocation': accidentLocation,
      'accidentLatitude': accidentLatitude,
      'accidentLongitude': accidentLongitude,
      'accidentDescription': accidentDescription,
      'notes': notes,
      'extractedEntities': extractedEntities,
      'driverProfileId': driverProfileId,
      'vehicleProfileId': vehicleProfileId,
      'insuranceProfileId': insuranceProfileId,
      'driverSnapshot': driverSnapshot,
      'vehicleSnapshot': vehicleSnapshot,
      'insuranceSnapshot': insuranceSnapshot,
      'photoScanIds': photoScanIds,
      'supportingDocumentScanIds': supportingDocumentScanIds,
      'isAutoFilled': isAutoFilled,
      'submittedAt': submittedAt?.toIso8601String(),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'approvalStatus': approvalStatus,
      'approvalRequestedToUid': approvalRequestedToUid,
      'approvalRequestedToInsuranceNumber': approvalRequestedToInsuranceNumber,
      'approvalRequestedAt': approvalRequestedAt?.toIso8601String(),
      'approvalRespondedAt': approvalRespondedAt?.toIso8601String(),
      'approvalResponse': approvalResponse,
      'partyBDriverSnapshot': partyBDriverSnapshot,
      'partyBVehicleSnapshot': partyBVehicleSnapshot,
      'partyBInsuranceSnapshot': partyBInsuranceSnapshot,
      'partyBCompletedAt': partyBCompletedAt?.toIso8601String(),
      'partyBCompletedByUid': partyBCompletedByUid,
      'partyAInsuranceSnapshot': partyAInsuranceSnapshot,
      'partyBTargetInsuranceSnapshot': partyBTargetInsuranceSnapshot,
      'photoScansSnapshot': photoScansSnapshot,
      'adminReviewStatus': adminReviewStatus,
      'adminReviewComment': adminReviewComment,
      'adminReviewedAt': adminReviewedAt?.toIso8601String(),
      'adminReviewedByUid': adminReviewedByUid,
      'partyBConfirmedByUid': partyBConfirmedByUid,
      'partyBConfirmedAt': partyBConfirmedAt?.toIso8601String(),
      'partyBRejectedByUid': partyBRejectedByUid,
      'partyBRejectedAt': partyBRejectedAt?.toIso8601String(),
      'partyBRejectionReason': partyBRejectionReason,
      'correctionReason': correctionReason,
      'correctionRequestedByUid': correctionRequestedByUid,
      'correctionRequestedAt': correctionRequestedAt?.toIso8601String(),
      'correctionResolvedAt': correctionResolvedAt?.toIso8601String(),
      'partyAReconfirmedAt': partyAReconfirmedAt?.toIso8601String(),
      'partyBCorrectionRequests': partyBCorrectionRequests
          ?.map((e) => e.toJson())
          .toList(),
      'officialForm': officialForm.toJson(
        includeReconstruction: includeReconstruction,
      ),
    }..removeWhere((_, value) => value == null);
  }
}

class PartyBCorrectionRequest {
  const PartyBCorrectionRequest({
    required this.id,
    required this.requestedByUid,
    required this.requestedAt,
    required this.reason,
    this.resolvedAt,
    this.resolvedByUid,
  });

  final String id;
  final String requestedByUid;
  final DateTime requestedAt;
  final String reason;
  final DateTime? resolvedAt;
  final String? resolvedByUid;

  factory PartyBCorrectionRequest.fromJson(Map<String, dynamic> json) {
    return PartyBCorrectionRequest(
      id: json['id'] as String,
      requestedByUid: json['requestedByUid'] as String,
      requestedAt: DateTime.parse(json['requestedAt'] as String),
      reason: json['reason'] as String,
      resolvedAt: json['resolvedAt'] != null
          ? DateTime.parse(json['resolvedAt'] as String)
          : null,
      resolvedByUid: json['resolvedByUid'] as String?,
    );
  }

  Map<String, dynamic> toJson({bool includeReconstruction = true}) {
    return {
      'id': id,
      'requestedByUid': requestedByUid,
      'requestedAt': requestedAt.toIso8601String(),
      'reason': reason,
      'resolvedAt': resolvedAt?.toIso8601String(),
      'resolvedByUid': resolvedByUid,
    }..removeWhere((_, value) => value == null);
  }

  PartyBCorrectionRequest copyWith({
    String? id,
    String? requestedByUid,
    DateTime? requestedAt,
    String? reason,
    Object? resolvedAt = unset,
    Object? resolvedByUid = unset,
  }) {
    return PartyBCorrectionRequest(
      id: id ?? this.id,
      requestedByUid: requestedByUid ?? this.requestedByUid,
      requestedAt: requestedAt ?? this.requestedAt,
      reason: reason ?? this.reason,
      resolvedAt: identical(resolvedAt, unset)
          ? this.resolvedAt
          : resolvedAt as DateTime?,
      resolvedByUid: identical(resolvedByUid, unset)
          ? this.resolvedByUid
          : resolvedByUid as String?,
    );
  }
}
