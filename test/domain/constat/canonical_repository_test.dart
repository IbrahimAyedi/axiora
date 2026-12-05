import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/domain/constat/canonical_business_status.dart';
import 'package:smart_constat/core/domain/constat/canonical_constat.dart';
import 'package:smart_constat/core/domain/constat/fake_canonical_constat_repository.dart';

void main() {
  group('FakeCanonicalConstatRepository', () {
    test('save and getById', () async {
      final repo = FakeCanonicalConstatRepository();
      final constat = CanonicalConstat(
        id: '1',
        partyAUid: 'userA',
        participantUids: ['userA'],
        businessStatus: CanonicalBusinessStatus.draft,
      );

      await repo.save(constat);
      final fetched = await repo.getById('1');

      expect(fetched?.id, '1');
    });

    test('findForParticipant filters correctly', () async {
      final repo = FakeCanonicalConstatRepository();
      await repo.save(CanonicalConstat(id: '1', partyAUid: 'userA', participantUids: ['userA'], businessStatus: CanonicalBusinessStatus.draft));
      await repo.save(CanonicalConstat(id: '2', partyAUid: 'userA', partyBUid: 'userB', participantUids: ['userA', 'userB'], businessStatus: CanonicalBusinessStatus.waitingPartyB));
      await repo.save(CanonicalConstat(id: '3', partyAUid: 'userC', participantUids: ['userC'], businessStatus: CanonicalBusinessStatus.draft));

      final userAResults = await repo.findForParticipant('userA');
      expect(userAResults.length, 2);

      final userBResults = await repo.findForParticipant('userB');
      expect(userBResults.length, 1);
      expect(userBResults.first.id, '2');
    });

    test('findPendingAdminReview filters correctly', () async {
      final repo = FakeCanonicalConstatRepository();
      await repo.save(CanonicalConstat(id: '1', partyAUid: 'userA', participantUids: ['userA'], businessStatus: CanonicalBusinessStatus.draft));
      await repo.save(CanonicalConstat(id: '2', partyAUid: 'userA', participantUids: ['userA'], businessStatus: CanonicalBusinessStatus.waitingAdmin));
      await repo.save(CanonicalConstat(id: '3', partyAUid: 'userA', participantUids: ['userA'], businessStatus: CanonicalBusinessStatus.approved));

      final adminResults = await repo.findPendingAdminReview();
      expect(adminResults.length, 1);
      expect(adminResults.first.id, '2');
    });
  });
}
