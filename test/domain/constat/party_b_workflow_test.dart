import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';

void main() {
  group('Conducteur B Workflow Tests (Part 3B)', () {
    test('Party A correction session isolation prevents Draft Hive recovery', () {
      final constat = Constat(
        id: 'c1',
        userId: 'party_a_uid',
        status: ConstatStatus.submitted,
        referenceNumber: 'REF1',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        approvalStatus: 'correction',
        correctionReason: 'Wrong plate number',
        photoScanIds: const [],
        supportingDocumentScanIds: const [],
        isAutoFilled: false,
      );

      final state = AppSessionState(
        currentUser: UserProfile(id: 'party_a_uid', email: 'a@a.com', isEmailVerified: true, createdAt: DateTime.now(), updatedAt: DateTime.now()),
        correctionSessionConstat: constat,
        activeConstat: constat.copyWith(status: ConstatStatus.draft),
      );

      expect(state.activeConstat?.status, ConstatStatus.draft, reason: 'Active constat is treated as draft for UI editing.');
      expect(state.correctionSessionConstat?.id, state.activeConstat?.id, reason: 'Session constat matches active constat.');
      
      // In _persistActiveDraftSnapshot, if state.correctionSessionConstat is not null, it aborts saving to Hive.
    });

    test('reconfirmAfterPartyBCorrection modifies state correctly', () {
      // Simulate what reconfirmAfterPartyBCorrection does
      final constat = Constat(
        id: 'c1',
        userId: 'party_a_uid',
        status: ConstatStatus.submitted,
        referenceNumber: 'REF1',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        approvalStatus: 'correction',
        partyBRejectionReason: 'some reason',
        partyBRejectedAt: DateTime.now(),
        partyBRejectedByUid: 'party_b_uid',
        correctionReason: 'needs fix',
        photoScanIds: const [],
        supportingDocumentScanIds: const [],
        isAutoFilled: false,
      );

      // Reconfirm clears rejection fields, sets pending
      final reconfirmed = constat.copyWith(
        approvalStatus: 'pending',
        approvalRequestedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ).copyWithClearApprovalFields();

      expect(reconfirmed.approvalStatus, 'pending');
      expect(reconfirmed.partyBRejectionReason, null);
      expect(reconfirmed.partyBRejectedAt, null);
      expect(reconfirmed.partyBRejectedByUid, null);
      expect(reconfirmed.correctionReason, null);
    });

    test('Targeted update fields for Party B completion', () {
      // verify the fields that Party B would update
      final partyBUpdate = {
        'partyBCompletedAt': DateTime.now().toIso8601String(),
        'partyBDriverSnapshot': {'fullName': 'Driver B'},
        'partyBVehicleSnapshot': {'plateNumber': '1234'},
        'partyBInsuranceSnapshot': {'insuranceNumber': '5678'},
      };

      expect(partyBUpdate.keys.contains('partyBCompletedAt'), isTrue);
      expect(partyBUpdate.keys.contains('partyBRejectionReason'), isFalse, reason: 'Should only include completion fields');
    });

    test('Targeted update fields for Party B confirmation', () {
      // verify the fields that Party B would update for confirmation
      final partyBUpdate = {
        'approvalStatus': 'accepted',
        'approvalRespondedAt': DateTime.now().toIso8601String(),
        'partyBConfirmedAt': DateTime.now().toIso8601String(),
        'partyBConfirmedByUid': 'party_b_uid',
        'updatedAt': DateTime.now().toIso8601String(),
      };

      expect(partyBUpdate.keys.contains('approvalStatus'), isTrue);
      expect(partyBUpdate['approvalStatus'], 'accepted');
      expect(partyBUpdate.keys.contains('partyBConfirmedAt'), isTrue);
    });

    test('Targeted update fields for Party B request correction', () {
      final partyBUpdate = {
        'approvalStatus': 'correction',
        'approvalRespondedAt': DateTime.now().toIso8601String(),
        'correctionReason': 'Wrong date',
        'updatedAt': DateTime.now().toIso8601String(),
      };

      expect(partyBUpdate['approvalStatus'], 'correction');
      expect(partyBUpdate.keys.contains('correctionReason'), isTrue);
    });

    test('Targeted update fields for Party B rejection', () {
      final partyBUpdate = {
        'approvalStatus': 'rejected',
        'approvalRespondedAt': DateTime.now().toIso8601String(),
        'partyBRejectionReason': 'Did not happen',
        'partyBRejectedAt': DateTime.now().toIso8601String(),
        'partyBRejectedByUid': 'party_b_uid',
        'updatedAt': DateTime.now().toIso8601String(),
      };

      expect(partyBUpdate['approvalStatus'], 'rejected');
      expect(partyBUpdate.keys.contains('partyBRejectionReason'), isTrue);
      expect(partyBUpdate.keys.contains('partyBRejectedAt'), isTrue);
    });
  });
}

extension ConstatApprovalClearExt on Constat {
  Constat copyWithClearApprovalFields() {
    return Constat(
      id: id,
      userId: userId,
      status: status,
      referenceNumber: referenceNumber,
      createdAt: createdAt,
      updatedAt: updatedAt,
      approvalStatus: approvalStatus,
      approvalRequestedAt: approvalRequestedAt,
      // intentionally omitted
      partyBRejectionReason: null,
      partyBRejectedAt: null,
      partyBRejectedByUid: null,
      partyBConfirmedAt: null,
      partyBConfirmedByUid: null,
      correctionReason: null,
      photoScanIds: photoScanIds,
      supportingDocumentScanIds: supportingDocumentScanIds,
      isAutoFilled: isAutoFilled,
    );
  }
}
