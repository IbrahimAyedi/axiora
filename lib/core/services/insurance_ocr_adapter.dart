import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../models/insurance_ocr_response.dart';
import '../models/ocr_result.dart';
import 'insurance_vehicle_comparison.dart';

class InsuranceOcrAdaptedData {
  const InsuranceOcrAdaptedData({required this.fields, required this.metadata});

  final Map<String, dynamic> fields;
  final InsuranceOcrMetadata metadata;
}

class InsuranceOcrAdapter {
  /// Temporary opt-in presence tracing; values and raw OCR never leave memory.
  static void traceLocalPresence(String stage, Map<String, dynamic> fields) {
    if (!kDebugMode || !const bool.fromEnvironment('INSURANCE_OCR_DIAGNOSTICS')) {
      return;
    }
    debugPrint(
      'INSURANCE_OCR ${jsonEncode({
        'stage': stage,
        'presence': {
          for (final key in ['contractNumber', 'companyName', 'insuredFullName', 'insuredAddress', 'startDate', 'endDate', 'vehicleSerialNumber', 'vehicleRegistration', 'vehicleMake', 'vehicleModelOrType']) key: normalized(fields[key]) != null,
        },
      })}',
    );
  }

  static void traceLocalComparison(InsuranceVehicleComparison comparison) {
    if (!kDebugMode || !const bool.fromEnvironment('INSURANCE_OCR_DIAGNOSTICS')) {
      return;
    }
    debugPrint('INSURANCE_OCR ${jsonEncode({
      'stage': 'comparison',
      'method': comparison.method?.name,
      'fields': comparison.fields.map((key, value) => MapEntry(key.name, value.name)),
    })}');
  }

  static InsuranceOcrAdaptedData adapt(InsuranceOcrResponse response) {
    final fields = response.fields;
    final contractNumber = _firstNonEmpty(
      fields?.contractNumber,
      fields?.insuranceNumber,
    );
    return InsuranceOcrAdaptedData(
      fields: Map<String, dynamic>.unmodifiable({
        'contractNumber': contractNumber,
        // Deprecated compatibility alias; never sourced from attestationNumber.
        'insuranceNumber': contractNumber,
        'attestationNumber': normalized(fields?.attestationNumber),
        'companyName': normalized(fields?.companyName),
        'companyCode': normalized(fields?.companyCode),
        'insuredFullName': normalized(fields?.insuredFullName),
        'insuredAddress': normalized(fields?.insuredAddress),
        'startDate': normalized(fields?.startDate),
        'endDate': normalized(fields?.endDate),
        'contractType': normalized(fields?.contractType),
        'usage': normalized(fields?.usage),
        'intermediaryNumber': normalized(fields?.intermediaryNumber),
        'classNumber': normalized(fields?.classNumber),
        'issueDate': normalized(fields?.issueDate),
        'issueTime': normalized(fields?.issueTime),
        'issuePlace': normalized(fields?.issuePlace),
        'agency': normalized(fields?.agency),
        'assistanceName': normalized(fields?.assistanceName),
        'assistancePhone': normalized(fields?.assistancePhone),
        'assistanceWhatsapp': normalized(fields?.assistanceWhatsapp),
        'vehicleMake': normalized(fields?.vehicleMake),
        'vehicleModelOrType': normalized(fields?.vehicleModelOrType),
        'vehicleSerialNumber': normalized(fields?.vehicleSerialNumber),
        'vehicleRegistration': normalized(fields?.vehicleRegistration),
        'fiscalPower': normalized(fields?.fiscalPower),
        'engineCapacity': normalized(fields?.engineCapacity),
        'remarks': normalized(fields?.remarks),
      }),
      metadata: response.metadata,
    );
  }

  /// Local parser's legacy insuranceNumber is an attestation candidate, not a contract alias.
  /// Never use it as a fallback for identity; leave a missing contract for human entry.
  static Map<String, dynamic> localFields(InsuranceDocumentData extracted) => {
    'contractNumber': normalized(extracted.contractNumber),
    'insuranceNumber': normalized(extracted.contractNumber),
    'attestationNumber': normalized(extracted.insuranceNumber),
    'companyName': extracted.companyName,
    'insuredFullName': extracted.policyHolderName,
    'insuredAddress': extracted.insuredAddress,
    'contractType': extracted.policyType,
    'startDate': extracted.validFrom,
    'endDate': extracted.validTo,
    'vehicleRegistration': extracted.vehiclePlate,
    'vehicleSerialNumber': extracted.vin,
    'vehicleMake': extracted.vehicleBrand,
    'vehicleModelOrType': extracted.vehicleModel,
  };

  /// Transitional map for older consumers. New insurance scans use [adapt].
  static Map<String, dynamic> toLegacyMap(InsuranceOcrResponse response) {
    final adapted = adapt(response);
    final fields = adapted.fields;
    return {
      ...fields,
      'insuranceNumber': fields['contractNumber'],
      'policyHolderName': fields['insuredFullName'],
      'policyType': fields['contractType'],
      'validFrom': fields['startDate'],
      'validTo': fields['endDate'],
      'qualityScore': adapted.metadata.overallConfidence,
    };
  }

  static String? _firstNonEmpty(String? preferred, String? fallback) {
    return normalized(preferred) ?? normalized(fallback);
  }

  static String? normalized(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty || text.toLowerCase() == 'null' ? null : text;
  }

  static String uiText(Object? value) => normalized(value) ?? '';

  static bool hasMeaningfulExtraction(Map<String, dynamic> fields) {
    return fields.entries.any(
      (entry) =>
          entry.key != 'insuranceNumber' && normalized(entry.value) != null,
    );
  }
}
