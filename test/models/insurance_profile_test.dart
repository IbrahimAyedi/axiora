import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/insurance_profile.dart';

InsuranceProfile fullProfile() {
  return InsuranceProfile(
    id: 'profile-1',
    userId: 'user-1',
    contractNumber: '0012345',
    attestationNumber: '0098765',
    companyName: 'Synthetic Mutual',
    companyCode: 'C01',
    insuredFullName: 'TEST USER',
    insuredAddress: 'TEST ADDRESS',
    contractType: 'Tous risques',
    usage: 'Private',
    intermediaryNumber: '007',
    classNumber: '03',
    startDate: DateTime(2026, 1, 1),
    endDate: DateTime(2026, 12, 31),
    issueDate: DateTime(2025, 12, 30),
    issueTime: '10:20:30',
    issuePlace: 'TEST CITY',
    agency: 'TEST AGENCY',
    assistanceName: 'TEST ASSIST',
    assistancePhone: '71000000',
    assistanceWhatsapp: '22000000',
    vehicleMake: 'TESTMAKE',
    vehicleModelOrType: 'MODEL-X',
    vehicleSerialNumber: 'WVWZZZ1JZXW000001',
    vehicleRegistration: '100 TU 200',
    fiscalPower: '5 CV',
    engineCapacity: '1200',
    remarks: 'Synthetic remark',
    isPrimary: true,
    verificationStatus: ProfileVerificationStatus.confirmed,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026, 2),
  );
}

void main() {
  group('InsuranceProfile canonical confirmed model', () {
    test('full Firestore-compatible round trip preserves every field', () {
      final original = fullProfile();
      final json = original.toJson();
      final restored = InsuranceProfile.fromJson(json);

      expect(restored.contractNumber, '0012345');
      expect(restored.attestationNumber, '0098765');
      expect(restored.insuredFullName, 'TEST USER');
      expect(restored.contractType, 'Tous risques');
      expect(restored.usage, 'Private');
      expect(restored.vehicleSerialNumber, 'WVWZZZ1JZXW000001');
      expect(restored.vehicleRegistration, '100 TU 200');
      expect(restored.assistanceWhatsapp, '22000000');
      expect(restored.remarks, 'Synthetic remark');
    });

    test('writes canonical and compatible aliases without metadata', () {
      final json = fullProfile().toJson();
      expect(json['contractNumber'], '0012345');
      expect(json['insuranceNumber'], '0012345');
      expect(json['insuredFullName'], json['policyHolderName']);
      expect(json['contractType'], json['policyType']);
      for (final forbidden in ['rawText', 'warnings', 'confidence', 'engine']) {
        expect(json, isNot(contains(forbidden)));
      }
    });

    test('old documents remain readable and null-like values normalize', () {
      final old = InsuranceProfile.fromJson({
        'insuranceNumber': '0004321',
        'companyName': 'Synthetic Mutual',
        'policyHolderName': 'null',
        'policyType': '   ',
      });
      expect(old.contractNumber, '0004321');
      expect(old.insuranceNumber, '0004321');
      expect(old.insuredFullName, isNull);
      expect(old.contractType, isNull);
    });
  });
}
