import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/services/insurance_ocr_service.dart';

void main() {
  test('Integration test against running backend', () async {
    debugPrint('Starting integration test...');
    ApiConfig.setMockValues({'OCR_API_BASE_URL': 'http://127.0.0.1:5050'});
    
    final service = InsuranceOcrService();
    final imagePath = 'test/fixtures/synthetic_insurance_document.jpg';
    final file = File(imagePath);
    
    expect(await file.exists(), isTrue, reason: 'Image not found: $imagePath');
    
    debugPrint('Sending request to backend...');
    final response = await service.extractInsurance(file);
    
    debugPrint('Response success: ${response.success}');
    debugPrint('Response documentType: ${response.documentType}');
    debugPrint('Fields object is non-null: ${response.fields != null}');
    if (response.fields != null) {
      debugPrint('Company Name: ${response.fields!.companyName}');
      debugPrint('Contract Number: ${response.fields!.contractNumber}');
    }
    debugPrint('Warnings: ${response.warnings}');
    debugPrint('Error: ${response.error}');
    
    expect(response.success, isTrue);
    expect(response.fields, isNotNull);
    
    ApiConfig.clearMockValues();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
