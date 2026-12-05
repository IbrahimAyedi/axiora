import '../models/document_scan.dart';

class InsuranceScanLifecycle {
  static DocumentScan fresh({
    required String id,
    required String userId,
    required String source,
    required DateTime now,
  }) {
    return DocumentScan(
      id: id,
      userId: userId,
      scanType: DocumentScanType.insurance,
      status: DocumentScanStatus.pending,
      source: source,
      notes: 'Assurance capture started from the document scan flow.',
      createdAt: now,
      updatedAt: now,
    );
  }

  static DocumentScan failed(
    DocumentScan scan, {
    required String error,
    required DateTime now,
  }) {
    return scan.copyWith(
      status: DocumentScanStatus.failed,
      ocrRawText: null,
      extractedData: null,
      confidenceScore: null,
      qualityScore: null,
      ocrWarnings: const [],
      fieldConfidence: const {},
      ocrEngine: null,
      processingMs: null,
      errorMessage: error,
      processedAt: now,
      updatedAt: now,
    );
  }
}
