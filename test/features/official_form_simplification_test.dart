import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/official_constat_form.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/features/constat/presentation/screens/official_form_screen.dart';
import 'package:smart_constat/features/constat/presentation/widgets/form_drawing_pad.dart';

class _Session extends AppSessionNotifier {
  _Session(this.initial);
  final AppSessionState initial;
  OfficialConstatForm? saved;

  @override
  AppSessionState build() => initial;

  @override
  Future<void> saveOfficialForm(OfficialConstatForm form) async {
    saved = form;
  }
}

void main() {
  Future<_Session> open(
    WidgetTester tester, {
    bool legacyName = false,
    bool existingSketch = false,
  }) async {
    final now = DateTime(2026, 1, 1);
    final session = _Session(
      AppSessionState(
        currentUser: UserProfile(
          id: 'qa',
          email: 'qa@example.com',
          fullName: 'Demo Test',
          isEmailVerified: true,
          createdAt: now,
          updatedAt: now,
        ),
        activeConstat: Constat(
          id: 'draft',
          userId: 'qa',
          referenceNumber: 'TEST',
          status: ConstatStatus.draft,
          photoScanIds: [],
          supportingDocumentScanIds: [],
          isAutoFilled: false,
          createdAt: now,
          updatedAt: now,
          officialForm: OfficialConstatForm(
            hasInjuries: true,
            hasOtherMaterialDamage: true,
            partyA: OfficialPartyForm(
              driverFirstName: legacyName ? '' : 'Demo',
              driverLastName: legacyName ? '' : 'Test',
              driverFullName: 'Demo Test',
              driverAddress: 'Adresse test',
              licenseNumber: 'TEST-001',
              licenseIssueDate: now,
              initialImpact: const FormPoint(x: .5, y: .5),
            ),
            partyB: const OfficialPartyForm(
              driverFullName: 'Conducteur B test',
              observations: 'Observation à conserver',
            ),
            sketch: existingSketch ? const [FormPoint(x: .2, y: .3)] : const [],
            complementary: const ComplementaryDeclaration(
              injuredPeople: [
                {'description': 'Donnée synthétique conservée'},
              ],
              otherMaterialDamageDetails: 'Dégât test',
              otherDamageOwnerName: 'Propriétaire test',
              otherDamageOwnerAddress: 'Adresse test',
            ),
          ),
        ),
      ),
    );
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const OfficialFormScreen()),
        GoRoute(
          path: RouteNames.photosDamagePath,
          builder: (_, _) => const Scaffold(body: Text('Photos test')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSessionProvider.overrideWith(() => session)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    return session;
  }

  testWidgets(
    'lighter layout, optional drawing and save preserve existing data',
    (tester) async {
      final session = await open(tester);
      expect(find.text('Blessés, même légers'), findsNothing);
      expect(find.text('Autres dégâts matériels'), findsNothing);
      expect(find.text('Ajouter une personne blessée'), findsNothing);
      expect(
        find.text('Cette partie sera complétée par le conducteur B.'),
        findsOneWidget,
      );
      expect(find.text('Conducteur'), findsOneWidget);
      expect(find.text('Nom complet historique (compatibilité)'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'Nom complet'), findsNothing);
      expect(find.byType(FormDrawingPad), findsNothing);
      expect(find.text('Détails complémentaires'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Prénom').first,
        'Nouveau',
      );
      final diagram = find.byKey(const ValueKey('accident-diagram'));
      await tester.ensureVisible(diagram);
      await tester.tap(find.text('Schéma de l’accident'));
      await tester.pumpAndSettle();
      final pad = find.byType(FormDrawingPad);
      expect(pad, findsOneWidget);
      // Exercise the presentation binding without a real document or backend.
      tester.widget<FormDrawingPad>(pad).onChanged(const [
        FormPoint(x: .4, y: .6),
      ]);

      final save = find.text('Enregistrer et continuer');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Photos test'), findsOneWidget);
      final saved = session.saved!;
      expect(saved.partyA.driverFirstName, 'Nouveau');
      expect(saved.partyA.driverFullName, 'Nouveau Test');
      expect(
        saved.partyB.toJson(),
        session.initial.activeConstat!.officialForm.partyB
            .mergeConfirmedSources()
            .toJson(),
      );
      expect(saved.hasInjuries, isTrue);
      expect(saved.hasOtherMaterialDamage, isTrue);
      expect(saved.complementary.injuredPeople, [
        {'description': 'Donnée synthétique conservée'},
      ]);
      expect(saved.complementary.otherMaterialDamageDetails, 'Dégât test');
      expect(saved.complementary.otherDamageOwnerName, 'Propriétaire test');
      expect(saved.sketch.single.x, .4);
    },
  );

  testWidgets('legacy full name and saved sketch remain accessible', (
    tester,
  ) async {
    await open(tester, legacyName: true, existingSketch: true);
    expect(find.widgetWithText(TextFormField, 'Nom complet'), findsNothing);
    final firstName = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Prénom').first,
    );
    expect(firstName.controller!.text, 'Demo');
    expect(find.byType(FormDrawingPad), findsOneWidget);
    expect(find.text('Retour'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
