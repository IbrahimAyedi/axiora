import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/models/insurance_ocr_response.dart';
import 'package:smart_constat/core/services/insurance_ocr_adapter.dart';

void main() {
  test('local OCR never promotes an attestation or plate to the contract', () {
    final missing = InsuranceOcrAdapter.localFields(
      InsuranceDocumentData(
        insuranceNumber: 'ATT-123',
        vehiclePlate: 'PLATE-456',
      ),
    );
    expect(missing['contractNumber'], null);
    expect(missing['insuranceNumber'], null);
    expect(missing['attestationNumber'], 'ATT-123');
    final complete = InsuranceOcrAdapter.localFields(
      InsuranceDocumentData(
        contractNumber: '000AB-123',
        insuranceNumber: 'ATT-999',
        vehiclePlate: 'PLATE-888',
      ),
    );
    expect(complete['contractNumber'], '000AB-123');
    expect(complete['attestationNumber'], 'ATT-999');
  });
  test(
    'local contract parser never truncates a prefixed or formatted identifier to a numeric suffix',
    () {
      final parser = OcrService();
      InsuranceDocumentData parse(String line) => parser.parseInsuranceDocument(
        OcrTextResult(
          rawText: line,
          lines: [line],
          processedAt: DateTime(2026, 1, 1),
        ),
      );
      expect(
        parse('CONTRAT: ABC-123456789012').contractNumber,
        'ABC-123456789012',
      );
      expect(parse('CONTRAT: 123456789012').contractNumber, '123456789012');
    },
  );
  group('InsuranceOcrAdapter', () {
    test('maps every supported user field without dropping values', () {
      final fields = InsuranceOcrFields(
        contractNumber: '0012345',
        attestationNumber: '0098765',
        companyName: 'Synthetic Mutual',
        companyCode: 'C01',
        insuredFullName: 'TEST USER',
        insuredAddress: '1 TEST STREET',
        startDate: '2026-01-01',
        endDate: '2026-12-31',
        contractType: 'Tous risques',
        usage: 'Private',
        intermediaryNumber: '007',
        classNumber: '03',
        issueDate: '2025-12-30',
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
      );
      final adapted = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(success: true, fields: fields),
      );

      expect(adapted.fields.length, 27);
      expect(adapted.fields['contractNumber'], '0012345');
      expect(adapted.fields['attestationNumber'], '0098765');
      expect(adapted.fields['insuredFullName'], 'TEST USER');
      expect(adapted.fields['assistanceWhatsapp'], '22000000');
      expect(adapted.fields['remarks'], 'Synthetic remark');
    });

    test('contractNumber wins and legacy insuranceNumber is fallback-only', () {
      final preferred = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          fields: InsuranceOcrFields(
            contractNumber: '0012345',
            insuranceNumber: 'legacy-value',
          ),
        ),
      );
      final legacy = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          fields: InsuranceOcrFields(insuranceNumber: '0004321'),
        ),
      );
      expect(preferred.fields['contractNumber'], '0012345');
      expect(preferred.fields['insuranceNumber'], '0012345');
      expect(legacy.fields['contractNumber'], '0004321');
    });

    test('attestation never becomes contract and type never uses usage', () {
      final adapted = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          fields: InsuranceOcrFields(
            attestationNumber: '00998877',
            usage: 'Business',
          ),
        ),
      );
      expect(adapted.fields['contractNumber'], isNull);
      expect(adapted.fields['insuranceNumber'], isNull);
      expect(adapted.fields['attestationNumber'], '00998877');
      expect(adapted.fields['contractType'], isNull);
      expect(adapted.fields['usage'], 'Business');
    });

    test('VIN and registration remain separate', () {
      final adapted = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          fields: InsuranceOcrFields(
            vehicleSerialNumber: 'WVWZZZ1JZXW000001',
            vehicleRegistration: '100 TU 200',
          ),
        ),
      );
      expect(adapted.fields['vehicleSerialNumber'], 'WVWZZZ1JZXW000001');
      expect(adapted.fields['vehicleRegistration'], '100 TU 200');
    });

    test('metadata remains separate from official fields', () {
      final adapted = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          rawText: 'temporary raw text',
          confidence: 0.65,
          warnings: const ['verify'],
          fieldConfidence: const {'companyName': 0.55},
          fields: InsuranceOcrFields(companyName: 'Synthetic Mutual'),
        ),
      );
      expect(adapted.fields, isNot(contains('rawText')));
      expect(adapted.fields, isNot(contains('warnings')));
      expect(adapted.fields, isNot(contains('confidence')));
      expect(adapted.metadata.rawText, 'temporary raw text');
      expect(adapted.metadata.warnings, ['verify']);
      expect(adapted.metadata.fieldConfidence['companyName'], 0.55);
    });

    test('null-like values remain null internally and display empty', () {
      final adapted = InsuranceOcrAdapter.adapt(
        InsuranceOcrResponse(
          success: true,
          fields: InsuranceOcrFields(companyName: 'null', contractType: '  '),
        ),
      );
      expect(adapted.fields['companyName'], isNull);
      expect(InsuranceOcrAdapter.uiText(adapted.fields['companyName']), '');
      expect(
        InsuranceOcrAdapter.hasMeaningfulExtraction(adapted.fields),
        isFalse,
      );
    });
  });
}
