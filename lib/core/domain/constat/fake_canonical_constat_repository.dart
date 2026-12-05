import 'canonical_business_status.dart';
import 'canonical_constat.dart';
import 'canonical_constat_repository.dart';

class FakeCanonicalConstatRepository implements CanonicalConstatRepository {
  final Map<String, CanonicalConstat> _store = {};

  @override
  Future<CanonicalConstat?> getById(String id) async {
    return _store[id];
  }

  @override
  Future<void> save(CanonicalConstat constat) async {
    _store[constat.id] = constat;
  }

  @override
  Future<List<CanonicalConstat>> findForParticipant(String uid) async {
    return _store.values
        .where((constat) => constat.participantUids.contains(uid))
        .toList();
  }

  @override
  Future<List<CanonicalConstat>> findPendingAdminReview() async {
    return _store.values
        .where((constat) => constat.businessStatus == CanonicalBusinessStatus.waitingAdmin)
        .toList();
  }
}
