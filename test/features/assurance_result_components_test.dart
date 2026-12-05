import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/widgets/app_text_input.dart';
import 'package:smart_constat/features/assurance/presentation/screens/assurance_result_screen.dart';

const _registrationVin = 'VF1ABCD3141592650';
const _differentVin = 'VF1ABCD3141592651';

class _InsuranceReviewSession extends AppSessionNotifier {
  _InsuranceReviewSession(
    this.ocrVin,
    this.registrationVin, {
    required this.plates,
  });

  final String? ocrVin;
  final String? registrationVin;
  final bool plates;
  InsuranceProfile? confirmed;

  @override
  AppSessionState build() {
    final now = DateTime(2026);
    return AppSessionState(
      currentUser: UserProfile(
        id: 'synthetic-owner',
        email: '',
        isEmailVerified: false,
        createdAt: now,
        updatedAt: now,
      ),
      activeConstat: Constat(
        id: 'synthetic-draft',
        userId: 'synthetic-owner',
        referenceNumber: '',
        status: ConstatStatus.draft,
        photoScanIds: const [],
        supportingDocumentScanIds: const [],
        isAutoFilled: false,
        createdAt: now,
        updatedAt: now,
        vehicleSnapshot: {
          'vin': registrationVin,
          if (plates) 'plateNumber': '103 TU 4321',
        },
        insuranceSnapshot: const {'vehicleSerialNumber': _registrationVin},
      ),
      activeScan: DocumentScan(
        id: 'synthetic-scan',
        userId: 'synthetic-owner',
        scanType: DocumentScanType.insurance,
        status: DocumentScanStatus.completed,
        source: 'gallery',
        createdAt: now,
        updatedAt: now,
        extractedData: {
          'contractNumber': 'SYN-0042',
          'companyName': 'CTAMA',
          'insuredFullName': 'PERSONNE TEST',
          'startDate': '2026-01-01',
          'endDate': '2026-12-31',
          'vehicleSerialNumber': ocrVin,
          if (plates) 'vehicleRegistration': '4321TU103',
        },
      ),
    );
  }

  @override
  Future<void> saveConfirmedConstatPartyAInsurance(
    InsuranceProfile profile,
  ) async {
    confirmed = profile;
  }
}

void main() {
  for (final scenario in [
    (
      name: 'concordant',
      ocr: 'vf1abcd3-141592650',
      registration: _registrationVin,
      message: 'Concordance par VIN',
      plates: false,
    ),
    (
      name: 'different',
      ocr: _differentVin,
      registration: _registrationVin,
      message: 'Incohérence entre la carte grise et l’assurance',
      plates: true,
    ),
    (
      name: 'absent on insurance',
      ocr: null,
      registration: _registrationVin,
      message: 'Vérification automatique impossible',
      plates: false,
    ),
    (
      name: 'absent on registration',
      ocr: _registrationVin,
      registration: null,
      message: 'Vérification automatique impossible',
      plates: false,
    ),
    (
      name: 'absent with matching plate',
      ocr: null,
      registration: _registrationVin,
      message: 'Concordance par immatriculation',
      plates: true,
    ),
  ]) {
    testWidgets('assurance review VIN ${scenario.name}', (tester) async {
      final session = _InsuranceReviewSession(
        scenario.ocr,
        scenario.registration,
        plates: scenario.plates,
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () => context.push('/review'),
                child: const Text('Ouvrir'),
              ),
            ),
          ),
          GoRoute(
            path: '/review',
            builder: (_, _) => const AssuranceResultScreen(
              origin: 'constatPartyA',
              existingFields: {'vehicleSerialNumber': _registrationVin},
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSessionProvider.overrideWith(() => session)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('Ouvrir'));
      await tester.pumpAndSettle();

      final vinField = find.byWidgetPredicate(
        (widget) =>
            widget is AppTextInput && widget.label == 'VIN de l’assurance',
      );
      final status = find.textContaining(scenario.message);
      if (scenario.name == 'different') {
        await tester.ensureVisible(status);
        expect(status, findsOneWidget);
        expect(find.text('Comparaison avec la carte grise'), findsOneWidget);
      } else {
        expect(status, findsNothing);
        expect(find.text('Comparaison avec la carte grise'), findsNothing);
      }
      if (scenario.name == 'different') {
        expect(vinField, findsOneWidget);
        expect(
          tester.widget<AppTextInput>(vinField).controller!.text,
          scenario.ocr,
        );
        expect(find.byType(AppTextInput), findsNWidgets(6));
      } else {
        expect(vinField, findsNothing);
        expect(find.byType(AppTextInput), findsNWidgets(5));
      }

      if (scenario.name != 'concordant') {
        expect(find.text('Concordance par VIN'), findsNothing);
      }

      expect(find.text('Immatriculation de l\u2019assurance'), findsNothing);

      expect(find.text('VIN \u2014 comparaison indisponible'), findsNothing);

      final confirm = find.text('Confirmer les informations');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      if (scenario.name == 'different') {
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(session.confirmed, isNull);
        await tester.tap(find.text('Revenir vérifier'));
        await tester.pumpAndSettle();
        expect(session.confirmed, isNull);
        await tester.ensureVisible(vinField);
        await tester.enterText(vinField, _registrationVin);
        await tester.pumpAndSettle();
        expect(find.text('Concordance par VIN'), findsOneWidget);
        await tester.ensureVisible(confirm);
        await tester.tap(confirm);
        await tester.pumpAndSettle();
      }
      expect(session.confirmed, isNotNull);
      expect(
        session.confirmed!.vehicleSerialNumber,
        scenario.ocr == null ? null : _registrationVin,
      );
      expect(find.text('Ouvrir'), findsOneWidget);
    });
  }

  test(
    'missing important fields require review without invented confidence',
    () {
      expect(
        insuranceFieldNeedsReview('insuredAddress', '', const {}),
        isFalse,
      );
      expect(insuranceFieldNeedsReview('endDate', '', const {}), isTrue);
      expect(
        insuranceFieldNeedsReview('engineCapacity', '', const {}),
        isFalse,
      );
      expect(
        insuranceFieldNeedsReview('companyName', 'CTAMA', const {
          'companyName': 0.45,
        }),
        isTrue,
      );
      expect(
        insuranceFieldNeedsReview('companyName', 'CTAMA', const {
          'companyName': 0.70,
        }),
        isFalse,
      );
    },
  );

  testWidgets('warning banner and low-confidence marker are visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              InsuranceOcrWarningBanner(),
              InsuranceLowConfidenceField(child: Text('Synthetic field')),
              InsuranceOcrConfidenceBanner(confidence: 0.65),
            ],
          ),
        ),
      ),
    );

    expect(
      find.text('Certaines informations nécessitent une vérification.'),
      findsOneWidget,
    );
    expect(find.text('À vérifier'), findsOneWidget);
    expect(find.textContaining('Confiance OCR moyenne'), findsOneWidget);
    expect(find.text('null'), findsNothing);
  });

  testWidgets('uncertain fields override a high overall confidence banner', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: InsuranceOcrConfidenceBanner(
            confidence: 0.95,
            needsFieldReview: true,
          ),
        ),
      ),
    );

    expect(find.textContaining('Vérification requise'), findsOneWidget);
    expect(find.textContaining('Confiance OCR bonne'), findsNothing);
  });
}
