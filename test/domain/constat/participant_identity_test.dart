import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/domain/constat/legacy_to_canonical_mapper.dart';

void main() {
  group('Participant Identities', () {
    test('Party A only creates single participant', () {
      final now = DateTime.now();
      final legacy = Constat(
        id: '1',
        userId: 'userA',
        referenceNumber: 'REF',
        status: ConstatStatus.draft,
        photoScanIds: [],
        supportingDocumentScanIds: [],
        isAutoFilled: false,
        createdAt: now,
        updatedAt: now,
      );

      final canonical = LegacyToCanonicalMapper.toCanonical(legacy);
      expect(canonical.partyAUid, 'userA');
      expect(canonical.partyBUid, isNull);
      expect(canonical.participantUids, ['userA']);
    });

    test('Party A + Party B creates two participants', () {
      final now = DateTime.now();
      final legacy = Constat(
        id: '1',
        userId: 'userA',
        referenceNumber: 'REF',
        status: ConstatStatus.submitted,
        photoScanIds: [],
        supportingDocumentScanIds: [],
        isAutoFilled: false,
        createdAt: now,
        updatedAt: now,
        approvalRequestedToUid: 'userB',
      );

      final canonical = LegacyToCanonicalMapper.toCanonical(legacy);
      expect(canonical.partyAUid, 'userA');
      expect(canonical.partyBUid, 'userB');
      expect(canonical.participantUids, ['userA', 'userB']);
    });

    test('No duplicate participants if partyBUid == partyAUid', () {
      final now = DateTime.now();
      final legacy = Constat(
        id: '1',
        userId: 'userA',
        referenceNumber: 'REF',
        status: ConstatStatus.submitted,
        photoScanIds: [],
        supportingDocumentScanIds: [],
        isAutoFilled: false,
        createdAt: now,
        updatedAt: now,
        approvalRequestedToUid: 'userA', // Edge case
      );

      final canonical = LegacyToCanonicalMapper.toCanonical(legacy);
      expect(canonical.participantUids, ['userA']);
    });
  });
}
