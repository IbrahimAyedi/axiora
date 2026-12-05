import 'canonical_business_status.dart';
import 'canonical_constat.dart';
import 'scan_reference.dart';
import '../../models/constat.dart';

class LegacyMappingException implements Exception {
  LegacyMappingException(this.reason);
  final String reason;

  @override
  String toString() => 'LegacyMappingException: $reason';
}

class LegacyToCanonicalMapper {
  /// The only legacy approval-status value written for new Party B
  /// correction requests. Historical documents may contain the longer alias
  /// handled by [isPartyBCorrectionStatus].
  static const String partyBCorrectionWriteValue = 'correction';

  static bool isPartyBCorrectionStatus(String value) {
    return value == partyBCorrectionWriteValue ||
        value == 'correction_requested';
  }

  static CanonicalBusinessStatus mapStatus({
    required ConstatStatus legacyStatus,
    required String legacyApprovalStatus,
    required String? legacyAdminReviewStatus,
  }) {
    if (legacyStatus == ConstatStatus.draft) {
      return CanonicalBusinessStatus.draft;
    }

    if (legacyStatus == ConstatStatus.submitted) {
      if (legacyApprovalStatus == Constat.pendingPartyBRegistration) {
        return CanonicalBusinessStatus.waitingPartyBRegistration;
      }
      if (legacyApprovalStatus == 'pending') {
        return CanonicalBusinessStatus.waitingPartyB;
      }

      if (legacyApprovalStatus == 'rejected') {
        return CanonicalBusinessStatus.rejectedByPartyB;
      }

      if (isPartyBCorrectionStatus(legacyApprovalStatus)) {
        return CanonicalBusinessStatus.correctionRequestedByPartyB;
      }

      if (legacyApprovalStatus == 'accepted') {
        if (legacyAdminReviewStatus == null ||
            legacyAdminReviewStatus.isEmpty) {
          return CanonicalBusinessStatus.waitingAdmin;
        }

        if (legacyAdminReviewStatus == 'approved') {
          return CanonicalBusinessStatus.approved;
        }

        if (legacyAdminReviewStatus == 'rejected') {
          return CanonicalBusinessStatus.rejectedByAdmin;
        }
      }

      // Handle contradictory or ambiguous states
      if (legacyApprovalStatus == 'none') {
        return CanonicalBusinessStatus.waitingPartyB; // assumed fallback
      }
    }

    throw LegacyMappingException(
      'Invalid legacy state: status=$legacyStatus, approvalStatus=$legacyApprovalStatus, adminReviewStatus=$legacyAdminReviewStatus',
    );
  }

  static CanonicalConstat toCanonical(Constat constat) {
    CanonicalBusinessStatus status;
    try {
      status = mapStatus(
        legacyStatus: constat.status,
        legacyApprovalStatus: constat.approvalStatus,
        legacyAdminReviewStatus: constat.adminReviewStatus,
      );
    } catch (_) {
      // In case of completely corrupted legacy state, fallback to a safe state or throw.
      // We will map ambiguous submitted to waitingPartyB safely in deterministic test.
      // If we throw, we let the caller handle it.
      status = CanonicalBusinessStatus.draft;
    }

    final partyAUid = constat.userId;
    final partyBUid = constat.approvalRequestedToUid;

    List<String> participantUids = [partyAUid];
    if (partyBUid != null && partyBUid.isNotEmpty && partyBUid != partyAUid) {
      participantUids.add(partyBUid);
    }

    final photoReferences = constat.photoScanIds
        .map(
          (id) => ScanReference(scanId: id, ownerUid: partyAUid, type: 'photo'),
        )
        .toList();

    final supportingDocumentReferences = constat.supportingDocumentScanIds
        .map(
          (id) =>
              ScanReference(scanId: id, ownerUid: partyAUid, type: 'document'),
        )
        .toList();

    return CanonicalConstat(
      id: constat.id,
      partyAUid: partyAUid,
      partyBUid: partyBUid,
      participantUids: participantUids,
      businessStatus: status,
      accidentDateTime: constat.accidentDateTime,
      accidentLocation: constat.accidentLocation,
      accidentLatitude: constat.accidentLatitude,
      accidentLongitude: constat.accidentLongitude,
      accidentDescription: constat.accidentDescription,
      notes: constat.notes,
      extractedEntities: constat.extractedEntities,
      driverSnapshot: constat.driverSnapshot,
      vehicleSnapshot: constat.vehicleSnapshot,
      insuranceSnapshot: constat.insuranceSnapshot, // legacy Party A fallback
      partyBDriverSnapshot: constat.partyBDriverSnapshot,
      partyBVehicleSnapshot: constat.partyBVehicleSnapshot,
      partyBInsuranceSnapshot: constat.partyBInsuranceSnapshot,
      partyBTargetInsuranceSnapshot: constat.partyBTargetInsuranceSnapshot,
      photoReferences: photoReferences,
      supportingDocumentReferences: supportingDocumentReferences,
      partyAConfirmedAt:
          constat.partyAReconfirmedAt ??
          constat
              .submittedAt, // mapping legacy submittedAt to A's confirmation, prefer reconfirmed if exists
      partyBConfirmedAt: constat
          .partyBConfirmedAt, // Use explicit confirmedAt instead of completedAt
      createdAt: constat.createdAt,
      updatedAt: constat.updatedAt,
      submittedAt: constat.submittedAt,
      adminReviewStatus: constat.adminReviewStatus,
      adminReviewComment: constat.adminReviewComment,
      adminReviewedAt: constat.adminReviewedAt,
      adminReviewedByUid: constat.adminReviewedByUid,
    );
  }
}
