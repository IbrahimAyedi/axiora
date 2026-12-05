import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/features/constat/data/models/damage_prediction.dart';
import 'package:smart_constat/features/constat/presentation/screens/accident_reconstruction_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/constat_review_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/photos_damage_screen.dart';
import 'package:smart_constat/features/constat/presentation/widgets/reconstruction/reconstruction_canvas.dart';

import '../profile/profile_test_support.dart';

class _Session extends AppSessionNotifier {
  _Session(this.initial);
  final AppSessionState initial;

  @override
  AppSessionState build() => initial;
}

class _DraftFiles extends Fake implements LocalDraftFileStorage {}

class _Remote extends Fake implements ConstatRemotePersistence {
  @override
  Future<void> saveConstat(Constat constat, {String? clientRequestId}) async {}
}

void main() {
  testWidgets(
    'Photos, reconstitution et vérification conservent la preuve et les trois estimations',
    (tester) async {
      final date = DateTime(2026, 11, 1);
      final scan = DocumentScan(
        id: 'synthetic-photo',
        userId: 'a',
        scanType: DocumentScanType.vehiclePhoto,
        status: DocumentScanStatus.completed,
        source: 'camera',
        createdAt: date,
        updatedAt: date,
        extractedData: {
          'label': 'Vue du véhicule',
          'damageDetected': true,
          'costEstimation': const CostEstimation(
            recommendedTotal: 830,
            recommendedLevel: 'moyenne',
            options: {'bas': 450, 'moyenne': 830, 'haut': 1320},
          ).toJson(),
        },
      );
      final draft = Constat(
        id: 'draft',
        userId: 'a',
        referenceNumber: 'TEST',
        status: ConstatStatus.draft,
        photoScanIds: [scan.id],
        supportingDocumentScanIds: [scan.id],
        isAutoFilled: false,
        createdAt: date,
        updatedAt: date,
        photoScansSnapshot: [scan.toJson()],
      );
      final storage = LocalDraftService(
        HiveLocalDraftStore(MemoryBox()),
        files: _DraftFiles(),
      );
      final container = ProviderContainer(
        overrides: [
          appSessionProvider.overrideWith(
            () => _Session(
              AppSessionState(
                currentUser: UserProfile(
                  id: 'a',
                  email: '',
                  isEmailVerified: true,
                  createdAt: date,
                  updatedAt: date,
                ),
                activeConstat: draft,
              ),
            ),
          ),
          localDraftServiceProvider.overrideWithValue(storage),
          constatRemotePersistenceProvider.overrideWithValue(_Remote()),
        ],
      );
      addTearDown(container.dispose);
      final router = GoRouter(
        initialLocation: RouteNames.photosDamagePath,
        routes: [
          GoRoute(
            path: RouteNames.photosDamagePath,
            builder: (_, _) => const PhotosDamageScreen(),
          ),
          GoRoute(
            path: RouteNames.accidentReconstructionPath,
            builder: (_, _) => const AccidentReconstructionScreen(),
          ),
          GoRoute(
            path: RouteNames.constatReviewPath,
            builder: (_, _) => const ConstatReviewScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Vue du véhicule'), findsWidgets);
      expect(find.text('Point de choc et croquis'), findsNothing);

      Future<void> tap(String label) async {
        final finder = find.text(label);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap('Continuer vers la reconstitution');
      await tap('Modèles');
      await tap('Collision arrière');
      final reset = find.byTooltip('Réinitialiser la scène');
      await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await tap('Annuler');
      expect(
        storage.getDraft('a')!.constat.officialForm.reconstruction!.elements,
        isNotEmpty,
      );
      await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await tap('Remplacer');
      expect(
        storage.getDraft('a')!.constat.officialForm.reconstruction!.elements,
        isEmpty,
      );
      final undo = find.byTooltip('Annuler la dernière action');
      await tester.ensureVisible(undo);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      await tap('Placer le choc A');
      final board = tester.getRect(find.byType(ReconstructionCanvas));
      await tester.tapAt(
        board.topLeft + Offset(board.width * .44, board.height * .58),
      );
      await tester.pumpAndSettle();
      await tap('Valider la reconstitution');
      expect(find.byType(ConstatReviewScreen), findsOneWidget);
      expect(find.byType(ReconstructionPreview), findsOneWidget);
      for (final amount in ['450 TND', '830 TND', '1320 TND']) {
        expect(find.text(amount), findsOneWidget);
      }
      final persisted = storage.getDraft('a')!.constat;
      expect(persisted.photoScanIds, [scan.id]);
      expect(persisted.supportingDocumentScanIds, [scan.id]);
      expect(persisted.photoScansSnapshot!.single, scan.toJson());
      expect(persisted.officialForm.reconstruction!.validated, isTrue);
    },
    skip: LocalBackendConfig.enabled,
  );
}
