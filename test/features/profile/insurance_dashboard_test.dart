import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/core/widgets/app_text_input.dart';
import 'package:smart_constat/features/home/presentation/screens/home_screen.dart';
import 'package:smart_constat/features/profile/presentation/screens/insurance_profile_screen.dart';

import 'profile_test_support.dart';

void main() {
  for (final scenario in ['empty', 'absent', 'saved', 'unavailable']) {
    testWidgets(
      'Dashboard and insurance form with $scenario insurance',
      (tester) async {
        final api = ProfileApi();
        final profiles = Completer<void>();
        final drafts = Completer<void>();
        if (scenario == 'empty') {
          api.records['insurance'] = {'id': 'insurance-1'};
        } else if (scenario == 'absent') {
          api.selected['insurance'] = null;
        } else if (scenario == 'saved') {
          api.records['insurance']!.addAll({
            'insuredAddress': 'Test Address',
            'startDate': '2026-04-05T00:00:00.000',
            'endDate': '2027-04-05T00:00:00.000',
          });
        }
        api.transport.handler = (call) async {
          if (call.path == '/profiles/primary') {
            await profiles.future;
            if (scenario == 'unavailable') {
              return (503, <String, dynamic>{}, null);
            }
          }
          if (call.uri.path == '/constats') {
            await drafts.future;
            return (200, {'constats': []}, null);
          }
          if (call.uri.path == '/notifications') {
            return (200, {'notifications': []}, null);
          }
          return api.respond(call);
        };
        final container = ProviderContainer(
          overrides: [
            localBackendProvider.overrideWithValue(api.backend),
            localDraftServiceProvider.overrideWithValue(
              LocalDraftService(
                HiveLocalDraftStore(MemoryBox()),
                files: HiveLocalDraftFileStorage(MemoryBox()),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);
        container.read(localAuthProvider.notifier).state = {
          'uid': 'mock-owner',
        };
        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
            GoRoute(
              path: RouteNames.insuranceProfilePath,
              builder: (_, _) => const InsuranceProfileScreen(),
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
        await tester.pump();
        expect(find.textContaining('Profil complété à'), findsNothing);
        expect(find.text('Profil assurance à compléter'), findsNothing);
        expect(find.text('Profil assurance complété'), findsNothing);
        expect(find.text('Chargement du profil assurance…'), findsOneWidget);
        expect(find.text('0 Brouillons'), findsNothing);

        profiles.complete();
        await tester.pumpAndSettle();
        if (scenario == 'unavailable') {
          expect(find.text('Profil assurance indisponible'), findsOneWidget);
          expect(find.textContaining('Profil complété à'), findsNothing);
          expect(find.text('Profil assurance à compléter'), findsNothing);
          expect(find.text('Profil assurance complété'), findsNothing);
          drafts.complete();
          await tester.pumpAndSettle();
          return;
        }
        final saved = scenario == 'saved';
        expect(find.text('Bonjour, Test'), findsOneWidget);
        expect(find.text('0 Brouillons'), findsNothing);
        expect(find.textContaining('Profil complété à'), findsNothing);
        expect(
          find.text('Profil assurance à compléter'),
          saved ? findsNothing : findsOneWidget,
        );
        expect(
          find.text('Profil assurance complété'),
          saved ? findsOneWidget : findsNothing,
        );
        drafts.complete();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('0 Brouillons'), 150);
        expect(find.text('0 Brouillons'), findsOneWidget);
        final edit = find.text(saved ? 'Modifier' : 'Compléter');
        await tester.scrollUntilVisible(edit, -150);
        await Scrollable.ensureVisible(tester.element(edit), alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(edit.hitTestable());
        await tester.pumpAndSettle();

        final fields = <String, String>{
          "Numéro d'assurance": 'POLICY-42',
          "Compagnie d'assurance": 'Test Insurance',
          "Nom de l'assuré": 'Test Insured',
          'Date de début': '05/04/2026',
          'Date de fin': '05/04/2027',
        };
        for (final entry in fields.entries) {
          final input = tester.widget<AppTextInput>(
            find.byWidgetPredicate(
              (widget) => widget is AppTextInput && widget.label == entry.key,
            ),
          );
          expect(input.controller!.text, saved ? entry.value : '');
          if (entry.key == "Numéro d'assurance") expect(input.readOnly, saved);
        }
        expect(api.writes, isEmpty);
      },
      skip: !LocalBackendConfig.enabled,
    );
  }
}
