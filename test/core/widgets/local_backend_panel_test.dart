import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/widgets/local_backend_panel.dart';

class _Session extends AppSessionNotifier {
  int retries = 0;

  @override
  AppSessionState build() => AppSessionState(
    currentUser: UserProfile(
      id: 'widget-only',
      email: '',
      preferredLanguage: 'fr',
      isEmailVerified: false,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  );

  @override
  Future<void> retryLocalBackendSave() async => retries++;
}

void main() {
  for (final size in [const Size(393, 851), const Size(320, 480)]) {
    testWidgets('builder banner outside Navigator at $size stays accessible', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final semantics = tester.ensureSemantics();
      final session = _Session();
      final container = ProviderContainer(
        overrides: [appSessionProvider.overrideWith(() => session)],
      );
      container.read(localAuthProvider.notifier).state = {'uid': 'widget-only'};
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) =>
                const Scaffold(body: Center(child: Text('Route content'))),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            builder: (_, child) => LocalBackendBanner(
              navigatorKey: router.routerDelegate.navigatorKey,
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Route content'), findsOneWidget);
      final retry = find.bySemanticsLabel('Réessayer la sauvegarde');
      expect(retry, findsNothing);
      container.read(localBackendNoticeProvider.notifier).state =
          'Synchronisation interrompue.';
      await tester.pumpAndSettle();
      expect(retry, findsOneWidget);
      expect(
        tester.getSemantics(retry),
        matchesSemantics(
          label: 'Réessayer la sauvegarde',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          isFocusable: true,
          hasFocusAction: true,
        ),
      );
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(session.retries, 1);
      container
          .read(localSyncConflictProvider.notifier)
          .state = const LocalSyncConflict(
        owner: 'widget-only',
        kind: 'driver',
        baseline: {'fullName': 'REFERENCE SYNTHETIQUE'},
        local: {'fullName': 'SAISIE SYNTHETIQUE'},
        remote: {'fullName': 'DISTANT SYNTHETIQUE'},
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Comparer'));
      await tester.pumpAndSettle();
      expect(find.textContaining('SAISIE SYNTHETIQUE'), findsOneWidget);
      expect(find.textContaining('DISTANT SYNTHETIQUE'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Conserver ma saisie'));
      await tester.pumpAndSettle();
      expect(container.read(localSyncConflictProvider), isNotNull);
      container.read(localBackendNoticeProvider.notifier).state =
          'Sauvegarde en attente. ' * 30;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      container.read(localAuthProvider.notifier).state = null;
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.sync), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      container.dispose();
      semantics.dispose();
    });
  }
}
