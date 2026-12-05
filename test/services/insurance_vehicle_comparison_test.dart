import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/insurance_vehicle_comparison.dart';

void main() {
  const vin = InsuranceVehicleField.vin;
  const plate = InsuranceVehicleField.plate;
  const make = InsuranceVehicleField.make;
  const type = InsuranceVehicleField.type;
  const registration = {
    vin: 'VF1ABCD3141592650',
    plate: '103 TU 4321',
    make: 'Citroën',
    type: 'B42',
  };
  const insurance = {plate: '4321TU103', make: 'CITROEN', type: 'b42'};

  test(
    'recognizes Tunisian series order and leaves ambiguous formats alone',
    () {
      for (final text in [
        '103 TU 4321',
        '103TU4321',
        '4321TU103',
        '٤٣٢١تونس١٠٣',
      ]) {
        expect(normalizeTunisianInsurancePlate(text), '103 TU 4321');
      }
      expect(normalizeTunisianInsurancePlate('103 TU 021'), '103 TU 21');
      for (final text in [
        '103TU321',
        '103AB4321',
        'AB-4321-CD',
        '1234TU5678',
      ]) {
        expect(normalizeTunisianInsurancePlate(text), isNull);
      }
    },
  );

  test('independent concordance of all four fields', () {
    final comparison = InsuranceVehicleComparison(
      registration: registration,
      insurance: {...insurance, vin: 'vf1abcd3-141592650'},
    );
    expect(
      comparison.fields.values,
      everyElement(InsuranceFieldAgreement.matching),
    );
    expect(comparison.method, vin);
    expect(comparison.hasConflict, isFalse);
  });

  test('plate agreement never hides a VIN difference', () {
    final comparison = InsuranceVehicleComparison(
      registration: registration,
      insurance: {...insurance, vin: 'VF1ABCD3141592651'},
    );
    expect(comparison.fields[vin], InsuranceFieldAgreement.different);
    expect(comparison.fields[plate], InsuranceFieldAgreement.matching);
    expect(comparison.method, vin);
    expect(comparison.hasConflict, isTrue);
  });

  test(
    'plate is a fallback and a contradictory type still requires review',
    () {
      final matching = InsuranceVehicleComparison(
        registration: registration,
        insurance: insurance,
      );
      expect(matching.fields[vin], InsuranceFieldAgreement.unavailable);
      expect(matching.method, plate);
      expect(matching.hasConflict, isFalse);
      final conflict = InsuranceVehicleComparison(
        registration: registration,
        insurance: {...insurance, type: 'B43'},
      );
      expect(conflict.method, plate);
      expect(conflict.fields[type], InsuranceFieldAgreement.different);
      expect(conflict.hasConflict, isTrue);
    },
  );

  test('make and type alone cannot establish agreement', () {
    final comparison = InsuranceVehicleComparison(
      registration: registration,
      insurance: {make: 'CITROEN', type: 'B42'},
    );
    expect(comparison.method, isNull);
    expect(comparison.hasConflict, isFalse);
  });
}
