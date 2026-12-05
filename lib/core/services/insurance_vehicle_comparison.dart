import '../../features/constat/data/models/vehicle_make_normalizer.dart';

/// Normalizes the ordinary Tunisian series. A compact number with two short
/// groups has no reliable direction and is left unavailable for comparison.
String? normalizeTunisianInsurancePlate(String? value) {
  if (value == null) return null;
  final text = String.fromCharCodes(
    value.trim().runes.map((rune) {
      if (rune >= 0x660 && rune <= 0x669) return rune - 0x660 + 48;
      if (rune >= 0x6f0 && rune <= 0x6f9) return rune - 0x6f0 + 48;
      return rune;
    }),
  );
  final match = RegExp(
    r'^(\d{1,4})([\s-]*)(?:TU|تونس)([\s-]*)(\d{1,4})$',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) return null;
  final left = match[1]!;
  final right = match[4]!;
  if (int.parse(left) == 0 || int.parse(right) == 0) return null;
  if (left.length == 4) {
    return right.length < 4
        ? '${int.parse(right)} TU ${int.parse(left)}'
        : null;
  }
  if (right.length < 4 && match[2]!.isEmpty && match[3]!.isEmpty) return null;
  return '${int.parse(left)} TU ${int.parse(right)}';
}

/// Returns a comparable VIN while preserving every recognized letter and digit.
String? normalizeInsuranceVin(String? value) {
  if (value == null) return null;
  final vin = value.toUpperCase().replaceAll(RegExp(r'[\s‐‑–-]'), '');
  return RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(vin) &&
          RegExp(r'[A-Z]').hasMatch(vin) &&
          RegExp(r'[0-9]').hasMatch(vin)
      ? vin
      : null;
}

enum InsuranceVehicleField {
  vin('VIN'),
  plate('Immatriculation'),
  make('Marque'),
  type('Type constructeur');

  const InsuranceVehicleField(this.label);
  final String label;

  String? normalize(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    switch (this) {
      case vin:
        return normalizeInsuranceVin(value);
      case plate:
        return normalizeTunisianInsurancePlate(value);
      case make:
        final make = value
            .toUpperCase()
            .replaceAll(RegExp('[ÉÈÊË]'), 'E')
            .replaceAll(RegExp('[ÀÂÄ]'), 'A')
            .replaceAll(RegExp('[ÖÔ]'), 'O')
            .replaceAll('Ç', 'C');
        return normalizeVehicleMake(
          make,
        ).toUpperCase().replaceAll(RegExp(r'[\s-]+'), ' ').trim();
      case type:
        return value.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
    }
  }
}

enum InsuranceFieldAgreement { matching, different, unavailable }

class InsuranceVehicleComparison {
  InsuranceVehicleComparison({
    required Map<InsuranceVehicleField, String?> insurance,
    required Map<InsuranceVehicleField, String?> registration,
  }) : fields = {
         for (final field in InsuranceVehicleField.values)
           field: _compare(
             field.normalize(insurance[field]),
             field.normalize(registration[field]),
           ),
       };

  final Map<InsuranceVehicleField, InsuranceFieldAgreement> fields;

  static InsuranceFieldAgreement _compare(String? a, String? b) =>
      a == null || b == null
      ? InsuranceFieldAgreement.unavailable
      : a == b
      ? InsuranceFieldAgreement.matching
      : InsuranceFieldAgreement.different;

  bool get hasConflict =>
      fields.containsValue(InsuranceFieldAgreement.different);

  InsuranceVehicleField? get method {
    if (fields[InsuranceVehicleField.vin] !=
        InsuranceFieldAgreement.unavailable) {
      return InsuranceVehicleField.vin;
    }
    return fields[InsuranceVehicleField.plate] ==
            InsuranceFieldAgreement.unavailable
        ? null
        : InsuranceVehicleField.plate;
  }
}
