import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/insurance_summary_mapper.dart';

void main() {
  test('contract number prefers canonical value for both party summaries', () {
    final snapshot = <String, dynamic>{
      'contractNumber': 'CONTRACT-001',
      'insuranceNumber': 'LEGACY-001',
      'attestationNumber': 'ATT-001',
    };

    expect(InsuranceSummaryMapper.contractNumber(snapshot), 'CONTRACT-001');
  });

  test('legacy insurance number remains a backward-compatible fallback', () {
    expect(
      InsuranceSummaryMapper.contractNumber({
        'insuranceNumber': 'LEGACY-001',
        'attestationNumber': 'ATT-001',
      }),
      'LEGACY-001',
    );
  });

  test('attestation number is never used as the contract number', () {
    expect(
      InsuranceSummaryMapper.contractNumber({'attestationNumber': 'ATT-ONLY'}),
      isEmpty,
    );
  });

  test('contract type never falls back to usage', () {
    expect(InsuranceSummaryMapper.contractType({'usage': 'PRIVE'}), isEmpty);
  });

  test('canonical subscriber and legacy alias are supported', () {
    expect(
      InsuranceSummaryMapper.insuredFullName({
        'insuredFullName': 'Canonical Name',
        'policyHolderName': 'Legacy Name',
      }),
      'Canonical Name',
    );
  });
}
