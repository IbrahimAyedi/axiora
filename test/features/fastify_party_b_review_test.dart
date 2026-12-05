import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/driver_profile.dart';
import 'package:smart_constat/core/models/insurance_profile.dart';
import 'package:smart_constat/core/models/official_constat_form.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/models/vehicle_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/features/constat/presentation/screens/signature_capture_screen.dart';
import 'package:smart_constat/features/constat/presentation/widgets/form_drawing_pad.dart';
import 'package:smart_constat/features/history/presentation/screens/party_b_info_screen.dart';

class _ProfilesSession extends AppSessionNotifier {
  _ProfilesSession(this.fixture);

  final AppSessionState fixture;

  @override
  AppSessionState build() => fixture;

  @override
  Future<void> refreshLocalProfiles() async {}
}

class _UnusedJournal extends Fake implements Box<String> {}

class _PartyBBackend extends LocalBackend {
  _PartyBBackend() : super(Dio(), _UnusedJournal()) {
    owner = 'b';
  }

  final confirmations = <Json>[];

  @override
  Future<Json> partyView(String ownerUid, String constatId) async => {
    'id': constatId,
    'reference_number': 'REF',
    'status': 'submitted',
    'approval_status': 'pending',
    'party_b_uid': 'b',
    'party_b_impact_required': true,
    'current_revision': 1,
    'version': 5,
    'created_at': '2026-12-05T00:00:00.000Z',
    'updated_at': '2026-12-05T00:00:00.000Z',
    'official_form': {
      'party_b': {'initial_impact_x': .3, 'initial_impact_y': .4},
    },
  };

  @override
  Json? pendingPartyBConfirmation(String ownerUid, String constatId) => null;

  @override
  Future<Json> respondToConstat({
    required String ownerUid,
    required String constatId,
    required String decision,
    String? reason,
    String? idempotencyKey,
    Json? confirmation,
  }) async {
    expect((ownerUid, constatId, decision), ('a', 'constat', 'accepted'));
    confirmations.add(confirmation!);
    return {'approval_status': 'accepted'};
  }
}

void main() {
  final date = DateTime(2026, 12, 5);
  final user = UserProfile(
    id: 'b',
    email: 'b@example.test',
    isEmailVerified: true,
    createdAt: date,
    updatedAt: date,
    mainDriverProfileId: 'driver',
    mainVehicleProfileId: 'vehicle',
    mainInsuranceProfileId: 'policy',
  );
  final driver = DriverProfile(
    id: 'driver',
    userId: 'b',
    fullName: 'Conducteur B',
    licenseNumber: 'PERMIS-B',
    licenseIssueDate: DateTime(2024, 6, 19),
    phoneNumber: 'Téléphone B',
    isPrimary: true,
    verificationStatus: ProfileVerificationStatus.confirmed,
    createdAt: date,
    updatedAt: date,
  );
  final vehicle = VehicleProfile(
    id: 'vehicle',
    userId: 'b',
    plateNumber: 'PLAQUE-B',
    vin: 'VIN-B',
    brand: 'Marque B',
    model: 'Modèle B',
    ownerName: 'Propriétaire B',
    isPrimary: true,
    verificationStatus: ProfileVerificationStatus.confirmed,
    createdAt: date,
    updatedAt: date,
  );
  final insurance = InsuranceProfile(
    id: 'policy',
    userId: 'b',
    contractNumber: 'CONTRAT-B',
    companyName: 'Assureur B',
    insuredFullName: 'Titulaire B',
    startDate: DateTime(2025, 10, 28),
    endDate: DateTime(2026, 10, 28),
    isPrimary: true,
    verificationStatus: ProfileVerificationStatus.confirmed,
    createdAt: date,
    updatedAt: date,
  );
  final constat = Constat(
    id: 'constat',
    userId: 'a',
    referenceNumber: 'REF',
    status: ConstatStatus.submitted,
    approvalStatus: 'pending',
    approvalRequestedToUid: 'b',
    photoScanIds: const ['photo'],
    supportingDocumentScanIds: const [],
    isAutoFilled: true,
    createdAt: date,
    updatedAt: date,
    officialForm: OfficialConstatForm(
      partyA: const OfficialPartyForm(signature: [FormPoint(x: .1, y: .4)]),
      partyB: OfficialPartyForm(
        driverFullName: 'Déclaration initiale',
        insuranceValidTo: date,
        circumstanceIds: const ['PARKED'],
        initialImpact: const FormPoint(x: .3, y: .4),
      ),
    ),
  );
  final session = AppSessionState(
    currentUser: user,
    driverProfiles: [driver],
    vehicleProfiles: [vehicle],
    insuranceProfiles: [insurance],
  );

  testWidgets(
    'B reviews confirmed profiles and signs once without opening any scan',
    (tester) async {
      final backend = _PartyBBackend();
      addTearDown(() => backend.http.close());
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
            builder: (_, _) => const FastifyPartyBReviewScreen(
              constatId: 'constat',
              ownerUid: 'a',
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSessionProvider.overrideWith(() => _ProfilesSession(session)),
            localBackendProvider.overrideWithValue(backend),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('Ouvrir'));
      await tester.pumpAndSettle();
      expect(find.text('Numéro de permis · PERMIS-B'), findsOneWidget);
      expect(find.text('Immatriculation · PLAQUE-B'), findsOneWidget);
      expect(find.text('Titulaire du contrat · Titulaire B'), findsOneWidget);
      expect(find.text('Valide au · 2026-10-28'), findsOneWidget);
      expect(find.text('Point de choc B requis'), findsNothing);
      expect(find.textContaining('Numériser'), findsNothing);
      final confirm = find.text('Signer et confirmer');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.byType(SignatureCaptureScreen), findsOneWidget);
      expect(backend.confirmations, isEmpty);
      final canvas = find
          .descendant(
            of: find.byType(FormDrawingPad),
            matching: find.byType(CustomPaint),
          )
          .first;
      await tester.drag(canvas, const Offset(60, 20));
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('Ouvrir'), findsOneWidget);
      final request = backend.confirmations.single;
      expect(request['form'], containsPair('insurance_valid_to', '2026-10-28'));
      expect(request['form'], containsPair('initial_impact_x', .3));
      expect((request['form'] as Map)['signature'], isNotEmpty);
    },
  );

  test(
    'confirmed primary profiles fill the Party B review and retain accident data',
    () {
      final review = PartyBReview.forSession(constat, session)!;
      expect(review.values, containsPair('driver_full_name', 'Conducteur B'));
      expect(review.values, containsPair('license_number', 'PERMIS-B'));
      expect(review.values, containsPair('license_issue_date', '2024-06-19'));
      expect(review.values, containsPair('driverPhone', 'Téléphone B'));
      expect(review.values, containsPair('plate_number', 'PLAQUE-B'));
      expect(review.values, containsPair('ownerName', 'Propriétaire B'));
      expect(review.values, containsPair('vin', 'VIN-B'));
      expect(review.values, containsPair('insurance_number', 'CONTRAT-B'));
      expect(review.values, containsPair('policyHolderName', 'Titulaire B'));
      expect(review.values, containsPair('insurance_valid_from', '2025-10-28'));
      expect(review.values, containsPair('insurance_valid_to', '2026-10-28'));
      expect(review.official.circumstanceIds, ['PARKED']);
      expect(review.official.initialImpact?.x, .3);
      expect(constat.photoScanIds, ['photo']);
      expect(constat.officialForm.partyA.signature.single.x, .1);
    },
  );

  test(
    'foreign, non-primary and unconfirmed profiles supply no fallback values',
    () {
      final other = session.copyWith(
        driverProfiles: [driver.copyWith(userId: 'other')],
        vehicleProfiles: [vehicle.copyWith(id: 'other')],
        insuranceProfiles: [
          insurance.copyWith(
            verificationStatus: ProfileVerificationStatus.extracted,
          ),
        ],
      );
      expect(
        PartyBReview.forSession(constat, other)!.values.values,
        everyElement(isEmpty),
      );
      expect(
        PartyBReview.forSession(
          constat,
          session.copyWith(currentUser: user.copyWith(id: 'other')),
        ),
        isNull,
      );
    },
  );
}
