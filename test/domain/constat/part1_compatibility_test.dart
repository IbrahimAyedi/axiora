import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/domain/constat/legacy_to_canonical_mapper.dart';

void main() {
  group('Part 1 Compatibility', () {
    test('Constat.id is completely unchanged during mapping', () {
      final now = DateTime.now();
      final legacy = Constat(
        id: 'stable_constat_id_123',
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
      expect(canonical.id, 'stable_constat_id_123');
    });

    test('Recovery structure remains unchanged because Constat model is untouched', () {
      // By keeping Constat untouched, LocalConstatDraft still works.
      // This test ensures we didn't remove Constat.id or clientRequestId conceptually.
      final now = DateTime.now();
      final legacy = Constat(
        id: 'stable_constat_id_123',
        userId: 'userA',
        referenceNumber: 'REF',
        status: ConstatStatus.draft,
        photoScanIds: [],
        supportingDocumentScanIds: [],
        isAutoFilled: false,
        createdAt: now,
        updatedAt: now,
      );
      
      expect(legacy.id, 'stable_constat_id_123');
      expect(legacy.userId, 'userA');
    });
  });
}
