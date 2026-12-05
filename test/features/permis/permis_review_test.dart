import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/providers/ocr_provider.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/widgets/app_button.dart';
import 'package:smart_constat/features/constat/presentation/screens/driver_info_screen.dart';
import 'package:smart_constat/features/permis/presentation/screens/permis_result_screen.dart';
import 'package:smart_constat/features/permis/presentation/screens/scan_permis_screen.dart';

class _Session extends AppSessionNotifier {
  _Session(this.initial);

  final AppSessionState initial;
  int saves = 0;

  @override
  AppSessionState build() => initial;

  @override
  Future<void> saveConfirmedDriverProfile({bool attachToDraft = true}) async =>
      saves++;
}

class _DraftStore implements LocalDraftStore {
  final _values = <String, String>{};

  @override
  bool contains(String userId) => _values.containsKey(userId);

  @override
  String? read(String userId) => _values[userId];

  @override
  Future<void> write(String userId, String value) async =>
      _values[userId] = value;

  @override
  Future<void> delete(String userId) async => fail('Draft must be retained');
}

class _DraftFiles extends Fake implements LocalDraftFileStorage {}

class _RemoteDrafts extends Fake implements ConstatRemotePersistence {
  @override
  Future<void> saveConstat(Constat constat, {String? clientRequestId}) async {}
}

class _Vision extends Fake implements DocumentScanner {
  _Vision({required this.standalone});

  final bool standalone;

  @override
  Future<DriverLicenseData> readDriverLicense(File imageFile) async =>
      DriverLicenseData(
        fullName: 'PRÉNOM-FICTIF NOM-FICTIF',
        firstName: 'PRÉNOM-FICTIF',
        lastName: 'NOM-FICTIF',
        dateOfBirth: '1992-02-01',
        birthPlace: 'VILLE FICTIVE',
        issueDate: '2020-06-23',
        expiryDate: standalone ? '2030-06-23' : null,
        licenseNumber: standalone ? '01/999999' : null,
        nationalId: standalone ? '00009876' : null,
        category: 'B',
        confidence: 0.6,
        uncertainFields: {'birthPlace', if (!standalone) 'expiryDate'},
      );
}

void main() {
  const externalVision = bool.fromEnvironment('USE_EXTERNAL_DEMO_VISION');
  const album = MethodChannel('axiora/demo_album');
  const photoId = 'synthetic-permit';
  const confirm = 'Confirmer et utiliser dans le formulaire Conducteur';
  test(
    'permit route validates JSON extras without losing valid form fields',
    () {
      final extra = jsonDecode(
        '{"licenseNumber":"99/000000","issueDate":42,"other":"ignored"}',
      );
      expect(extra, isA<Map<String, dynamic>>());
      expect(extra, isNot(isA<Map<String, String>>()));
      expect(PermisResultScreen.fromRouteExtra(extra).existingDriverFields, {
        'licenseNumber': '99/000000',
      });
      expect(
        PermisResultScreen.fromRouteExtra(null).existingDriverFields,
        isNull,
      );
    },
  );

  for (final standalone in [false, true]) {
    testWidgets(
      '${standalone ? 'dedicated scanner' : 'Conducteur scan'} applies recovered fields',
      (tester) async {
        final now = DateTime(2026);
        final notifier = _Session(
          AppSessionState(
            currentUser: UserProfile(
              id: 'synthetic-user',
              email: 'driver@example.invalid',
              isEmailVerified: true,
              createdAt: now,
              updatedAt: now,
            ),
            activeConstat: Constat(
              id: 'synthetic-draft',
              userId: 'synthetic-user',
              referenceNumber: 'DRAFT-TEST',
              status: ConstatStatus.draft,
              photoScanIds: const [],
              supportingDocumentScanIds: const [],
              isAutoFilled: false,
              driverSnapshot: standalone
                  ? null
                  : const {
                      'nationalId': '00000000',
                      'address': 'Adresse de profil fictive',
                    },
              officialForm: standalone
                  ? const OfficialConstatForm()
                  : const OfficialConstatForm(
                      partyA: OfficialPartyForm(
                        driverAddress: 'Adresse officielle fictive',
                      ),
                    ),
              createdAt: now,
              updatedAt: now,
            ),
          ),
        );
        final drafts = LocalDraftService(_DraftStore(), files: _DraftFiles());
        final container = ProviderContainer(
          overrides: [
            appSessionProvider.overrideWith(() => notifier),
            ocrServiceProvider.overrideWithValue(
              _Vision(standalone: standalone),
            ),
            localDraftServiceProvider.overrideWithValue(drafts),
            constatRemotePersistenceProvider.overrideWithValue(_RemoteDrafts()),
          ],
        );
        addTearDown(container.dispose);
        final router = GoRouter(
          initialLocation: standalone
              ? RouteNames.scanPermisPath
              : RouteNames.driverInfoPath,
          routes: [
            GoRoute(
              path: RouteNames.scanPermisPath,
              builder: (_, _) => const ScanPermisScreen(),
            ),
            GoRoute(
              path: RouteNames.driverInfoPath,
              builder: (_, _) => const DriverInfoScreen(),
            ),
            GoRoute(
              path: RouteNames.permisResultPath,
              builder: (_, state) => PermisResultScreen.fromRouteExtra(
                jsonDecode(jsonEncode(state.extra)),
              ),
            ),
            GoRoute(
              path: RouteNames.vehicleInfoPath,
              builder: (_, _) => const Scaffold(body: Text('Étape véhicule')),
            ),
          ],
        );
        addTearDown(router.dispose);
        final messenger = tester.binding.defaultBinaryMessenger;
        var imagePath = 'synthetic.jpg';
        if (standalone) {
          final temp = Directory.systemTemp.createTempSync('permis_widget_');
          addTearDown(() => temp.deleteSync(recursive: true));
          final synthetic = img.Image(width: 480, height: 360);
          for (final pixel in synthetic) {
            final shade = (pixel.x ~/ 9 + pixel.y ~/ 9).isEven ? 60 : 190;
            pixel.setRgb(shade, shade, shade);
          }
          final file = File('${temp.path}/synthetic.png')
            ..writeAsBytesSync(img.encodePng(synthetic));
          imagePath = file.path;
        }
        messenger.setMockMethodCallHandler(
          album,
          (call) async => switch (call.method) {
            'listPhotos' => [
              {'id': photoId, 'name': 'synthetic.jpg'},
            ],
            'thumbnail' => null,
            'readPhoto' => imagePath,
            _ => throw StateError(call.method),
          },
        );
        addTearDown(() => messenger.setMockMethodCallHandler(album, null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        Finder field(String label) => find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.labelText == label,
        );
        String value(String label) =>
            tester.widget<TextField>(field(label)).controller!.text;

        Future<void> enter(String label, String text) async {
          await tester.ensureVisible(field(label));
          await tester.enterText(field(label), text);
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
        }

        Future<void> scan() async {
          if (standalone) {
            final next = find.widgetWithText(
              AppButton,
              "Continuer vers l'aperçu OCR",
              skipOffstage: false,
            );
            await tester.tap(find.text('Galerie'));
            await tester.pumpAndSettle();
            await tester.runAsync(() async {
              await tester.tap(find.byKey(const ValueKey(photoId)));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 400));
              for (
                var attempt = 0;
                attempt < 100 &&
                    tester.widget<AppButton>(next).onPressed == null;
                attempt++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
                await tester.pump();
              }
            });
            expect(tester.widget<AppButton>(next).onPressed, isNotNull);
            await tester.ensureVisible(next);
            await tester.pumpAndSettle();
            await tester.tap(next);
            if (externalVision) {
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 500));
              await tester.tap(find.text('Analyser'));
            }
            await tester.pumpAndSettle();
            return;
          }
          final card = find.text('Permis de conduire');
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          await tester.tap(card);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Choisir depuis la galerie'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey(photoId)));
          if (externalVision) {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 500));
            await tester.tap(find.text('Analyser'));
          }
          await tester.pumpAndSettle();
        }

        if (!standalone) {
          await enter('Numéro de permis', '99/000000');
        }
        await scan();
        final expectedLicense = standalone ? '01/999999' : '99/000000';
        final expectedCin = standalone ? '00009876' : '00000000';
        expect(find.text('Résultat de lecture du permis'), findsOneWidget);
        expect(value('Numéro de permis'), expectedLicense);
        expect(value('CIN'), expectedCin);
        expect(value('Nom'), 'NOM-FICTIF');
        expect(value('Catégories de permis'), 'B');
        expect(value('Date de délivrance'), '23/06/2020');
        expect(value('Date d’expiration'), standalone ? '23/06/2030' : isEmpty);
        expect(find.text('Lecture à vérifier.'), findsWidgets);
        expect(find.textContaining('Confiance OCR'), findsNothing);
        if (standalone) {
          expect(find.text('Lu sur cette image : 01/999999'), findsOneWidget);
        }
        expect(
          find.text('Diagnostic OCR (DEBUG)'),
          const bool.fromEnvironment('AXIORA_DEMO_MODE') ||
                  (LocalBackendConfig.enabled && LocalBackendConfig.isE2E)
              ? findsNothing
              : findsOneWidget,
        );
        expect(container.read(appSessionProvider).mainDriverProfile, isNull);

        if (!standalone) {
          expect(find.text('Valeur existante conservée.'), findsNWidgets(2));
          expect(find.text('Champ manquant dans la lecture.'), findsWidgets);
          final retake = find.text('Reprendre la photo');
          await tester.ensureVisible(retake);
          await tester.tap(retake);
          await tester.pumpAndSettle();
          expect(value('Nom complet'), isEmpty);
          expect(value('Numéro de permis'), expectedLicense);
          expect(field('Adresse du conducteur'), findsNothing);
          expect(notifier.saves, 0);
          await scan();
        }
        await enter('Nom', 'NOM-CORRIGÉ');
        if (!standalone) await enter('Date d’expiration', '23/06/2030');
        final button = find.text(confirm);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text('Résultat de lecture du permis'), findsNothing);
        expect(value('Nom complet'), 'NOM-CORRIGÉ PRÉNOM-FICTIF');
        expect(value('Numéro de permis'), expectedLicense);
        expect(value('CIN / Carte nationale'), expectedCin);
        expect(value('Date de délivrance du permis'), '2020-06-23');
        expect(field('Adresse du conducteur'), findsNothing);
        expect(notifier.saves, 1);

        final state = container.read(appSessionProvider);
        expect(state.activeConstat?.driverSnapshot?['lastName'], 'NOM-CORRIGÉ');
        expect(
          state.activeConstat?.driverSnapshot?['firstName'],
          'PRÉNOM-FICTIF',
        );
        expect(
          state.activeConstat?.officialForm.partyA.driverLastName,
          'NOM-CORRIGÉ',
        );
        expect(state.mainDriverProfile?.birthPlace, 'VILLE FICTIVE');
        expect(state.mainDriverProfile?.dateOfBirth, DateTime(1992, 2));
        expect(
          state.mainDriverProfile?.licenseExpiryDate,
          DateTime(2030, 6, 23),
        );
        expect(state.mainDriverProfile?.licenseCategory, 'B');

        final next = find.text('Continuer vers le véhicule');
        await tester.ensureVisible(next);
        await tester.pumpAndSettle();
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(find.text('Étape véhicule'), findsOneWidget);
        final driver = container
            .read(appSessionProvider)
            .activeConstat!
            .officialForm
            .partyA;
        expect(driver.driverFirstName, 'PRÉNOM-FICTIF');
        expect(driver.driverLastName, 'NOM-CORRIGÉ');
        final expectedAddress = standalone ? '' : 'Adresse officielle fictive';
        expect(driver.driverAddress, expectedAddress);
        final restored = drafts.getDraft('synthetic-user')!;
        expect(restored.constat.driverSnapshot?['lastName'], 'NOM-CORRIGÉ');
        expect(restored.constat.driverSnapshot?['licenseCategory'], 'B');
        expect(restored.scans.single.extractedData?['lastName'], 'NOM-CORRIGÉ');
        expect(
          restored.scans.single.extractedData?['expiryDate'],
          '23/06/2030',
        );
        expect(
          restored.constat.officialForm.partyA.driverAddress,
          expectedAddress,
        );
        expect(
          restored.constat.driverSnapshot?['address'],
          standalone ? null : 'Adresse de profil fictive',
        );

        await notifier.openLocalBackendDraft(
          notifier.initial.activeConstat!.copyWith(notes: 'Version serveur'),
        );
        router.go(RouteNames.driverInfoPath);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(value('Nom complet'), 'NOM-CORRIGÉ PRÉNOM-FICTIF');
        expect(value('Numéro de permis'), expectedLicense);
        expect(value('CIN / Carte nationale'), expectedCin);
        expect(field('Adresse du conducteur'), findsNothing);
      },
    );
  }
}
