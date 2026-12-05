import '../models/insurance_profile.dart';

abstract final class InsuranceSummaryMapper {
  static String contractNumber(
    Map<String, dynamic>? snapshot, {
    InsuranceProfile? fallback,
  }) {
    return _text(snapshot?['contractNumber']) ??
        _text(snapshot?['insuranceNumber']) ??
        _text(fallback?.contractNumber) ??
        '';
  }

  static String companyName(
    Map<String, dynamic>? snapshot, {
    InsuranceProfile? fallback,
  }) => _text(snapshot?['companyName']) ?? _text(fallback?.companyName) ?? '';

  static String insuredFullName(
    Map<String, dynamic>? snapshot, {
    InsuranceProfile? fallback,
  }) {
    return _text(snapshot?['insuredFullName']) ??
        _text(snapshot?['policyHolderName']) ??
        _text(fallback?.insuredFullName) ??
        '';
  }

  static String insuredAddress(
    Map<String, dynamic>? snapshot, {
    InsuranceProfile? fallback,
  }) =>
      _text(snapshot?['insuredAddress']) ??
      _text(fallback?.insuredAddress) ??
      '';

  static String startDate(
    Map<String, dynamic>? snapshot, {
    InsuranceProfile? fallback,
  }) =>
      _dateText(snapshot?['startDate']) ?? _dateText(fallback?.startDate) ?? '';

  static String endDate(
    Map<String, dynamic>? snapshot, {
    InsuranceProfile? fallback,
  }) => _dateText(snapshot?['endDate']) ?? _dateText(fallback?.endDate) ?? '';
  static String contractType(
    Map<String, dynamic>? snapshot, {
    InsuranceProfile? fallback,
  }) {
    return _text(snapshot?['contractType']) ??
        _text(snapshot?['policyType']) ??
        _text(fallback?.contractType) ??
        '';
  }

  static String? _dateText(Object? value) {
    if (value == null) return null;
    final parsed = value is DateTime
        ? value
        : DateTime.tryParse(value.toString());
    if (parsed == null) return _text(value);
    return parsed.toIso8601String().split('T').first;
  }

  static String? _text(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    if (text.isEmpty || text.toLowerCase() == 'null') return null;
    return text;
  }
}
