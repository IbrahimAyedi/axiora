import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('external Vision routes to Document AI', () {
    final source = File(
      'lib/core/providers/ocr_provider.dart',
    ).readAsStringSync();

    expect(source, contains('USE_EXTERNAL_DEMO_VISION'));
    expect(
      source,
      contains('localVisionPilotEnabled || externalDemoVisionEnabled'),
    );
    expect(source, contains('return ref.watch(documentAiServiceProvider)'));
  });

  test(
    'both constat insurance buttons route to explicit Python scan origins',
    () {
      final source = File(
        'lib/features/constat/presentation/screens/insurance_info_screen.dart',
      ).readAsStringSync();

      expect(source, contains('InsuranceScanOrigin.constatPartyA'));
      expect(source, contains('InsuranceScanOrigin.constatPartyB'));
      expect(source, contains('RouteNames.scanAssurancePath'));
      expect(source, isNot(contains('ocrServiceProvider')));
      expect(source, isNot(contains('parseInsuranceDocument')));
      expect(source, isNot(contains('recognizeFromFile')));
    },
  );

  test(
    'active insurance scanner keeps the authenticated path and isolates local ML Kit',
    () {
      final source = File(
        'lib/features/assurance/presentation/screens/scan_assurance_screen.dart',
      ).readAsStringSync();

      expect(source, contains('ocrServiceProvider'));
      expect(source, contains('.readInsurance('));
      expect(source, contains('InsuranceOcrAdapter.adapt'));
      expect(source, contains('confirmConfiguredDocumentVision('));
      expect(
        source.indexOf('confirmConfiguredDocumentVision('),
        lessThan(source.indexOf('.readInsurance(')),
      );
      expect(source, contains('if (!mounted || !accepted) return;'));
      expect(source, isNot(contains('recognizeFromFile')));
    },
  );

  test('scan center routes insurance scans to the profile destination', () {
    final source = File(
      'lib/features/scan/presentation/screens/scan_screen.dart',
    ).readAsStringSync();

    expect(source, contains('InsuranceScanOrigin.profile.name'));
    expect(source, contains('RouteNames.scanAssurancePath'));
  });

  test(
    'confirmed insurance profiles are persisted before state is updated',
    () {
      final source = File(
        'lib/core/providers/app_session_provider.dart',
      ).readAsStringSync();

      expect(source, contains(".collection('profile')"));
      expect(source, contains(".doc('insurance')"));
      expect(source, contains('updatedProfile.toJson()'));
      expect(source, contains('SetOptions(merge: true)'));
    },
  );

  test('draft updates do not reconstruct insurance result routes', () {
    final router = File('lib/app/router/app_router.dart').readAsStringSync();
    final result = File(
      'lib/features/assurance/presentation/screens/assurance_result_screen.dart',
    ).readAsStringSync();
    final scanner = File(
      'lib/features/assurance/presentation/screens/scan_assurance_screen.dart',
    ).readAsStringSync();

    expect(router, contains('appSessionProvider.select'));
    expect(result, contains('context.pop(confirmed)'));
    expect(scanner, contains('context.pop(confirmed)'));
  });
  test('carte grise and permis use Vision with explicit consent', () {
    final carteGrise = File(
      'lib/features/carte_grise/presentation/screens/scan_carte_grise_screen.dart',
    ).readAsStringSync();
    final permis = File(
      'lib/features/permis/presentation/screens/scan_permis_screen.dart',
    ).readAsStringSync();

    expect(carteGrise, contains('.readVehicleRegistration('));
    expect(permis, contains('.readDriverLicense('));
    for (final source in [carteGrise, permis]) {
      expect(source, contains('ocrServiceProvider'));
      expect(source, contains('confirmConfiguredDocumentVision('));
      expect(source, contains('if (!mounted || !accepted) return;'));
      expect(
        source.indexOf('confirmConfiguredDocumentVision('),
        lessThan(source.lastIndexOf('.read(ocrServiceProvider)')),
      );
      expect(source, isNot(contains('recognizeFromFile')));
    }
  });
}
