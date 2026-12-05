import '../models/constat.dart';
import '../models/insurance_profile.dart';
import '../models/insurance_scan_origin.dart';

abstract final class InsuranceConstatSnapshotMapper {
  static Constat applyConfirmed({
    required Constat draft,
    required InsuranceScanOrigin origin,
    required InsuranceProfile insurance,
    required DateTime now,
  }) {
    final snapshot = insurance.toJson();
    return switch (origin) {
      InsuranceScanOrigin.constatPartyA => draft.copyWith(
        insuranceProfileId: insurance.id,
        insuranceSnapshot: snapshot,
        partyAInsuranceSnapshot: snapshot,
        officialForm: draft.officialForm.copyWith(
          partyA: draft.officialForm.partyA.mergeConfirmedSources(
            insurance: snapshot,
          ),
        ),
        updatedAt: now,
      ),
      InsuranceScanOrigin.constatPartyB => draft.copyWith(
        partyBTargetInsuranceSnapshot: snapshot,
        officialForm: draft.officialForm.copyWith(
          partyB: draft.officialForm.partyB.mergeConfirmedSources(
            insurance: snapshot,
          ),
        ),
        updatedAt: now,
      ),
      InsuranceScanOrigin.profile => throw ArgumentError.value(
        origin,
        'origin',
        'Profile confirmation is not a constat snapshot destination',
      ),
    };
  }
}
