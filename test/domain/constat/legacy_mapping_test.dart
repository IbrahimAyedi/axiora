import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/domain/constat/canonical_business_status.dart';
import 'package:smart_constat/core/domain/constat/legacy_to_canonical_mapper.dart';

void main() {
  group('LegacyToCanonicalMapper', () {
    test('draft status maps to draft', () {
      expect(
        LegacyToCanonicalMapper.mapStatus(
          legacyStatus: ConstatStatus.draft,
          legacyApprovalStatus: 'none',
          legacyAdminReviewStatus: null,
        ),
        CanonicalBusinessStatus.draft,
      );
    });

    test('submitted + pending maps to waitingPartyB', () {
      expect(
        LegacyToCanonicalMapper.mapStatus(
          legacyStatus: ConstatStatus.submitted,
          legacyApprovalStatus: 'pending',
          legacyAdminReviewStatus: null,
        ),
        CanonicalBusinessStatus.waitingPartyB,
      );
    });

    test('submitted + accepted + no admin review maps to waitingAdmin', () {
      expect(
        LegacyToCanonicalMapper.mapStatus(
          legacyStatus: ConstatStatus.submitted,
          legacyApprovalStatus: 'accepted',
          legacyAdminReviewStatus: null,
        ),
        CanonicalBusinessStatus.waitingAdmin,
      );
    });

    test('submitted + rejected by party B maps to rejectedByPartyB', () {
      expect(
        LegacyToCanonicalMapper.mapStatus(
          legacyStatus: ConstatStatus.submitted,
          legacyApprovalStatus: 'rejected',
          legacyAdminReviewStatus: null,
        ),
        CanonicalBusinessStatus.rejectedByPartyB,
      );
    });

    test('new correction write value maps to correctionRequestedByPartyB', () {
      expect(LegacyToCanonicalMapper.partyBCorrectionWriteValue, 'correction');
      expect(
        LegacyToCanonicalMapper.mapStatus(
          legacyStatus: ConstatStatus.submitted,
          legacyApprovalStatus:
              LegacyToCanonicalMapper.partyBCorrectionWriteValue,
          legacyAdminReviewStatus: null,
        ),
        CanonicalBusinessStatus.correctionRequestedByPartyB,
      );
    });

    test('historical correction_requested alias remains compatible', () {
      expect(
        LegacyToCanonicalMapper.mapStatus(
          legacyStatus: ConstatStatus.submitted,
          legacyApprovalStatus: 'correction_requested',
          legacyAdminReviewStatus: null,
        ),
        CanonicalBusinessStatus.correctionRequestedByPartyB,
      );
    });

    test('submitted + accepted + approved by admin maps to approved', () {
      expect(
        LegacyToCanonicalMapper.mapStatus(
          legacyStatus: ConstatStatus.submitted,
          legacyApprovalStatus: 'accepted',
          legacyAdminReviewStatus: 'approved',
        ),
        CanonicalBusinessStatus.approved,
      );
    });

    test(
      'submitted + accepted + rejected by admin maps to rejectedByAdmin',
      () {
        expect(
          LegacyToCanonicalMapper.mapStatus(
            legacyStatus: ConstatStatus.submitted,
            legacyApprovalStatus: 'accepted',
            legacyAdminReviewStatus: 'rejected',
          ),
          CanonicalBusinessStatus.rejectedByAdmin,
        );
      },
    );

    test(
      'contradictory state: submitted + none maps safely to waitingPartyB',
      () {
        expect(
          LegacyToCanonicalMapper.mapStatus(
            legacyStatus: ConstatStatus.submitted,
            legacyApprovalStatus: 'none',
            legacyAdminReviewStatus: null,
          ),
          CanonicalBusinessStatus.waitingPartyB,
        );
      },
    );

    test('full mapping integration', () {
      final now = DateTime.now();
      final legacy = Constat(
        id: 'constat_1',
        userId: 'userA',
        referenceNumber: 'REF-123',
        status: ConstatStatus.submitted,
        photoScanIds: ['photo1'],
        supportingDocumentScanIds: ['doc1'],
        isAutoFilled: true,
        createdAt: now,
        updatedAt: now,
        submittedAt: now,
        approvalStatus: 'accepted',
        approvalRequestedToUid: 'userB',
        adminReviewStatus: 'approved',
      );

      final canonical = LegacyToCanonicalMapper.toCanonical(legacy);

      expect(canonical.id, 'constat_1');
      expect(canonical.partyAUid, 'userA');
      expect(canonical.partyBUid, 'userB');
      expect(canonical.participantUids, ['userA', 'userB']);
      expect(canonical.businessStatus, CanonicalBusinessStatus.approved);
      expect(canonical.photoReferences.first.scanId, 'photo1');
      expect(canonical.photoReferences.first.ownerUid, 'userA');
    });
  });
}
