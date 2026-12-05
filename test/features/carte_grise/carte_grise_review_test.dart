import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/app/router/app_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/providers/ocr_provider.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/widgets/app_text_input.dart';
import 'package:smart_constat/features/carte_grise/presentation/screens/carte_grise_result_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/vehicle_info_screen.dart';

import '../../support/local_backend_fixtures.dart';
import '../profile/profile_test_support.dart';

const _vehicleLabels = [
  'Immatriculation',
  'Marque',
  'Type constructeur',
  'VIN (Numéro de châssis)',
];
const _extractedValues = ['123 TU 4567', 'RENAULT', '204', 'VF1ABCD3141592650'];
const _correctedValues = [
  '321 TU 7654',
  'PEUGEOT',
  'BC204',
  'VF1ABCD3141592651',
];
const _confirmLabel = 'Confirmer et utiliser dans le formulaire Véhicule';

class _LocalSession extends AppSessionNotifier {
  _LocalSession({this.persist = false, this.draft});

  final bool persist;
  final Constat? draft;
  int confirmations = 0;

  @override
  AppSessionState build() {
    final now = DateTime(2026);
    return AppSessionState(
      activeConstat: draft,
      currentUser: UserProfile(
        id: 'mock-owner',
        email: '',
        isEmailVerified: false,
        mainVehicleProfileId: 'vehicle-1',
        createdAt: now,
        updatedAt: now,
      ),
      vehicleProfiles: [
        VehicleProfile(
          id: 'vehicle-1',
          userId: 'mock-owner',
          plateNumber: '111 TU 1111',
          brand: 'CITROËN',
          model: 'Modèle du profil',
          vin: 'VF1ABCD3141592652',
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.confirmed,
          createdAt: now,
          updatedAt: now,
        ),
      ],
    );
  }

  @override
  Future<void> saveConfirmedVehicleProfile() async {
    if (persist) await super.saveConfirmedVehicleProfile();
    confirmations++;
  }
}

class _FixtureOcr extends OcrService {
  @override
  Future<VehicleDocumentData> readVehicleRegistration(File image) async =>
      VehicleDocumentData(
        plateNumber: _extractedValues[0],
        brand: _extractedValues[1],
        manufacturerType: _extractedValues[2],
        vin: _extractedValues[3],
        ownerName: 'Titulaire fictif',
        model: 'Modèle extrait',
      );
}

Finder _input(String label) => find.byWidgetPredicate(
  (widget) => widget is AppTextInput && widget.label == label,
);

String _value(WidgetTester tester, String label) =>
    tester.widget<AppTextInput>(_input(label)).controller!.text;

Future<void> _checkAndConfirm(WidgetTester tester, {required bool edit}) async {
  expect(
    tester
        .widgetList<AppTextInput>(find.byType(AppTextInput))
        .map((field) => field.label),
    [..._vehicleLabels, 'Modèle commercial', 'Première mise en circulation'],
  );
  for (var i = 0; i < _vehicleLabels.length; i++) {
    final label = _vehicleLabels[i];
    expect(_value(tester, label), _extractedValues[i]);
    expect(tester.widget<AppTextInput>(_input(label)).readOnly, isFalse);
    if (edit) {
      await tester.ensureVisible(_input(label));
      await tester.enterText(_input(label), _correctedValues[i]);
    }
  }
  final confirm = find.text(_confirmLabel);
  await tester.ensureVisible(confirm);
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}

void _checkVehicleForm(WidgetTester tester, List<String> expected) {
  expect(find.byType(VehicleInfoScreen), findsOneWidget);
  for (final (index, label) in _vehicleLabels.indexed) {
    expect(_value(tester, label), expected[index]);
  }
}

Future<void> _openApp(
  WidgetTester tester,
  ProviderContainer container,
  String location, {
  bool useAppRouter = false,
}) async {
  final router = useAppRouter
      ? container.read(appRouterProvider)
      : GoRouter(
          initialLocation: location,
          routes: [
            GoRoute(
              path: RouteNames.vehicleInfoPath,
              builder: (_, state) => VehicleInfoScreen(
                initialManufacturerType: switch (state.extra) {
                  (manufacturerType: final String value) => value,
                  _ => null,
                },
              ),
            ),
            GoRoute(
              path: RouteNames.carteGriseResultPath,
              builder: (_, state) => CarteGriseResultScreen(
                existingFields: state.extra as Map<String, String>?,
              ),
            ),
            GoRoute(
              path: RouteNames.insuranceInfoPath,
              builder: (_, _) => const Scaffold(body: Text('Étape assurance')),
            ),
          ],
        );
  addTearDown(router.dispose);
  if (useAppRouter) router.go(location);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Constat transfers the four reviewed fields and preserves the legacy model',
    (tester) async {
      const local = LocalBackendConfig.enabled && LocalBackendConfig.isE2E;
      final api = local ? ProfileApi() : null;
      final cache = MemoryBox();
      final drafts = LocalDraftService(
        HiveLocalDraftStore(cache),
        files: HiveLocalDraftFileStorage(cache),
      );
      const album = MethodChannel('axiora/demo_album');
      const photoId = 'synthetic-registration';
      const photoName = 'synthetic-registration.jpg';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        album,
        (call) async => switch (call.method) {
          'listPhotos' => [
            {'id': photoId, 'name': photoName},
          ],
          'thumbnail' => null,
          'readPhoto' => photoName,
          _ => throw StateError(call.method),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(album, null));
      final container = ProviderContainer(
        overrides: [
          appSessionProvider.overrideWith(
            () => _LocalSession(
              draft: local ? decodeDraft(rawDraft(), 'mock-owner') : null,
            ),
          ),
          ocrServiceProvider.overrideWithValue(_FixtureOcr()),
          if (api != null) localBackendProvider.overrideWithValue(api.backend),
          localDraftServiceProvider.overrideWithValue(drafts),
        ],
      );
      addTearDown(container.dispose);
      await _openApp(tester, container, RouteNames.vehicleInfoPath);

      _checkVehicleForm(tester, [
        '111 TU 1111',
        'CITROËN',
        '',
        'VF1ABCD3141592652',
      ]);
      final scan = find.text('Carte grise');
      await tester.ensureVisible(scan);
      await tester.tap(scan);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choisir depuis la galerie'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(photoId)));
      if (const bool.fromEnvironment('USE_EXTERNAL_DEMO_VISION')) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.text('Analyser'));
      }
      await tester.pumpAndSettle();

      await _checkAndConfirm(tester, edit: true);
      _checkVehicleForm(tester, _correctedValues);
      final state = container.read(appSessionProvider);
      expect(state.mainVehicleProfile!.model, 'Modèle du profil');
      expect(state.activeScan!.extractedData!['ownerName'], 'Titulaire fictif');
      expect(state.activeScan!.extractedData!['model'], 'Modèle extrait');
      if (local) {
        final next = find.text("Continuer vers l'assurance");
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(find.text('Étape assurance'), findsOneWidget);
        final saved = drafts.inspectDraft('mock-owner').draft!.constat;
        expect(
          saved.officialForm.partyA.vehicleTypeOrModel,
          _correctedValues[2],
        );
        expect(saved.vehicleSnapshot?['model'], 'Modèle du profil');

        final reopened = ProviderContainer(
          overrides: [
            appSessionProvider.overrideWith(() => _LocalSession(draft: saved)),
          ],
        );
        addTearDown(reopened.dispose);
        await tester.pumpWidget(const SizedBox.shrink());
        await _openApp(tester, reopened, RouteNames.vehicleInfoPath);
        _checkVehicleForm(tester, _correctedValues);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'standalone review transfers extracted fields after one confirmation',
    (tester) async {
      const local = LocalBackendConfig.enabled && LocalBackendConfig.isE2E;
      final api = local ? ProfileApi() : null;
      if (api != null) {
        api.records['vehicle']!['model'] = 'Modèle du profil';
        api.transport.handler = (call) async {
          if (call.path == '/profiles/vehicle/vehicle-1/confirm') {
            return (200, {'profile': api.profile('vehicle')}, api.responseTag);
          }
          return api.respond(call);
        };
      }
      final container = ProviderContainer(
        overrides: [
          appSessionProvider.overrideWith(() => _LocalSession(persist: local)),
          if (api != null) localBackendProvider.overrideWithValue(api.backend),
        ],
      );
      addTearDown(container.dispose);
      if (local) {
        container.read(localAuthProvider.notifier).state = {
          'uid': 'mock-owner',
        };
      }
      final session =
          container.read(appSessionProvider.notifier) as _LocalSession;
      session.startCarteGriseScan(source: 'gallery');
      session.completeCarteGriseScan(
        plateNumber: _extractedValues[0],
        brand: _extractedValues[1],
        manufacturerType: _extractedValues[2],
        vin: _extractedValues[3],
        ownerName: '',
        model: 'Modèle extrait',
        registrationDate: '28/10/2020',
      );
      await _openApp(
        tester,
        container,
        RouteNames.carteGriseResultPath,
        useAppRouter: local,
      );

      await _checkAndConfirm(tester, edit: false);
      // The mocked HTTP transport still completes asynchronously on-device.
      for (
        var i = 0;
        i < 30 && _input(_vehicleLabels.last).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        session.confirmations,
        1,
        reason: api?.transport.calls
            .map((call) => '${call.method} ${call.path}')
            .join(', '),
      );
      await tester.pumpAndSettle();
      _checkVehicleForm(tester, _extractedValues);
      final persisted = container.read(appSessionProvider).mainVehicleProfile!;
      expect(persisted.model, 'Modèle extrait');
      expect(persisted.firstRegistrationDate, DateTime(2020, 10, 28));
      if (local) {
        expect(
          tester
              .widget<VehicleInfoScreen>(find.byType(VehicleInfoScreen))
              .editProfile,
          isTrue,
        );
        expect(api!.records['vehicle']!['vin'], _extractedValues[3]);
        expect(api.records['vehicle']!['model'], 'Modèle extrait');
        expect(api.records['vehicle']!['firstRegistrationDate'], '2020-10-28');
      }
      final state = container.read(appSessionProvider);
      expect(state.mainVehicleProfile!.vin, _extractedValues[3]);
      expect(state.activeScan!.extractedData!['model'], 'Modèle extrait');
      expect(tester.takeException(), isNull);
    },
  );
}
