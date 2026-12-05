import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/services/insurance_ocr_adapter.dart';
import 'package:smart_constat/core/models/insurance_ocr_response.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/insurance_profile.dart';
import 'package:smart_constat/core/models/insurance_scan_origin.dart';
import 'package:smart_constat/core/services/insurance_constat_snapshot_mapper.dart';

void main() {
  final now = DateTime(2026, 8, 1);

  Constat draft() => Constat(
    id: 'constat-1',
    userId: 'user-1',
    referenceNumber: 'REF-1',
    status: ConstatStatus.draft,
    photoScanIds: const [],
    supportingDocumentScanIds: const [],
    isAutoFilled: false,
    partyAInsuranceSnapshot: const {'contractNumber': 'A-OLD'},
    partyBTargetInsuranceSnapshot: const {'contractNumber': 'B-OLD'},
    createdAt: now,
    updatedAt: now,
  );

  InsuranceProfile profile(String number) => InsuranceProfile(
    id: 'insurance-$number',
    userId: 'user-1',
    contractNumber: number,
    attestationNumber: 'ATT-$number',
    companyName: 'CTAMA',
    insuredFullName: 'LOTFI BEN SALAH',
    contractType: 'AUTOMOBILE',
    usage: 'PRIVE',
    isPrimary: true,
    verificationStatus: ProfileVerificationStatus.confirmed,
    createdAt: now,
    updatedAt: now,
  );

  test(
    'Party A confirmation preserves Party B and updates general snapshot',
    () {
      final updated = InsuranceConstatSnapshotMapper.applyConfirmed(
        draft: draft(),
        origin: InsuranceScanOrigin.constatPartyA,
        insurance: profile('A-NEW'),
        now: now,
      );

      expect(updated.partyAInsuranceSnapshot?['contractNumber'], 'A-NEW');
      expect(updated.insuranceSnapshot?['contractNumber'], 'A-NEW');
      expect(updated.partyBTargetInsuranceSnapshot?['contractNumber'], 'B-OLD');
    },
  );

  test('Party B confirmation preserves Party A and general snapshot', () {
    final original = draft();
    final updated = InsuranceConstatSnapshotMapper.applyConfirmed(
      draft: original,
      origin: InsuranceScanOrigin.constatPartyB,
      insurance: profile('B-NEW'),
      now: now,
    );

    expect(updated.partyBTargetInsuranceSnapshot?['contractNumber'], 'B-NEW');
    expect(updated.partyAInsuranceSnapshot?['contractNumber'], 'A-OLD');
    expect(updated.insuranceSnapshot, original.insuranceSnapshot);
  });

  test(
    'Party B reviewed corrections populate official state and survive draft reload',
    () {
      final corrected = profile('B-CORRECTED').copyWith(
        companyName: 'BNA ASSURANCES',
        insuredFullName: 'CORRECTED INSURED',
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 12, 31),
      );
      final updated = InsuranceConstatSnapshotMapper.applyConfirmed(
        draft: draft(),
        origin: InsuranceScanOrigin.constatPartyB,
        insurance: corrected,
        now: now,
      );
      final reloaded = Constat.fromJson(updated.toJson());

      expect(
        reloaded.partyBTargetInsuranceSnapshot?['contractNumber'],
        'B-CORRECTED',
      );
      expect(
        reloaded.partyBTargetInsuranceSnapshot?['companyName'],
        'BNA ASSURANCES',
      );
      expect(
        reloaded.partyBTargetInsuranceSnapshot?['insuredFullName'],
        'CORRECTED INSURED',
      );
      expect(reloaded.officialForm.partyB.insuranceNumber, 'B-CORRECTED');
      expect(reloaded.officialForm.partyB.companyName, 'BNA ASSURANCES');
      expect(reloaded.officialForm.partyB.insuredFirstName, 'CORRECTED');
      expect(reloaded.officialForm.partyB.insuredLastName, 'INSURED');
      expect(
        reloaded.officialForm.partyB.insuranceValidTo,
        DateTime(2026, 12, 31),
      );
      expect(reloaded.partyAInsuranceSnapshot?['contractNumber'], 'A-OLD');
      expect(reloaded.insuranceSnapshot, isNull);
    },
  );

  test('profile origin cannot fall through to a constat destination', () {
    expect(
      () => InsuranceConstatSnapshotMapper.applyConfirmed(
        draft: draft(),
        origin: InsuranceScanOrigin.profile,
        insurance: profile('PROFILE'),
        now: now,
      ),
      throwsArgumentError,
    );
  });
  test(
    'original B insurance/OCR flow sends the contract, never attestation or plate as identity',
    () {
      final ocr = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          fields: InsuranceOcrFields(
            contractNumber: '000B-123',
            attestationNumber: 'ATT-999',
            vehicleRegistration: 'PLATE-888',
          ),
        ),
      );
      final confirmed = profile(ocr.fields['contractNumber'] as String);
      final edited = InsuranceConstatSnapshotMapper.applyConfirmed(
        draft: draft(),
        origin: InsuranceScanOrigin.constatPartyB,
        insurance: confirmed,
        now: now,
      );
      final wire =
          (draftPayload(edited)['official_form'] as Map)['party_b'] as Map;
      expect(wire['insurance_number'], '000B-123');
      expect(wire.containsKey('user_uid'), false);
      expect(wire.containsKey('attestation_number'), false);
      final missing = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          fields: InsuranceOcrFields(
            attestationNumber: 'ATT-ONLY',
            vehicleRegistration: 'PLATE-ONLY',
          ),
        ),
      );
      expect(missing.fields['contractNumber'], null);
    },
  );
}
