import '../models/insurance_profile.dart';

abstract final class InsuranceConfirmationMapper {
  static InsuranceProfile fromReviewedFields({
    required Map<String, String> fields,
    required String id,
    required String userId,
    required DateTime now,
    InsuranceProfile? existing,
    String? documentScanId,
  }) {
    String? value(String key) {
      final text = fields[key]?.trim() ?? '';
      return text.isEmpty || text.toLowerCase() == 'null' ? null : text;
    }

    final base =
        existing ??
        InsuranceProfile(
          id: id,
          userId: userId,
          contractNumber: value('contractNumber') ?? '',
          companyName: value('companyName') ?? '',
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.confirmed,
          createdAt: now,
          updatedAt: now,
        );

    return base.copyWith(
      contractNumber: value('contractNumber') ?? '',
      companyName: value('companyName') ?? '',
      attestationNumber: value('attestationNumber'),
      companyCode: value('companyCode'),
      insuredFullName: value('insuredFullName'),
      insuredAddress: value('insuredAddress'),
      contractType: value('contractType'),
      usage: value('usage'),
      intermediaryNumber: value('intermediaryNumber'),
      classNumber: value('classNumber'),
      startDate: parseDate(value('startDate')),
      endDate: parseDate(value('endDate')),
      issueDate: parseDate(value('issueDate')),
      issueTime: value('issueTime'),
      issuePlace: value('issuePlace'),
      agency: value('agency'),
      assistanceName: value('assistanceName'),
      assistancePhone: value('assistancePhone'),
      assistanceWhatsapp: value('assistanceWhatsapp'),
      vehicleMake: value('vehicleMake'),
      vehicleModelOrType: value('vehicleModelOrType'),
      vehicleSerialNumber: value('vehicleSerialNumber'),
      vehicleRegistration: value('vehicleRegistration'),
      fiscalPower: value('fiscalPower'),
      engineCapacity: value('engineCapacity'),
      remarks: value('remarks'),
      documentScanId: documentScanId,
      isPrimary: true,
      verificationStatus: ProfileVerificationStatus.confirmed,
      updatedAt: now,
    );
  }

  static DateTime? parseDate(String? raw) {
    if (raw == null) return null;
    final parts = raw.trim().split(RegExp(r'[./-]'));
    if (parts.length != 3) return null;
    final numbers = parts.map(int.tryParse).toList();
    if (numbers.contains(null)) return null;
    try {
      if (parts.first.length == 4) {
        return DateTime(numbers[0]!, numbers[1]!, numbers[2]!);
      }
      final year = numbers[2]! < 100 ? 2000 + numbers[2]! : numbers[2]!;
      return DateTime(year, numbers[1]!, numbers[0]!);
    } catch (_) {
      return null;
    }
  }
}
