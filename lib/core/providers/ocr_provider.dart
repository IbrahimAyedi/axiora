import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/document_ai_service.dart';
import '../services/ocr_service.dart';

/// Provider for OCR service (singleton)
final ocrServiceProvider = Provider<DocumentScanner>((ref) {
  const externalDemoVisionEnabled =
      bool.fromEnvironment('USE_EXTERNAL_DEMO_VISION');

  if (localVisionPilotEnabled || externalDemoVisionEnabled) {
    return ref.watch(documentAiServiceProvider);
  }
  final service = OcrService();
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});
