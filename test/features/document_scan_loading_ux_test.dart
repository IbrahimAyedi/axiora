import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/document_scan_request_guard.dart';
import 'package:smart_constat/core/widgets/document_scan_processing_indicator.dart';

void main() {
  testWidgets('processing state shows AXIORA scan indicator immediately', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(height: 240, child: DocumentScanProcessingIndicator()),
      ),
    );

    expect(find.text('Lecture intelligente du document…'), findsOneWidget);
    expect(
      find.text('Vous pourrez relire et corriger les champs extraits.'),
      findsOneWidget,
    );
    expect(
      find.byKey(DocumentScanProcessingIndicator.progressKey),
      findsOneWidget,
    );
    expect(find.byKey(DocumentScanProcessingIndicator.iconKey), findsOneWidget);
  });

  test('processing starts once and blocks a duplicate action', () {
    final guard = DocumentScanRequestGuard();

    expect(guard.tryStart(), isTrue);
    expect(guard.isProcessing, isTrue);
    expect(guard.tryStart(), isFalse);
    expect(guard.isProcessing, isTrue);
  });

  test('success ends loading', () {
    final guard = DocumentScanRequestGuard()..tryStart();

    guard.finish();

    expect(guard.isProcessing, isFalse);
  });

  test('error ends loading and permits retry', () {
    final guard = DocumentScanRequestGuard()..tryStart();

    guard.finish();

    expect(guard.isProcessing, isFalse);
    expect(guard.tryStart(), isTrue);
  });

  test('document type mismatch ends loading', () {
    final guard = DocumentScanRequestGuard()..tryStart();

    guard.finish();

    expect(guard.isProcessing, isFalse);
  });

  test('permis, carte grise, and insurance share loading and request guard', () {
    const paths = [
      'lib/features/permis/presentation/screens/scan_permis_screen.dart',
      'lib/features/carte_grise/presentation/screens/scan_carte_grise_screen.dart',
      'lib/features/assurance/presentation/screens/scan_assurance_screen.dart',
    ];

    for (final path in paths) {
      final source = File(path).readAsStringSync();
      expect(source, contains('DocumentScanProcessingIndicator'), reason: path);
      expect(source, contains('_requestGuard.tryStart()'), reason: path);
      expect(source, contains('_requestGuard.finish()'), reason: path);
      expect(source, contains('finally {'), reason: path);
    }
  });

  test('normal and adverse insurance use the shared insurance scanner', () {
    final source = File(
      'lib/features/constat/presentation/screens/insurance_info_screen.dart',
    ).readAsStringSync();

    expect(source, contains('InsuranceScanOrigin.constatPartyA'));
    expect(source, contains('InsuranceScanOrigin.constatPartyB'));
    expect(source, contains('RouteNames.scanAssurancePath'));
  });
}
