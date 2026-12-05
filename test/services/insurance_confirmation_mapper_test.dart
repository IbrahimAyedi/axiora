import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/insurance_profile.dart';
import 'package:smart_constat/core/services/insurance_confirmation_mapper.dart';

void main() {
  test('user corrections replace OCR suggestions and survive reload', () {
    final confirmed = InsuranceConfirmationMapper.fromReviewedFields(
      fields: const {
        'contractNumber': '0019999',
        'attestationNumber': '0098765',
        'companyName': 'Corrected Mutual',
        'insuredFullName': 'TEST USER',
        'contractType': 'Tous risques',
        'usage': 'Private',
        'startDate': '02/01/2026',
        'vehicleSerialNumber': 'WVWZZZ1JZXW000001',
        'vehicleRegistration': '100 TU 200',
        'remarks': 'Corrected by user',
      },
      id: 'profile-1',
      userId: 'user-1',
      now: DateTime(2026, 2),
    );
    final reloaded = InsuranceProfile.fromJson(confirmed.toJson());

    expect(reloaded.contractNumber, '0019999');
    expect(reloaded.companyName, 'Corrected Mutual');
    expect(reloaded.startDate, DateTime(2026, 1, 2));
    expect(reloaded.remarks, 'Corrected by user');
    expect(reloaded.vehicleSerialNumber, 'WVWZZZ1JZXW000001');
  });

  test('constat snapshot contains every reviewed confirmed field', () {
    final fields = <String, String>{
      'contractNumber': '0012345',
      'attestationNumber': '0098765',
      'companyName': 'Synthetic Mutual',
      'companyCode': 'C01',
      'insuredFullName': 'TEST USER',
      'insuredAddress': 'TEST ADDRESS',
      'contractType': 'Tous risques',
      'usage': 'Private',
      'intermediaryNumber': '007',
      'classNumber': '03',
      'issueTime': '10:20:30',
      'issuePlace': 'TEST CITY',
      'agency': 'TEST AGENCY',
      'assistanceName': 'TEST ASSIST',
      'assistancePhone': '71000000',
      'assistanceWhatsapp': '22000000',
      'vehicleMake': 'TESTMAKE',
      'vehicleModelOrType': 'MODEL-X',
      'vehicleSerialNumber': 'WVWZZZ1JZXW000001',
      'vehicleRegistration': '100 TU 200',
      'fiscalPower': '5 CV',
      'engineCapacity': '1200',
      'remarks': 'Synthetic remark',
    };
    final confirmed = InsuranceConfirmationMapper.fromReviewedFields(
      fields: fields,
      id: 'profile-1',
      userId: 'user-1',
      now: DateTime(2026),
    );
    final snapshot = confirmed.toJson();
    for (final entry in fields.entries) {
      expect(snapshot[entry.key], entry.value, reason: entry.key);
    }
  });
}
