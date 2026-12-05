import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/insurance_ocr_response.dart';

void main() {
  group('InsuranceOcrResponse', () {
    test('fromJson parses correctly', () {
      final json = {
        'success': true,
        'document_type': 'insurance',
        'raw_text': 'some text',
        'confidence': 0.85,
        'warnings': ['warning 1'],
        'processing_ms': 120,
        'engine': 'nemotron-3.5-super-vl',
        'fields': {
          'companyName': 'STAR',
          'insuranceNumber': '123456',
          'startDate': '01/01/2026',
        },
      };

      final response = InsuranceOcrResponse.fromJson(json);

      expect(response.success, true);
      expect(response.documentType, 'insurance');
      expect(response.confidence, 0.85);
      expect(response.warnings.length, 1);
      expect(response.warnings[0], 'warning 1');
      expect(response.fields, isNotNull);
      expect(response.fields?.companyName, 'STAR');
      expect(response.fields?.insuranceNumber, '123456');
      expect(response.fields?.startDate, '01/01/2026');
    });

    test('fromJson handles null values gracefully', () {
      final json = {'success': false, 'error': 'Network failed'};

      final response = InsuranceOcrResponse.fromJson(json);

      expect(response.success, false);
      expect(response.error, 'Network failed');
      expect(response.fields, isNull);
      expect(response.warnings, isEmpty);
      expect(response.confidence, 0.0);
    });

    test('fromJson sanitizes empty and literal null field values', () {
      final response = InsuranceOcrResponse.fromJson({
        'success': true,
        'fields': {
          'contractType': 'null',
          'companyName': '   ',
          'contractNumber': '0012345',
        },
      });

      expect(response.fields?.contractType, isNull);
      expect(response.fields?.companyName, isNull);
      expect(response.fields?.contractNumber, '0012345');
    });

    test('parses all canonical fields and metadata separately', () {
      final canonical = <String, dynamic>{
        'contractNumber': '0012345',
        'attestationNumber': '0098765',
        'companyName': 'Synthetic Mutual',
        'companyCode': 'C01',
        'insuredFullName': 'TEST USER',
        'insuredAddress': 'TEST ADDRESS',
        'startDate': '2026-01-01',
        'endDate': '2026-12-31',
        'contractType': 'Tous risques',
        'usage': 'Private',
        'intermediaryNumber': '007',
        'classNumber': '03',
        'issueDate': '2025-12-30',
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
      final response = InsuranceOcrResponse.fromJson({
        'success': true,
        'raw_text': 'temporary',
        'overallConfidence': '0.72',
        'field_confidence': {'companyName': 0.66},
        'warnings': ['verify', null, 'null', ''],
        'processing_ms': '125',
        'fields': canonical,
      });

      expect(response.fields?.contractNumber, '0012345');
      expect(response.fields?.attestationNumber, '0098765');
      expect(response.fields?.remarks, 'Synthetic remark');
      expect(response.overallConfidence, 0.72);
      expect(response.fieldConfidence['companyName'], 0.66);
      expect(response.warnings, ['verify']);
      expect(response.processingMs, 125);
      expect(response.metadata.rawText, 'temporary');
    });
  });
}
