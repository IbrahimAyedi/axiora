import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_constat/app/app.dart';
import 'package:smart_constat/app/router/app_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/widgets/app_button.dart';
import 'package:smart_constat/features/constat/domain/models/reconstruction_scene.dart';
import 'package:smart_constat/features/constat/presentation/screens/signature_capture_screen.dart';
import 'package:smart_constat/features/constat/presentation/widgets/reconstruction/reconstruction_canvas.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/core/widgets/app_page_scaffold.dart';
import 'package:smart_constat/core/widgets/app_text_input.dart';
import 'package:smart_constat/features/constat/presentation/widgets/form_drawing_pad.dart';
import 'package:smart_constat/features/history/presentation/screens/constat_detail_screen.dart';

import '../../support/local_backend_fixtures.dart';
import '../profile/profile_test_support.dart';

class _DraftFiles extends Fake implements LocalDraftFileStorage {
  @override
  Future<void> clearDraftFiles({
    required String userId,
    required String constatId,
  }) async {}
}

void merge(Json current, Json patch) {
  for (final entry in patch.entries) {
    final before = current[entry.key];
    final after = entry.value;
    if (before is Json && after is Json) {
      merge(before, after);
    } else {
      current[entry.key] = after;
    }
  }
}

void main() {
  for (final width in [320.0, 360.0, 393.0, 412.0, 520.0]) {
    testWidgets(
      'local route, forms, recovery and signed submission at $width',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 851);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        final api = ProfileApi();
        final savedDriverAddress = width <= 360 ? 'Adresse historique' : null;
        api.records['driver']!['address'] = savedDriverAddress;
        final cache = MemoryBox();
        final drafts = LocalDraftService(
          HiveLocalDraftStore(cache),
          files: _DraftFiles(),
        );
        final raw = rawDraft()
          ..['id'] = 'test-draft-unique-id'
          ..['accident_at'] = '2026-11-01T11:00:00Z'
          ..['version'] = 1
          ..['current_revision'] = 0;
        final official = <String, dynamic>{};
        raw['official_form'] = official;
        official['party_a'] = <String, dynamic>{};
        official['party_b'] = <String, dynamic>{};
        final captures = <String, dynamic>{};
        raw['party_a_profiles'] = captures;
        var created = false;
        var version = 1;
        var submits = 0;
        final deferred = width <= 360;
        api.transport.handler = (request) async {
          if (request.path.startsWith('/profiles')) {
            if (request.path.endsWith('/confirm')) {
              final kind = request.path.split('/')[2];
              return (200, {'profile': api.profile(kind)}, api.responseTag);
            }
            return api.respond(request);
          }
          if (request.path.startsWith('/constats?')) {
            return (
              200,
              <String, dynamic>{
                'constats': [
                  if (created) {'id': raw['id']},
                ],
              },
              null,
            );
          }
          final path = '/constats/${raw['id']}';
          if (request.path == '/constats' && request.method == 'POST') {
            expect(created, isFalse);
            created = true;
            return (201, <String, dynamic>{'constat': raw}, '"draft-$version"');
          }
          if (request.path == '$path/recapture') {
            final kind = (request.data as Json)['kind'] as String;
            captures['${kind}_profile_id'] = api.selected[kind];
            captures['${kind}_snapshot'] = api.profile(kind);
            raw['is_auto_filled'] = true;
            version++;
          } else if (request.path == path && request.method == 'PATCH') {
            expect(request.headers['if-match'], '"draft-$version"');
            final patch = request.data as Json;
            if (((patch['official_form'] as Json?)?['party_a']
                    as Json?)?['signature'] ==
                null) {
              (official['party_a'] as Json)['signature'] = [];
            }
            merge(raw, patch);
            version++;
          } else if (request.path == '$path/submit') {
            submits++;
            final confirmation = request.data as Json;
            expect(confirmation['expectedVersion'], version);
            expect(confirmation['signature'], isNotEmpty);
            final number = (official['party_b'] as Json)['insurance_number'];
            if (number == 'CONTRAT-B-42') {
              return (
                409,
                <String, dynamic>{
                  'error': 'Party B could not be securely associated',
                  'code': 'PARTY_B_CONTRACT_IS_OWNED_BY_A',
                },
                null,
              );
            }
            expect(number, 'CONTRAT-B-ACTIF');
            (official['party_a'] as Json)['signature'] =
                confirmation['signature'];
            raw.addAll({
              'status': 'submitted',
              'approval_status': deferred ? 'none' : 'pending',
              'party_b_uid': deferred ? null : 'party-b',
              'submitted_at': '2026-11-09T11:00:00Z',
            });
            return (
              200,
              <String, dynamic>{
                for (final field in [
                  'id',
                  'status',
                  'approval_status',
                  'party_b_uid',
                  'submitted_at',
                ])
                  field: raw[field],
              },
              null,
            );
          } else if (request.path != path) {
            throw StateError(
              'Unexpected test request ${request.method} ${request.path}',
            );
          }
          raw['version'] = version;
          return (200, <String, dynamic>{'constat': raw}, '"draft-$version"');
        };
        ProviderContainer makeSession() {
          final container = ProviderContainer(
            overrides: [
              localBackendProvider.overrideWithValue(api.backend),
              localDraftServiceProvider.overrideWithValue(drafts),
            ],
          );
          container.read(localAuthProvider.notifier).state = {
            'uid': 'mock-owner',
          };
          return container;
        }

        var container = makeSession();
        var router = container.read(appRouterProvider);
        Future<void> show(String path) async {
          router.go(path);
          await tester.pumpWidget(
            UncontrolledProviderScope(container: container, child: const App()),
          );
          await tester.pumpAndSettle();
        }

        Future<void> reveal(Finder target) async {
          await Scrollable.ensureVisible(tester.element(target), alignment: .5);
          await tester.pumpAndSettle();
        }

        Future<void> tap(String text) async {
          final target = find.text(text);
          await reveal(target);
          if (target.hitTestable().evaluate().isEmpty) {
            await tester.pump(const Duration(seconds: 5));
            await tester.pumpAndSettle();
          }
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        Future<void> type(String label, String value) async {
          final target = find
              .descendant(
                of: find.byWidgetPredicate(
                  (w) => w is AppTextInput && w.label == label,
                ),
                matching: find.byType(TextFormField),
              )
              .first;
          await reveal(target);
          await tester.enterText(target, value);
          await tester.pump();
        }

        void stage(String path, {int? step}) {
          expect(
            router.routerDelegate.currentConfiguration.last.matchedLocation,
            path,
          );
          if (step != null) {
            final scaffold = tester.widget<AppPageScaffold>(
              find.byType(AppPageScaffold),
            );
            expect(scaffold.currentStep, step);
            expect(scaffold.totalSteps, 9);
          }
          expect(find.text('Action indisponible'), findsNothing);
          expect(tester.takeException(), isNull);
        }

        Future<void> draw(Finder pad) async {
          final canvas = find
              .descendant(of: pad, matching: find.byType(CustomPaint))
              .first;
          await reveal(canvas);
          await tester.drag(canvas.hitTestable(), const Offset(48, 2));
          await tester.pumpAndSettle();
        }

        Future<void> dismissMessages() async {
          final page = tester.element(find.byType(AppPageScaffold));
          ScaffoldMessenger.of(page).clearSnackBars();
          await tester.pumpAndSettle();
        }

        Future<void> addSignature() async {
          await tap('Ajouter ma signature');
          expect(find.byType(SignatureCaptureScreen), findsOneWidget);
          final validate = find.widgetWithText(
            AppButton,
            'Valider ma signature',
          );
          expect(tester.widget<AppButton>(validate).onPressed, isNull);
          await draw(find.byType(FormDrawingPad));
          expect(tester.widget<AppButton>(validate).onPressed, isNotNull);
          await tap('Valider ma signature');
          expect(find.byType(SignaturePreview), findsOneWidget);
          expect(find.byType(FormDrawingPad), findsNothing);
        }

        try {
          await show(RouteNames.constatIntroPath);
          stage(RouteNames.constatIntroPath, step: 1);
          await tap('Commencer le constat');
          stage(RouteNames.accidentInfoPath, step: 2);
          await tap('Continuer vers le conducteur');
          stage(RouteNames.accidentInfoPath, step: 2);
          final location = find.byWidgetPredicate(
            (w) =>
                w is TextField &&
                w.decoration?.hintText == 'ex. Tunis - Centre-ville',
          );
          final description = find.byWidgetPredicate(
            (w) =>
                w is TextField &&
                (w.decoration?.hintText?.startsWith('ex. Accident') ?? false),
          );
          await reveal(location);
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pumpAndSettle();
          await tester.enterText(location, 'Tunis');
          await reveal(description);
          await tester.enterText(description, 'Collision à un carrefour.');
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          const ml = MethodChannel('google_mlkit_entity_extractor');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ml, (
            call,
          ) async {
            if (call.method == 'nlp#startEntityExtractor') {
              throw PlatformException(code: 'model_unavailable');
            }
            return null;
          });
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(ml, null),
          );
          await tap('Analyser les détails');
          expect(
            find.textContaining('Analyse ML Kit indisponible'),
            findsOneWidget,
          );
          await tap('Continuer vers le conducteur');
          stage(RouteNames.driverInfoPath, step: 3);
          expect(find.text('Adresse du conducteur'), findsNothing);
          await type('Date de délivrance du permis', '01/02/2020');
          await tap('Continuer vers le véhicule');
          stage(RouteNames.vehicleInfoPath, step: 4);
          await tap('Retour aux informations conducteur');
          stage(RouteNames.driverInfoPath, step: 3);
          await tap('Continuer vers le véhicule');
          await type('Type constructeur', '204');
          await tap("Continuer vers l'assurance");
          stage(RouteNames.insuranceInfoPath, step: 5);
          expect(api.records['driver']!['address'], savedDriverAddress);
          final saved = drafts.getDraft('mock-owner')!.constat;
          expect(saved.driverSnapshot?['address'], savedDriverAddress);
          expect(
            saved.officialForm.partyA.driverAddress,
            savedDriverAddress ?? '',
          );
          expect(find.text('Adresse de l’assuré'), findsNothing);
          await type('Téléphone de l’assuré', '22123456');
          await type('Début de validité', '01/01/2026');
          await type('Fin de validité', '01/01/2027');
          await type('Numéro de contrat d’assurance B', 'CONTRAT-B-42');
          await tap('Continuer vers les photos et dégâts');
          stage(RouteNames.photosDamagePath, step: 6);
          expect(find.text('Point de choc et croquis'), findsNothing);
          expect(find.byType(FormDrawingPad), findsNothing);
          await tap('Continuer vers la reconstitution');
          stage(RouteNames.accidentReconstructionPath, step: 7);
          await tap('Valider la reconstitution');
          expect(find.text('Ajoutez le véhicule A.'), findsOneWidget);
          await dismissMessages();
          await tap('Modèles');
          await tap('Collision arrière');
          await tap('Placer le choc A');
          final canvas = find.byType(ReconstructionCanvas);
          final board = tester.getRect(canvas);
          await tester.tapAt(
            board.topLeft + Offset(board.width * .45, board.height * .58),
          );
          await tester.pumpAndSettle();
          await tap('Retour aux photos et dégâts');
          stage(RouteNames.photosDamagePath, step: 6);
          await tap('Continuer vers la reconstitution');
          stage(RouteNames.accidentReconstructionPath, step: 7);
          expect(find.text('Déplacer le choc A'), findsOneWidget);
          await tap('Valider la reconstitution');
          stage(RouteNames.constatReviewPath, step: 8);
          expect(find.byType(ReconstructionPreview), findsOneWidget);
          final sentSketch = (official['sketch'] as List).toList();
          expect(sentSketch, isNotEmpty);
          expect(official.containsKey('reconstruction'), isFalse);
          expect((official['party_a'] as Json)['initial_impact_x'], isA<num>());
          await tap('Modifier la reconstitution');
          stage(RouteNames.accidentReconstructionPath, step: 7);
          final restoredBoard = tester.getRect(canvas);
          await tester.dragFrom(
            restoredBoard.topLeft +
                Offset(restoredBoard.width * .39, restoredBoard.height * .58),
            const Offset(0, -32),
          );
          await tester.pumpAndSettle();
          await tap('Valider la reconstitution');
          stage(RouteNames.constatReviewPath, step: 8);
          expect(official['sketch'], isNot(equals(sentSketch)));
          await tap('Continuer vers la signature');
          stage(RouteNames.constatSignaturePath, step: 9);
          await dismissMessages();
          await tap('Soumettre la déclaration');
          expect(submits, 0);
          expect(
            find.text('La signature du conducteur A est requise.'),
            findsOneWidget,
          );
          await dismissMessages();
          await type('Nom du signataire', 'Test Driver');
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await addSignature();
          await tap('Soumettre la déclaration');
          expect(submits, 0);
          expect(find.textContaining('Confirmez l’exactitude'), findsOneWidget);
          await dismissMessages();
          await tap('Je confirme que les informations fournies sont exactes');
          expect(
            tester
                .widget<CheckboxListTile>(find.byType(CheckboxListTile))
                .value,
            isTrue,
          );
          final signatureBeforeEdit = tester
              .widget<SignaturePreview>(find.byType(SignaturePreview))
              .points;
          await tap('Modifier ma signature');
          await tap('Effacer');
          await tap('Annuler');
          expect(
            tester
                .widget<SignaturePreview>(find.byType(SignaturePreview))
                .points,
            signatureBeforeEdit,
          );
          expect(
            tester
                .widget<CheckboxListTile>(find.byType(CheckboxListTile))
                .value,
            isTrue,
          );
          await tap('Modifier ma signature');
          await tap('Effacer');
          await draw(find.byType(FormDrawingPad));
          await tap('Valider ma signature');
          expect(
            tester
                .widget<CheckboxListTile>(find.byType(CheckboxListTile))
                .value,
            isFalse,
          );
          await tap('Je confirme que les informations fournies sont exactes');
          await tap('Soumettre la déclaration');
          expect(
            submits,
            1,
            reason:
                '${tester.widgetList<Text>(find.descendant(of: find.byType(SnackBar), matching: find.byType(Text))).map((text) => text.data).toList()} '
                '${api.transport.calls.map((request) => request.path).toList()}',
          );
          expect(
            find.textContaining('Le contrat de la partie B'),
            findsOneWidget,
          );
          expect(
            drafts
                .getDraft('mock-owner')!
                .constat
                .officialForm
                .partyB
                .insuranceNumber,
            'CONTRAT-B-42',
          );
          await dismissMessages();
          await tap('Retour à la vérification');
          stage(RouteNames.constatReviewPath, step: 8);
          await tap('Retour à la reconstitution');
          stage(RouteNames.accidentReconstructionPath, step: 7);
          await tap('Retour aux photos et dégâts');
          stage(RouteNames.photosDamagePath, step: 6);
          await tap('Retour aux informations assurance');
          stage(RouteNames.insuranceInfoPath, step: 5);
          await type('Numéro de contrat d’assurance B', 'CONTRAT-B-ACTIF');
          await tap('Continuer vers les photos et dégâts');
          stage(RouteNames.photosDamagePath, step: 6);
          expect(
            (official['party_b'] as Json)['insurance_number'],
            'CONTRAT-B-ACTIF',
          );

          await tester.pumpWidget(const SizedBox.shrink());
          router.dispose();
          container.dispose();
          container = makeSession();
          router = container.read(appRouterProvider);
          await show(RouteNames.constatIntroPath);
          await tap('Commencer le constat');
          if (find.text('Reprendre').evaluate().isNotEmpty) {
            await tap('Reprendre');
          }
          stage(RouteNames.accidentInfoPath, step: 2);
          expect(tester.widget<TextField>(location).controller!.text, 'Tunis');
          expect(
            container
                .read(appSessionProvider)
                .activeConstat!
                .officialForm
                .sketch,
            isNotEmpty,
          );
          final restored = container
              .read(appSessionProvider)
              .activeConstat!
              .officialForm;
          expect(restored.reconstruction!.validated, isTrue);
          expect(
            restored.reconstruction!.vehicle(ReconstructionKind.vehicleB),
            isNotNull,
          );
          expect(restored.reconstruction!.impactA, isNotNull);
          await show(RouteNames.constatSignaturePath);
          await tap('Soumettre la déclaration');
          expect(submits, 1);
          await type('Nom du signataire', 'Test Driver');
          if (find.text('Ajouter ma signature').evaluate().isNotEmpty) {
            await dismissMessages();
            await addSignature();
          }
          await tap('Je confirme que les informations fournies sont exactes');
          await tap('Soumettre la déclaration');
          stage(RouteNames.constatSuccessPath);
          expect(submits, 2);
          expect(
            container.read(appSessionProvider).activeConstat!.approvalStatus,
            deferred ? Constat.pendingPartyBRegistration : 'pending',
          );
          if (deferred) {
            expect(find.text('Votre constat a été enregistré'), findsWidgets);
            expect(
              find.textContaining('La partie B recevra une notification'),
              findsOneWidget,
            );
          }
          expect(drafts.getDraft('mock-owner'), isNull);
          await show(RouteNames.constatDetailPath(raw['id'] as String));
          expect(find.byType(ConstatDetailScreen), findsOneWidget);
          expect(find.byType(ReconstructionPreview), findsOneWidget);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          router.dispose();
          container.dispose();
        }
      },
      skip: !(LocalBackendConfig.enabled && LocalBackendConfig.isE2E),
    );
  }
}
