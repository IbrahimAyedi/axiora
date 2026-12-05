class InsuranceOcrResponse {
  final bool success;
  final String? documentType;
  final String? rawText;
  final InsuranceOcrFields? fields;
  final double confidence;
  final List<String> warnings;
  final int? processingMs;
  final String? engine;
  final String? error;
  final String? errorCode;
  final Map<String, double> fieldConfidence;

  InsuranceOcrResponse({
    required this.success,
    this.documentType,
    this.rawText,
    this.fields,
    this.confidence = 0.0,
    this.warnings = const [],
    this.processingMs,
    this.engine,
    this.error,
    this.errorCode,
    this.fieldConfidence = const {},
  });

  double get overallConfidence => confidence;

  InsuranceOcrMetadata get metadata => InsuranceOcrMetadata(
    warnings: warnings,
    overallConfidence: confidence,
    fieldConfidence: fieldConfidence,
    rawText: rawText,
    engine: engine,
    processingMs: processingMs,
  );

  factory InsuranceOcrResponse.fromJson(Map<String, dynamic> json) {
    // Confidence can be numeric or a numeric string.
    double parseConfidence(dynamic value) {
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString() ?? '') ?? 0.0;
    }

    // Warnings can be null, missing, or list of strings
    List<String> parseWarnings(dynamic value) {
      if (value is List) {
        return value
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty && e.toLowerCase() != 'null')
            .toList(growable: false);
      }
      return [];
    }

    Map<String, double> parseFieldConfidence(dynamic value) {
      if (value is! Map) return const {};
      final result = <String, double>{};
      for (final entry in value.entries) {
        final parsed = parseConfidence(entry.value);
        if (parsed >= 0 && parsed <= 1) {
          result[entry.key.toString()] = parsed;
        }
      }
      return Map<String, double>.unmodifiable(result);
    }

    int? parseProcessingMs(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.round();
      return int.tryParse(value?.toString() ?? '');
    }

    return InsuranceOcrResponse(
      success: json['success'] as bool? ?? false,
      documentType: json['document_type'] as String?,
      rawText: json['raw_text'] as String?,
      fields: json['fields'] != null
          ? InsuranceOcrFields.fromJson(json['fields'] as Map<String, dynamic>)
          : null,
      confidence: parseConfidence(
        json['overallConfidence'] ??
            json['overall_confidence'] ??
            json['confidence'],
      ),
      warnings: parseWarnings(json['warnings']),
      fieldConfidence: parseFieldConfidence(
        json['fieldConfidence'] ?? json['field_confidence'],
      ),
      processingMs: parseProcessingMs(
        json['processingTime'] ?? json['processing_ms'],
      ),
      engine: json['engine'] as String?,
      error: json['error'] as String?,
      errorCode: json['code'] as String?,
    );
  }
}

class InsuranceOcrMetadata {
  const InsuranceOcrMetadata({
    this.warnings = const [],
    this.overallConfidence = 0,
    this.fieldConfidence = const {},
    this.rawText,
    this.engine,
    this.processingMs,
  });

  final List<String> warnings;
  final double overallConfidence;
  final Map<String, double> fieldConfidence;
  final String? rawText;
  final String? engine;
  final int? processingMs;
}

class InsuranceOcrFields {
  final String? companyName;
  final String? companyCode;
  final String? contractNumber;
  final String? insuranceNumber;
  final String? attestationNumber;
  final String? intermediaryNumber;
  final String? classNumber;
  final String? insuredFullName;
  final String? insuredAddress;
  final String? startDate;
  final String? endDate;
  final String? issueDate;
  final String? issueTime;
  final String? issuePlace;
  final String? vehicleMake;
  final String? vehicleModelOrType;
  final String? vehicleSerialNumber;
  final String? vehicleRegistration;
  final String? fiscalPower;
  final String? engineCapacity;
  final String? usage;
  final String? contractType;
  final String? agency;
  final String? assistanceName;
  final String? assistancePhone;
  final String? assistanceWhatsapp;
  final String? remarks;

  InsuranceOcrFields({
    this.companyName,
    this.companyCode,
    this.contractNumber,
    this.insuranceNumber,
    this.attestationNumber,
    this.intermediaryNumber,
    this.classNumber,
    this.insuredFullName,
    this.insuredAddress,
    this.startDate,
    this.endDate,
    this.issueDate,
    this.issueTime,
    this.issuePlace,
    this.vehicleMake,
    this.vehicleModelOrType,
    this.vehicleSerialNumber,
    this.vehicleRegistration,
    this.fiscalPower,
    this.engineCapacity,
    this.usage,
    this.contractType,
    this.agency,
    this.assistanceName,
    this.assistancePhone,
    this.assistanceWhatsapp,
    this.remarks,
  });

  factory InsuranceOcrFields.fromJson(Map<String, dynamic> json) {
    String? getString(String key) {
      final val = json[key];
      if (val == null) return null;
      final text = val.toString().trim();
      if (text.isEmpty || text.toLowerCase() == 'null') return null;
      return text;
    }

    return InsuranceOcrFields(
      companyName: getString('companyName'),
      companyCode: getString('companyCode'),
      contractNumber: getString('contractNumber'),
      insuranceNumber: getString('insuranceNumber'),
      attestationNumber: getString('attestationNumber'),
      intermediaryNumber: getString('intermediaryNumber'),
      classNumber: getString('classNumber'),
      insuredFullName: getString('insuredFullName'),
      insuredAddress: getString('insuredAddress'),
      startDate: getString('startDate'),
      endDate: getString('endDate'),
      issueDate: getString('issueDate'),
      issueTime: getString('issueTime'),
      issuePlace: getString('issuePlace'),
      vehicleMake: getString('vehicleMake'),
      vehicleModelOrType: getString('vehicleModelOrType'),
      vehicleSerialNumber: getString('vehicleSerialNumber'),
      vehicleRegistration: getString('vehicleRegistration'),
      fiscalPower: getString('fiscalPower'),
      engineCapacity: getString('engineCapacity'),
      usage: getString('usage'),
      contractType: getString('contractType'),
      agency: getString('agency'),
      assistanceName: getString('assistanceName'),
      assistancePhone: getString('assistancePhone'),
      assistanceWhatsapp: getString('assistanceWhatsapp'),
      remarks: getString('remarks'),
    );
  }
}
