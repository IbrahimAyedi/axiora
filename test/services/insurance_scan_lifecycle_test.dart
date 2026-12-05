import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/services/insurance_scan_lifecycle.dart';

void main() {
  group('InsuranceScanLifecycle', () {
    test('starting a new scan has no previous temporary OCR state', () {
      final previous = DocumentScan(
        id: 'old',
        userId: 'user',
        scanType: DocumentScanType.insurance,
        status: DocumentScanStatus.completed,
        source: 'camera',
        extractedData: const {'insuranceNumber': 'old-value'},
        errorMessage: 'old warning',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      expect(previous.extractedData, isNotNull);

      final fresh = InsuranceScanLifecycle.fresh(
        id: 'new',
        userId: 'user',
        source: 'camera',
        now: DateTime(2026, 2),
      );

      expect(fresh.status, DocumentScanStatus.pending);
      expect(fresh.extractedData, isNull);
      expect(fresh.ocrRawText, isNull);
      expect(fresh.errorMessage, isNull);
      expect(fresh.confidenceScore, isNull);
      expect(fresh.ocrWarnings, isEmpty);
      expect(fresh.fieldConfidence, isEmpty);
    });

    test('failed scan cannot reuse extracted values', () {
      final processing = DocumentScan(
        id: 'current',
        userId: 'user',
        scanType: DocumentScanType.insurance,
        status: DocumentScanStatus.processing,
        source: 'gallery',
        extractedData: const {'insuranceNumber': 'stale-value'},
        ocrRawText: 'stale OCR',
        confidenceScore: 0.9,
        qualityScore: 0.9,
        ocrWarnings: const ['old warning'],
        fieldConfidence: const {'companyName': 0.4},
        ocrEngine: 'temporary-engine',
        processingMs: 100,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );

      final failed = InsuranceScanLifecycle.failed(
        processing,
        error: 'empty extraction',
        now: DateTime(2026, 2),
      );

      expect(failed.status, DocumentScanStatus.failed);
      expect(failed.extractedData, isNull);
      expect(failed.ocrRawText, isNull);
      expect(failed.confidenceScore, isNull);
      expect(failed.qualityScore, isNull);
      expect(failed.ocrWarnings, isEmpty);
      expect(failed.fieldConfidence, isEmpty);
      expect(failed.ocrEngine, isNull);
      expect(failed.processingMs, isNull);
      expect(failed.errorMessage, 'empty extraction');
    });
  });
}
