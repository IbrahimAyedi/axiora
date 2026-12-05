import 'model_utils.dart';

enum ProfileVerificationStatus {
  unverified,
  extracted,
  confirmed;

  String get value => name;

  static ProfileVerificationStatus fromValue(String? value) {
    return ProfileVerificationStatus.values.firstWhere(
      (status) => status.value == value,
      orElse: () => ProfileVerificationStatus.unverified,
    );
  }
}

/// Canonical source of truth for user-confirmed insurance information.
///
/// OCR metadata such as raw text, warnings, engine, and confidence must never
/// be stored in this model. Legacy names remain read/write aliases only.
class InsuranceProfile {
  const InsuranceProfile({
    required this.id,
    required this.userId,
    String? contractNumber,
    String? insuranceNumber,
    required this.companyName,
    required this.isPrimary,
    required this.verificationStatus,
    required this.createdAt,
    required this.updatedAt,
    this.attestationNumber,
    this.companyCode,
    String? insuredFullName,
    String? policyHolderName,
    this.insuredAddress,
    String? contractType,
    String? policyType,
    this.usage,
    this.intermediaryNumber,
    this.classNumber,
    this.startDate,
    this.endDate,
    this.issueDate,
    this.issueTime,
    this.issuePlace,
    this.agency,
    this.assistanceName,
    this.assistancePhone,
    this.assistanceWhatsapp,
    this.vehicleMake,
    this.vehicleModelOrType,
    this.vehicleSerialNumber,
    this.vehicleRegistration,
    this.fiscalPower,
    this.engineCapacity,
    this.remarks,
    this.documentScanId,
  }) : contractNumber = contractNumber ?? insuranceNumber ?? '',
       insuredFullName = insuredFullName ?? policyHolderName,
       contractType = contractType ?? policyType;

  final String id;
  final String userId;
  final String contractNumber;
  final String companyName;
  final String? attestationNumber;
  final String? companyCode;
  final String? insuredFullName;
  final String? insuredAddress;
  final String? contractType;
  final String? usage;
  final String? intermediaryNumber;
  final String? classNumber;
  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime? issueDate;
  final String? issueTime;
  final String? issuePlace;
  final String? agency;
  final String? assistanceName;
  final String? assistancePhone;
  final String? assistanceWhatsapp;
  final String? vehicleMake;
  final String? vehicleModelOrType;
  final String? vehicleSerialNumber;
  final String? vehicleRegistration;
  final String? fiscalPower;
  final String? engineCapacity;
  final String? remarks;
  final String? documentScanId;
  final bool isPrimary;
  final ProfileVerificationStatus verificationStatus;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get insuranceNumber => contractNumber;

  String? get policyHolderName => insuredFullName;

  String? get policyType => contractType;

  InsuranceProfile copyWith({
    String? id,
    String? userId,
    String? contractNumber,
    String? insuranceNumber,
    String? companyName,
    Object? attestationNumber = unset,
    Object? companyCode = unset,
    Object? insuredFullName = unset,
    Object? policyHolderName = unset,
    Object? insuredAddress = unset,
    Object? contractType = unset,
    Object? policyType = unset,
    Object? usage = unset,
    Object? intermediaryNumber = unset,
    Object? classNumber = unset,
    Object? startDate = unset,
    Object? endDate = unset,
    Object? issueDate = unset,
    Object? issueTime = unset,
    Object? issuePlace = unset,
    Object? agency = unset,
    Object? assistanceName = unset,
    Object? assistancePhone = unset,
    Object? assistanceWhatsapp = unset,
    Object? vehicleMake = unset,
    Object? vehicleModelOrType = unset,
    Object? vehicleSerialNumber = unset,
    Object? vehicleRegistration = unset,
    Object? fiscalPower = unset,
    Object? engineCapacity = unset,
    Object? remarks = unset,
    Object? documentScanId = unset,
    bool? isPrimary,
    ProfileVerificationStatus? verificationStatus,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    final nextInsuredFullName = !identical(insuredFullName, unset)
        ? insuredFullName
        : policyHolderName;
    final nextContractType = !identical(contractType, unset)
        ? contractType
        : policyType;
    return InsuranceProfile(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      contractNumber: contractNumber ?? insuranceNumber ?? this.contractNumber,
      companyName: companyName ?? this.companyName,
      attestationNumber: _copyString(attestationNumber, this.attestationNumber),
      companyCode: _copyString(companyCode, this.companyCode),
      insuredFullName: _copyString(nextInsuredFullName, this.insuredFullName),
      insuredAddress: _copyString(insuredAddress, this.insuredAddress),
      contractType: _copyString(nextContractType, this.contractType),
      usage: _copyString(usage, this.usage),
      intermediaryNumber: _copyString(
        intermediaryNumber,
        this.intermediaryNumber,
      ),
      classNumber: _copyString(classNumber, this.classNumber),
      startDate: _copyDate(startDate, this.startDate),
      endDate: _copyDate(endDate, this.endDate),
      issueDate: _copyDate(issueDate, this.issueDate),
      issueTime: _copyString(issueTime, this.issueTime),
      issuePlace: _copyString(issuePlace, this.issuePlace),
      agency: _copyString(agency, this.agency),
      assistanceName: _copyString(assistanceName, this.assistanceName),
      assistancePhone: _copyString(assistancePhone, this.assistancePhone),
      assistanceWhatsapp: _copyString(
        assistanceWhatsapp,
        this.assistanceWhatsapp,
      ),
      vehicleMake: _copyString(vehicleMake, this.vehicleMake),
      vehicleModelOrType: _copyString(
        vehicleModelOrType,
        this.vehicleModelOrType,
      ),
      vehicleSerialNumber: _copyString(
        vehicleSerialNumber,
        this.vehicleSerialNumber,
      ),
      vehicleRegistration: _copyString(
        vehicleRegistration,
        this.vehicleRegistration,
      ),
      fiscalPower: _copyString(fiscalPower, this.fiscalPower),
      engineCapacity: _copyString(engineCapacity, this.engineCapacity),
      remarks: _copyString(remarks, this.remarks),
      documentScanId: _copyString(documentScanId, this.documentScanId),
      isPrimary: isPrimary ?? this.isPrimary,
      verificationStatus: verificationStatus ?? this.verificationStatus,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory InsuranceProfile.fromJson(Map<String, dynamic> json) {
    final contractNumber =
        _cleanString(json['contractNumber']) ??
        _cleanString(json['insuranceNumber']) ??
        '';
    return InsuranceProfile(
      id: _cleanString(json['id']) ?? '',
      userId: _cleanString(json['userId']) ?? '',
      contractNumber: contractNumber,
      companyName: _cleanString(json['companyName']) ?? '',
      attestationNumber: _cleanString(json['attestationNumber']),
      companyCode: _cleanString(json['companyCode']),
      insuredFullName:
          _cleanString(json['insuredFullName']) ??
          _cleanString(json['policyHolderName']),
      insuredAddress: _cleanString(json['insuredAddress']),
      contractType:
          _cleanString(json['contractType']) ??
          _cleanString(json['policyType']),
      usage: _cleanString(json['usage']),
      intermediaryNumber: _cleanString(json['intermediaryNumber']),
      classNumber: _cleanString(json['classNumber']),
      startDate: _dateFromJson(json['startDate']),
      endDate: _dateFromJson(json['endDate']),
      issueDate: _dateFromJson(json['issueDate']),
      issueTime: _cleanString(json['issueTime']),
      issuePlace: _cleanString(json['issuePlace']),
      agency: _cleanString(json['agency']),
      assistanceName: _cleanString(json['assistanceName']),
      assistancePhone: _cleanString(json['assistancePhone']),
      assistanceWhatsapp: _cleanString(json['assistanceWhatsapp']),
      vehicleMake: _cleanString(json['vehicleMake']),
      vehicleModelOrType: _cleanString(json['vehicleModelOrType']),
      vehicleSerialNumber: _cleanString(json['vehicleSerialNumber']),
      vehicleRegistration: _cleanString(json['vehicleRegistration']),
      fiscalPower: _cleanString(json['fiscalPower']),
      engineCapacity: _cleanString(json['engineCapacity']),
      remarks: _cleanString(json['remarks']),
      documentScanId: _cleanString(json['documentScanId']),
      isPrimary: json['isPrimary'] as bool? ?? true,
      verificationStatus: ProfileVerificationStatus.fromValue(
        _cleanString(json['verificationStatus']),
      ),
      createdAt: _dateFromJson(json['createdAt']) ?? DateTime.now(),
      updatedAt: _dateFromJson(json['updatedAt']) ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'contractNumber': contractNumber,
      'insuranceNumber': contractNumber,
      'attestationNumber': attestationNumber,
      'companyName': companyName,
      'companyCode': companyCode,
      'insuredFullName': insuredFullName,
      'policyHolderName': insuredFullName,
      'insuredAddress': insuredAddress,
      'contractType': contractType,
      'policyType': contractType,
      'usage': usage,
      'intermediaryNumber': intermediaryNumber,
      'classNumber': classNumber,
      'startDate': startDate?.toIso8601String(),
      'endDate': endDate?.toIso8601String(),
      'issueDate': issueDate?.toIso8601String(),
      'issueTime': issueTime,
      'issuePlace': issuePlace,
      'agency': agency,
      'assistanceName': assistanceName,
      'assistancePhone': assistancePhone,
      'assistanceWhatsapp': assistanceWhatsapp,
      'vehicleMake': vehicleMake,
      'vehicleModelOrType': vehicleModelOrType,
      'vehicleSerialNumber': vehicleSerialNumber,
      'vehicleRegistration': vehicleRegistration,
      'fiscalPower': fiscalPower,
      'engineCapacity': engineCapacity,
      'remarks': remarks,
      'documentScanId': documentScanId,
      'isPrimary': isPrimary,
      'verificationStatus': verificationStatus.value,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  static String? _copyString(Object? value, String? current) {
    return identical(value, unset) ? current : _cleanString(value);
  }

  static DateTime? _copyDate(Object? value, DateTime? current) {
    return identical(value, unset) ? current : _dateFromJson(value);
  }

  static String? _cleanString(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    if (text.isEmpty || text.toLowerCase() == 'null') return null;
    return text;
  }

  static DateTime? _dateFromJson(Object? value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value.trim());
    try {
      return (value as dynamic).toDate() as DateTime?;
    } catch (_) {
      return dateTimeFromJson(value);
    }
  }
}
