import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_constat/app/app.dart';
import 'package:smart_constat/app/router/app_router.dart';
import 'package:smart_constat/app/router/route_names.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/widgets/app_button.dart';
import 'package:smart_constat/core/widgets/app_text_input.dart';
import 'package:smart_constat/core/widgets/axiora_main_navigation.dart';
import 'package:smart_constat/core/widgets/local_backend_panel.dart';
import 'package:smart_constat/features/constat/presentation/screens/driver_info_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/vehicle_info_screen.dart';
import 'package:smart_constat/features/history/presentation/screens/history_screen.dart';
import 'package:smart_constat/features/home/presentation/screens/home_screen.dart';
import 'package:smart_constat/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:smart_constat/features/assurance/presentation/screens/scan_assurance_screen.dart';
import 'package:smart_constat/features/profile/presentation/screens/insurance_profile_screen.dart';
import 'package:smart_constat/features/profile/presentation/screens/profile_screen.dart';

import 'profile_test_support.dart';

class _Session extends AppSessionNotifier {
  int refreshes = 0;
  @override
  AppSessionState build() => AppSessionState(
    currentUser: UserProfile(
      id: 'mock-owner',
      email: 'widget-only@example.invalid',
      preferredLanguage: 'fr',
      isEmailVerified: false,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
    scans: const [],
    constats: const [],
  );
  @override
  Future<void> refreshLocalProfiles() async {
    refreshes++;
  }
}

void main() {
  const e2e = LocalBackendConfig.enabled && LocalBackendConfig.isE2E;
  late ProfileApi api;
  late ProviderContainer container;
  late GoRouter router;
  late _Session session;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = ProfileApi();
    session = _Session();
    container = ProviderContainer(
      overrides: [
        appSessionProvider.overrideWith(() => session),
        localBackendProvider.overrideWithValue(api.backend),
      ],
    );
    container.read(localAuthProvider.notifier).state = {'uid': 'mock-owner'};
    router = container.read(appRouterProvider);
  });
  tearDown(() {
    router.dispose();
    container.dispose();
  });
  Future<void> show(
    WidgetTester tester,
    String path, {
    Size size = const Size(393, 851),
    bool settle = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    router.go(path);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const App()),
    );
    if (settle) await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(Firebase.apps, isEmpty);
  }

  Finder field(String label) => find.byWidgetPredicate(
    (widget) => widget is AppTextInput && widget.label == label,
  );
  Future<void> type(WidgetTester tester, String label, String value) async {
    final input = find.descendant(
      of: field(label),
      matching: find.byType(TextFormField),
    );
    await tester.ensureVisible(input);
    await tester.enterText(input, value);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pump();
    await tester.tap(target.hitTestable());
    await tester.pumpAndSettle();
  }

  testWidgets(
    'account summary replaces DEV panel and retains profile navigation',
    (tester) async {
      await show(tester, RouteNames.profilePath);
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(find.byType(LocalBackendProfiles), findsNothing);
      expect(find.text('Informations du compte'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      await tap(tester, 'Profil véhicule');
      expect(find.byType(VehicleInfoScreen), findsOneWidget);
      expect(field('Immatriculation'), findsOneWidget);
      expect(field('Marque'), findsOneWidget);
      expect(field('Type constructeur'), findsOneWidget);
      expect(field('VIN (Numéro de châssis)'), findsOneWidget);
      expect(api.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
    skip: !e2e,
  );

  testWidgets(
    'driver form uses all original fields and mock API without touching Constat',
    (tester) async {
      await show(tester, RouteNames.driverProfilePath);
      expect(find.byType(DriverInfoScreen), findsOneWidget);
      expect(field('Nom complet'), findsOneWidget);
      expect(field('Numéro de permis'), findsOneWidget);
      expect(field('CIN / Carte nationale'), findsOneWidget);
      await type(tester, 'Nom complet', 'Edited Driver');
      await tap(tester, 'Enregistrer et confirmer le profil');
      expect(api.writes.first.path, '/profiles/driver/driver-1');
      expect(api.writes.first.data, {'fullName': 'Edited Driver'});
      expect(api.writes.last.path, '/profiles/driver/driver-1/confirm');
      expect(api.confirmed, {'driver'});
      expect(session.refreshes, 1);
      expect(container.read(appSessionProvider).activeConstat, isNull);
      expect(tester.takeException(), isNull);
    },
    skip: !e2e,
  );

  testWidgets(
    'conflict retains entered text, shows failure and never reports success',
    (tester) async {
      await show(tester, RouteNames.vehicleProfilePath);
      api.writeStatus = 412;
      await type(tester, 'Immatriculation', 'Edited Plate');
      await tap(tester, 'Enregistrer et confirmer le profil');
      expect(find.text('Edited Plate'), findsOneWidget);
      expect(find.textContaining('Conflit'), findsOneWidget);
      expect(find.text('Profil enregistré.'), findsNothing);
      expect(session.refreshes, 0);
      expect(api.writes, hasLength(1));
    },
    skip: !e2e,
  );

  testWidgets(
    'insurance hides the address, preserves it on save, and opens the scan',
    (tester) async {
      await show(tester, RouteNames.insuranceProfilePath);
      expect(find.byType(InsuranceProfileScreen), findsOneWidget);
      for (final label in [
        "Numéro d'assurance",
        "Compagnie d'assurance",
        "Nom de l'assuré",
        'Date de début',
        'Date de fin',
      ]) {
        expect(field(label), findsOneWidget);
      }
      expect(field('Adresse de l’assuré'), findsNothing);
      await type(tester, "Nom de l'assuré", 'Titulaire modifié');
      await tap(tester, 'Enregistrer et confirmer');
      expect(api.writes.first.data.containsKey('insuredAddress'), isFalse);
      expect(api.records['insurance']!['insuredAddress'], 'Adresse conservée');
      expect(api.confirmed, {'insurance'});
      router.go(RouteNames.insuranceProfilePath);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tap(tester, 'Scanner mon attestation');
      expect(find.byType(ScanAssuranceScreen), findsOneWidget);
      expect(api.writes.map((call) => call.method), ['PATCH', 'POST']);
      expect(Firebase.apps, isEmpty);
      expect(tester.takeException(), isNull);
    },
    skip: !e2e,
  );

  for (final size in const [
    Size(320, 640),
    Size(360, 800),
    Size(393, 851),
    Size(520, 1100),
  ]) {
    for (final keyboardOpen in [false, true]) {
      testWidgets('insurance creation and return at ${size.width.toInt()} px '
          'with keyboard ${keyboardOpen ? 'open' : 'closed'}', (tester) async {
        final load = Completer<void>();
        final save = Completer<void>();
        api.selected['insurance'] = null;
        api.records['insurance'] = {'attestationNumber': 'ATTESTATION-17'};
        api.writeStatus = 409;
        api.transport.handler = (call) async {
          if (call.method == 'GET' && call.path == '/profiles/primary') {
            await load.future;
          }
          if (call.method == 'PUT') await save.future;
          return api.respond(call);
        };

        await show(
          tester,
          RouteNames.insuranceProfilePath,
          size: size,
          settle: false,
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Enregistrer'), findsNothing);
        load.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final number = field("Numéro d'assurance");
        expect(tester.widget<AppTextInput>(number).readOnly, isFalse);
        expect(
          find.textContaining('sa propriété reste à vérifier'),
          findsOneWidget,
        );
        await type(tester, "Numéro d'assurance", '000-ab/42');
        await type(tester, "Compagnie d'assurance", 'Assurance Test');
        expect(tester.testTextInput.isVisible, isTrue);
        if (keyboardOpen) {
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          addTearDown(tester.view.resetViewInsets);
        } else {
          FocusManager.instance.primaryFocus?.unfocus();
        }
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, keyboardOpen);
        expect(tester.takeException(), isNull);

        await tap(tester, 'Enregistrer et confirmer');
        final saving = find.widgetWithText(AppButton, 'Enregistrement…');
        expect(tester.widget<AppButton>(saving).onPressed, isNull);
        expect(tester.takeException(), isNull);

        save.complete();
        await tester.pumpAndSettle();
        expect(find.textContaining('profil assurance refusé'), findsOneWidget);
        expect(
          tester.widget<AppTextInput>(number).controller?.text,
          '000-ab/42',
        );
        expect(api.selected['insurance'], isNull);
        expect(session.refreshes, 0);
        expect(tester.takeException(), isNull);

        api.writeStatus = null;
        await tap(tester, 'Enregistrer et confirmer');
        expect(tester.takeException(), isNull);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.text('Profil enregistré.'), findsOneWidget);
        expect(api.writes.map((call) => call.method), [
          'PUT',
          'PUT',
          'PATCH',
          'POST',
        ]);
        expect(api.writes[1].data['contractNumber'], '000-ab/42');
        expect(api.writes[1].data.containsKey('attestationNumber'), isFalse);
        expect(
          api.records['insurance']!['attestationNumber'],
          'ATTESTATION-17',
        );
        expect(session.refreshes, 1);

        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        final callsBeforeReopen = api.transport.calls.length;
        await tap(tester, 'Compléter');
        final input = tester.widget<AppTextInput>(number);
        expect(input.controller?.text, '000-ab/42');
        expect(input.readOnly, isTrue);
        expect(
          api.transport.calls
              .skip(callsBeforeReopen)
              .where((call) => call.path.startsWith('/profiles/'))
              .map((call) => (call.method, call.path)),
          [('GET', '/profiles/primary'), ('GET', api.writes[1].path)],
        );
        await tester.tap(find.byTooltip('Retour').hitTestable());
        await tester.pumpAndSettle();
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(Firebase.apps, isEmpty);
      }, skip: !e2e);
    }
  }

  testWidgets(
    'history stays empty and history/notifications return with an empty route stack',
    (tester) async {
      await show(tester, RouteNames.historyPath);
      expect(find.byType(HistoryScreen), findsOneWidget);
      expect(find.byType(LocalBackendHistory), findsNothing);
      expect(find.text('Aucune activité pour le moment'), findsOneWidget);
      expect(api.transport.calls, isEmpty);
      expect(find.byType(AxioraMainNavigation), findsOneWidget);
      expect(find.byTooltip('Retour'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      router.go(RouteNames.notificationsPath);
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsScreen), findsOneWidget);
      await tester.tap(find.byTooltip('Retour'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
    },
    skip: !e2e,
  );

  testWidgets('unavailable account editing is presented as read-only', (
    tester,
  ) async {
    await show(tester, RouteNames.profilePath);
    expect(find.text('widget-only@example.invalid'), findsWidgets);
    expect(find.byType(EditableText), findsNothing);
    expect(find.text('Enregistrer'), findsNothing);
    expect(
      find.textContaining('La modification du compte est indisponible'),
      findsOneWidget,
    );
    expect(api.writes, isEmpty);
  }, skip: !e2e);

  testWidgets('compact original vehicle layout has no overflow', (
    tester,
  ) async {
    await show(
      tester,
      RouteNames.vehicleProfilePath,
      size: const Size(320, 640),
    );
    expect(tester.takeException(), isNull);
  }, skip: !e2e);
}
