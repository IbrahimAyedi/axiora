import 'canonical_constat.dart';

abstract interface class CanonicalConstatRepository {
  Future<CanonicalConstat?> getById(String id);
  Future<void> save(CanonicalConstat constat);
  Future<List<CanonicalConstat>> findForParticipant(String uid);
  Future<List<CanonicalConstat>> findPendingAdminReview();
}
