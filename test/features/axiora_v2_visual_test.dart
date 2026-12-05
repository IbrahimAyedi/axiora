import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_constat/app/localization/l10n.dart';
import 'package:smart_constat/app/theme/app_theme.dart';
import 'package:smart_constat/core/models/app_notification.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/models/insurance_profile.dart';
import 'package:smart_constat/core/models/official_constat_form.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/providers/notifications_provider.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/widgets/document_scan_processing_indicator.dart';
import 'package:smart_constat/features/about/presentation/screens/about_screen.dart';
import 'package:smart_constat/features/auth/presentation/screens/login_screen.dart';
import 'package:smart_constat/features/auth/presentation/screens/register_screen.dart';
import 'package:smart_constat/features/constat/domain/models/reconstruction_scene.dart';
import 'package:smart_constat/features/constat/presentation/screens/accident_info_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/accident_reconstruction_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/constat_intro_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/constat_review_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/constat_signature_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/constat_success_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/driver_info_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/insurance_info_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/photos_damage_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/signature_capture_screen.dart';
import 'package:smart_constat/features/constat/presentation/screens/vehicle_info_screen.dart';
import 'package:smart_constat/features/constat/presentation/widgets/cost_estimation_summary.dart';
import 'package:smart_constat/features/history/presentation/screens/constat_detail_screen.dart';
import 'package:smart_constat/features/history/presentation/screens/history_screen.dart';
import 'package:smart_constat/features/history/presentation/screens/party_b_info_screen.dart';
import 'package:smart_constat/features/history/presentation/widgets/party_b_invitation.dart';
import 'package:smart_constat/features/home/presentation/screens/home_screen.dart';
import 'package:smart_constat/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:smart_constat/features/permis/presentation/screens/permis_result_screen.dart';
import 'package:smart_constat/features/permis/presentation/screens/scan_permis_screen.dart';
import 'package:smart_constat/features/profile/presentation/screens/insurance_profile_screen.dart';
import 'package:smart_constat/features/profile/presentation/screens/insurance_change_request_screen.dart';
import 'package:smart_constat/features/profile/presentation/screens/profile_screen.dart';
import 'package:smart_constat/features/scan/presentation/screens/scan_screen.dart';
import 'package:smart_constat/features/settings/presentation/screens/settings_screen.dart';
import 'package:smart_constat/features/splash/presentation/screens/splash_screen.dart';

import 'profile/profile_test_support.dart';

const _output = String.fromEnvironment('AXIORA_CAPTURE_DIR');
const _v4009 = bool.fromEnvironment('AXIORA_BASELINE_CAPTURE');
const _baselineFont = String.fromEnvironment('AXIORA_BASELINE_FONT');
const _benchmark = bool.fromEnvironment('AXIORA_WIDGET_BENCHMARK');
const _e2e = LocalBackendConfig.enabled && LocalBackendConfig.isE2E;
const _frame = ValueKey('axiora-capture-frame');
const _points = [
  FormPoint(x: .16, y: .67, startsStroke: true),
  FormPoint(x: .28, y: .26),
  FormPoint(x: .38, y: .63),
  FormPoint(x: .44, y: .43),
  FormPoint(x: .48, y: .60),
  FormPoint(x: .56, y: .40),
  FormPoint(x: .63, y: .56),
  FormPoint(x: .78, y: .44),
  FormPoint(x: .86, y: .54),
  FormPoint(x: .16, y: .74, startsStroke: true),
  FormPoint(x: .85, y: .66),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  setUpAll(() async {
    if (_output.isEmpty && !_benchmark) return;
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    if (_v4009) {
      if (_baselineFont.isNotEmpty) {
        final bytes = await File(_baselineFont).readAsBytes();
        for (final family in ['Inter', 'Roboto']) {
          await (FontLoader(
            family,
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        }
      }
      return;
    }
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
    await (FontLoader('Noto Sans Arabic')
          ..addFont(rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf')))
        .load();
  });

  testWidgets(
    'Splash remains visible during session restoration',
    (tester) async {
      final harness = _Harness(tester);
      tester.view.physicalSize = const Size(393, 851);
      await harness.open(const SplashScreen());
      expect(find.text('Axiora'), findsOneWidget);
      await harness.capture('01-splash');
    },
    skip: LocalBackendConfig.enabled,
  );

  testWidgets(
    'Core surfaces fit five widths with larger text and keyboard',
    (tester) async {
      final harness = _Harness(tester, textScale: 1.4);
      for (final width in [320.0, 360.0, 393.0, 412.0, 520.0]) {
        tester.view.physicalSize = Size(width, 851);
        await harness.open(const HomeScreen());
        expect(find.text('Déclarer un accident').hitTestable(), findsOneWidget);
        await harness.open(const LoginScreen());
        expect(find.byTooltip('Afficher le mot de passe'), findsOneWidget);
        final password = find.byType(EditableText).last;
        await tester.ensureVisible(password);
        await tester.enterText(password, 'mot-de-passe-synthetique');
        await tester.tap(
          find.byTooltip('Afficher le mot de passe').hitTestable(),
        );
        await tester.pump();
        expect(tester.widget<EditableText>(password).obscureText, isFalse);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: 'clavier à ${width.toInt()} px',
        );
        tester.view.resetViewInsets();
        await harness.open(const RegisterScreen());
        expect(find.byType(TextFormField), findsNWidgets(3));
        await harness.open(const ScanPermisScreen());
        expect(find.text('Galerie').hitTestable(), findsOneWidget);
        await harness.open(const NotificationsScreen());
        expect(find.text('Rejoindre un constat').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '${width.toInt()} px');
      }
    },
    skip: !_e2e || _v4009,
  );

  testWidgets(
    'Profile, history and document hubs adapt to safe areas and landscape',
    (tester) async {
      final harness = _Harness(tester, textScale: 1.4);
      tester.view.padding = const FakeViewPadding(top: 26, bottom: 20);
      addTearDown(tester.view.resetPadding);
      for (final size in const [
        Size(320, 640),
        Size(360, 740),
        Size(393, 851),
        Size(412, 892),
        Size(520, 900),
        Size(720, 360),
        Size(640, 320),
      ]) {
        tester.view.physicalSize = size;
        await harness.open(const ProfileScreen());
        expect(find.byType(EditableText), findsNothing);
        await tester.ensureVisible(find.text('Profil assurance'));
        expect(find.text('Profil assurance').hitTestable(), findsOneWidget);
        await harness.open(const HistoryScreen());
        final documents = find.widgetWithText(ChoiceChip, 'Documents');
        await Scrollable.ensureVisible(
          tester.element(documents),
          alignment: .5,
        );
        await tester.pumpAndSettle();
        await tester.tap(documents.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(documents).selected, isTrue);
        await harness.open(const ScanScreen());
        await tester.ensureVisible(find.text('Attestation d’assurance'));
        expect(
          find.text('Attestation d’assurance').hitTestable(),
          findsOneWidget,
          reason: size.toString(),
        );
        await harness.open(
          const SignatureCaptureScreen(initialPoints: _points),
        );
        final confirm = find.text('Valider ma signature');
        await Scrollable.ensureVisible(tester.element(confirm), alignment: .5);
        await tester.pumpAndSettle();
        expect(confirm.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull, reason: size.toString());
      }
    },
    skip: !_e2e || _v4009,
  );

  testWidgets(
    'Render the application surfaces with synthetic data',
    (tester) async {
      if (_output.isEmpty) return;
      BuiltInMapCachingProvider.getOrCreateInstance(
        cacheDirectory: '${Directory.current.path}/build/axiora-visual-map',
        maxCacheSize: null,
        readOnly: true,
      );
      final harness = _Harness(tester);
      tester.view.physicalSize = const Size(393, 851);
      for (final (name, screen) in <(String, Widget)>[
        ('02-connexion', const LoginScreen()),
        ('03-inscription', const RegisterScreen()),
        ('04-accueil', const HomeScreen()),
        ('05-profil', const ProfileScreen()),
        ('06-assurance', const InsuranceProfileScreen()),
        ('07-introduction', const ConstatIntroScreen()),
        ('08-informations-accident', const AccidentInfoScreen()),
        ('09-conducteur', const DriverInfoScreen()),
        ('10-vehicule', const VehicleInfoScreen()),
        ('11-assurance-a-b', const InsuranceInfoScreen()),
        ('12-documents', const ScanScreen()),
        ('13-scanner-ocr', const ScanPermisScreen()),
        (
          '14-traitement-ocr',
          const Scaffold(body: DocumentScanProcessingIndicator()),
        ),
        ('15-resultat-ocr', const PermisResultScreen()),
        ('16-photos', const PhotosDamageScreen()),
        ('19-reconstitution', const AccidentReconstructionScreen()),
        ('20-verification', const ConstatReviewScreen()),
        ('21-signature-confirmation', const ConstatSignatureScreen()),
        (
          '22-signature-capture',
          const SignatureCaptureScreen(initialPoints: _points),
        ),
        ('25-historique', const HistoryScreen()),
        ('26-notifications', const NotificationsScreen()),
        ('29-parametres', const SettingsScreen()),
        ('30-a-propos', const AboutScreen()),
        ('31-modification-assurance', const InsuranceChangeRequestScreen()),
      ]) {
        if (_v4009 &&
            !{
              '02-connexion',
              '04-accueil',
              '08-informations-accident',
              '13-scanner-ocr',
              '19-reconstitution',
              '22-signature-capture',
              '25-historique',
              '26-notifications',
            }.contains(name)) {
          continue;
        }
        await harness.open(screen);
        await harness.capture(name);
      }
      if (_v4009) return;
      await harness.open(const PhotosDamageScreen());
      final results = find.text('Analyse IA des dégâts');
      expect(results, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(results), alignment: .54);
      await tester.pumpAndSettle();
      await harness.capture('17-degats-ia');
      await harness.open(
        Scaffold(
          appBar: AppBar(title: const Text('Estimation')),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: CostEstimationSummary(photoScans: [harness.photo]),
          ),
        ),
      );
      expect(find.text('1195.00 TND'), findsOneWidget);
      await harness.capture('18-estimation');

      harness.session.replace(
        harness.state.copyWith(activeConstat: harness.submitted),
      );
      await harness.open(const ConstatSuccessScreen());
      await harness.capture('23-soumission');
      await harness.open(ConstatDetailScreen(constatId: harness.submitted.id));
      final oldOptions = find.text('Options des anciennes invitations');
      await tester.ensureVisible(oldOptions);
      await tester.tap(oldOptions.hitTestable());
      await tester.pumpAndSettle();
      final invitation = find.text('Générer ou remplacer l’invitation');
      expect(invitation, findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(invitation),
        alignment: .53,
      );
      await tester.pumpAndSettle();
      await harness.capture('24-invitation-a');
      await harness.open(const NotificationsScreen());
      await tester.tap(find.text('Rejoindre un constat'));
      await tester.pumpAndSettle();
      await harness.capture('27-invitation-b');
      await harness.open(
        PartyBInfoScreen(
          constatId: harness.submitted.id,
          ownerUid: 'fixture-owner-a',
        ),
      );
      await harness.capture('28-informations-partie-b');
    },
    skip: !_e2e || _output.isEmpty,
  );

  testWidgets(
    'A receives a private code after generation and can revoke it',
    (tester) async {
      final harness = _Harness(tester);
      const endpoint = '/constats/fixture-submitted/party-b-invitation';
      final code = List.filled(43, 'X').join();
      final response = Completer<(int, Json, String?)>();
      harness.api.transport.handler = (request) async {
        expect(request.path, endpoint);
        if (request.method == 'POST') return response.future;
        expect(request.method, 'DELETE');
        return (204, <String, dynamic>{}, null);
      };
      await harness.open(
        const Scaffold(
          body: PartyBInvitationActions(constatId: 'fixture-submitted'),
        ),
      );
      await tester.tap(find.text('Générer ou remplacer l’invitation'));
      await tester.pumpAndSettle();
      expect(find.text(code), findsNothing);
      response.complete((200, {'invitation': code}, null));
      await tester.pumpAndSettle();
      expect(find.text(code), findsOneWidget);
      expect(find.textContaining('24 heures'), findsOneWidget);
      await tester.tap(find.text('Fermer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Révoquer l’invitation'));
      await tester.pumpAndSettle();
      expect(find.text('Invitation révoquée.'), findsOneWidget);
      expect(
        harness.api.transport.calls
            .where((call) => call.path == endpoint)
            .map((call) => call.method),
        ['POST', 'DELETE'],
      );
      expect(tester.takeException(), isNull);
    },
    skip: !_e2e || _v4009,
  );

  testWidgets(
    'Measure host widget rendering with an isolated transport',
    (tester) async {
      final harness = _Harness(tester);
      tester.view.physicalSize = const Size(393, 851);
      final screens = <String, Widget>{
        'home': const HomeScreen(),
        'login': const LoginScreen(),
        'inbox': const NotificationsScreen(),
      };
      for (final entry in screens.entries) {
        final times = <int>[];
        for (var index = 0; index < 12; index++) {
          final stopwatch = Stopwatch()..start();
          await harness.open(entry.value, singleFrame: true);
          stopwatch.stop();
          if (index >= 2) times.add(stopwatch.elapsedMicroseconds);
        }
        times.sort();
        final median = ((times[4] + times[5]) / 2000).toStringAsFixed(2);
        debugPrint(
          'AXIORA_WIDGET_BENCHMARK ${entry.key} '
          'median_ms=$median samples_us=${times.join(',')}',
        );
      }
    },
    skip: !_e2e || !_benchmark,
  );
}

class _Harness {
  _Harness(this.tester, {this.textScale = 1}) {
    const id = 'mock-owner';
    final date = DateTime.utc(2026, 11, 8, 10, 30);
    photo = DocumentScan(
      id: 'fixture-photo',
      userId: id,
      scanType: DocumentScanType.vehiclePhoto,
      status: DocumentScanStatus.completed,
      source: 'gallery',
      createdAt: date,
      updatedAt: date,
      localFilePath: _v4009
          ? null
          : File('assets/images/axiora-automotive.webp').absolute.path,
      extractedData: const {
        'label': 'Vue du véhicule',
        'confidence': .87,
        'damageDetected': true,
        'totalDetections': 1,
        'results': [
          {
            'damageDetected': true,
            'detectionsCount': 1,
            'severity': 'moyenne',
            'detections': [
              {
                'classId': 1,
                'className': 'dent',
                'confidence': .87,
                'confidencePercent': 87.0,
                'panel': 'front_bumper',
                'severity': 'moyenne',
                'reviewRequired': true,
              },
            ],
          },
        ],
        'costEstimation': {
          'recommendedTotal': 1195.0,
          'options': {'bas': 780.0, 'moyenne': 1130.0, 'haut': 1590.0},
          'dataSource': 'Fixture de recette',
          'vehicleMake': 'Véhicule de recette',
          'warnings': ['Compatibilité de la pièce à confirmer.'],
        },
      },
    );
    final draft = Constat(
      id: 'fixture-draft',
      userId: id,
      referenceNumber: 'AX-R-2026-0026',
      status: ConstatStatus.draft,
      photoScanIds: [photo.id],
      supportingDocumentScanIds: const [],
      isAutoFilled: false,
      createdAt: date,
      updatedAt: date,
      accidentDateTime: date,
      accidentLocation: 'Tunis, Tunisie',
      accidentDescription:
          'Les deux véhicules circulaient dans la même direction.',
      officialForm: OfficialConstatForm(
        reconstruction: ReconstructionScene.template(
          ReconstructionTemplate.junction,
          withThirdParty: true,
        ),
        partyA: const OfficialPartyForm(signature: _points),
      ),
    );
    submitted = draft.copyWith(
      id: 'fixture-submitted',
      referenceNumber: 'AX-R-2026-0024',
      status: ConstatStatus.submitted,
      approvalStatus: Constat.pendingPartyBRegistration,
      submittedAt: date,
    );
    final insurance = InsuranceProfile(
      id: 'insurance-1',
      userId: id,
      companyName: 'Assurance de recette',
      contractNumber: 'TEST-POLICE-0042',
      insuredFullName: 'Amira Ben Salem',
      isPrimary: true,
      verificationStatus: ProfileVerificationStatus.confirmed,
      startDate: DateTime(2026, 2, 1),
      endDate: DateTime(2027, 1, 31),
      createdAt: date,
      updatedAt: date,
    );
    state = AppSessionState(
      currentUser: UserProfile(
        id: id,
        fullName: 'Amira Ben Salem',
        email: 'conductrice@example.invalid',
        mainInsuranceProfileId: insurance.id,
        isEmailVerified: true,
        createdAt: date,
        updatedAt: date,
      ),
      insuranceProfiles: [insurance],
      constats: [submitted],
      activeConstat: draft,
      scans: [photo],
      activeScan: DocumentScan(
        id: 'fixture-permis',
        userId: id,
        scanType: DocumentScanType.driverLicense,
        status: DocumentScanStatus.completed,
        source: 'gallery',
        createdAt: date,
        updatedAt: date,
        extractedData: const {
          'firstName': 'أميرة',
          'lastName': 'بن سالم',
          'licenseNumber': 'TST-0042',
        },
      ),
    );
    api = ProfileApi();
    final auth = _RestoringAuth();
    session = _Session(state);
    container = ProviderContainer(
      overrides: [
        appSessionProvider.overrideWith(() => session),
        localBackendProvider.overrideWithValue(api.backend),
        appSessionAuthProvider.overrideWithValue(auth),
        notificationsProvider.overrideWith(() => _Inbox(date)),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      _router?.dispose();
      container.dispose();
      await auth.changes.close();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      tester.view.resetViewInsets();
    });
    tester.view.devicePixelRatio = 1;
  }

  final WidgetTester tester;
  final double textScale;
  late final _Session session;
  late final ProfileApi api;
  late final AppSessionState state;
  late final Constat submitted;
  late final DocumentScan photo;
  late final ProviderContainer container;
  GoRouter? _router;

  Future<void> open(Widget screen, {bool singleFrame = false}) async {
    await tester.pumpWidget(const SizedBox.shrink());
    _router?.dispose();
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => screen)],
    );
    _router = router;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.lightTheme,
          locale: const Locale('fr'),
          supportedLocales: AppL10n.supportedLocales,
          localizationsDelegates: AppL10n.localizationsDelegates,
          builder: (context, child) => RepaintBoundary(
            key: _frame,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(textScale),
              ),
              child: child!,
            ),
          ),
        ),
      ),
    );
    if (singleFrame) {
      await tester.pump();
    } else if (screen is SplashScreen || _v4009) {
      await tester.pump(const Duration(milliseconds: 500));
      if (screen is SplashScreen && _output.isNotEmpty) {
        await _waitForImage(
          find.byWidgetPredicate(
            (widget) => widget is RawImage && widget.image != null,
          ),
        );
      }
    } else {
      if (screen is PhotosDamageScreen && _output.isNotEmpty) {
        await _waitForImage(
          find.byWidgetPredicate(
            (widget) => widget is RawImage && widget.image?.width == 1000,
          ),
        );
      }
      await tester.pumpAndSettle();
    }
    final failure = tester.takeException();
    if (_v4009 &&
        failure is FlutterError &&
        failure.toString().contains('overflowed')) {
      debugPrint('V4009 ${screen.runtimeType} · $failure');
    } else {
      expect(failure, isNull, reason: screen.runtimeType.toString());
    }
  }

  Future<void> _waitForImage(Finder decodedImage) async {
    for (
      var attempt = 0;
      attempt < 20 && decodedImage.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(decodedImage, findsWidgets);
  }

  Future<void> capture(String name) async {
    if (_output.isEmpty) return;
    await tester.runAsync(() async {
      final target = Directory(_output)..createSync(recursive: true);
      final frame = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_frame),
      );
      final image = await frame.toImage(pixelRatio: 2);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${target.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }
}

class _Session extends AppSessionNotifier {
  _Session(this.fixture);

  final AppSessionState fixture;

  @override
  AppSessionState build() => fixture;

  @override
  Future<void> refreshOwnedConstatForReview(String constatId) async {}

  void replace(AppSessionState value) => state = value;
}

class _Inbox extends NotificationsNotifier {
  _Inbox(this.date);

  final DateTime date;

  @override
  NotificationsState build() => NotificationsState(
    isLoading: false,
    notifications: [
      AppNotification(
        id: 'fixture-inbox',
        userId: 'mock-owner',
        type: 'constat_request',
        title: 'Nouveau constat à confirmer',
        body:
            'Consultez le dossier AX-R-2026-0024 et vérifiez les informations avant de confirmer.',
        read: false,
        createdAt: date,
        constatId: 'fixture-submitted',
      ),
      AppNotification(
        id: 'fixture-decision',
        userId: 'mock-owner',
        type: 'admin_approval',
        title: 'Décision administrative disponible',
        body: 'Une décision a été enregistrée sur un autre dossier de recette.',
        read: true,
        createdAt: date.subtract(const Duration(days: 1)),
      ),
    ],
  );

  @override
  Future<void> loadNotifications() async {}
}

class _RestoringAuth extends Fake implements FirebaseAuth {
  final changes = StreamController<User?>.broadcast();

  @override
  User? get currentUser => null;

  @override
  Stream<User?> authStateChanges() => changes.stream;
}
