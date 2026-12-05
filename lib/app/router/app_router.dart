import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/app_session_provider.dart';
import '../../core/models/constat.dart';
import '../../core/models/insurance_scan_origin.dart';
import '../../core/services/local_backend.dart';
import '../../core/widgets/local_backend_panel.dart';

import '../../features/about/presentation/screens/about_screen.dart';
import '../../features/auth/presentation/screens/email_verification_screen.dart';
import '../../features/auth/presentation/screens/login_screen.dart';
import '../../features/auth/presentation/screens/register_screen.dart';
import '../../features/carte_grise/presentation/screens/carte_grise_result_screen.dart';
import '../../features/carte_grise/presentation/screens/scan_carte_grise_screen.dart';
import '../../features/constat/presentation/screens/accident_info_screen.dart';
import '../../features/constat/presentation/screens/accident_reconstruction_screen.dart';
import '../../features/constat/presentation/screens/constat_intro_screen.dart';
import '../../features/constat/presentation/screens/constat_review_screen.dart';
import '../../features/constat/presentation/screens/constat_signature_screen.dart';
import '../../features/constat/presentation/screens/constat_success_screen.dart';
import '../../features/constat/presentation/screens/driver_info_screen.dart';
import '../../features/constat/presentation/screens/insurance_info_screen.dart';
import '../../features/constat/presentation/screens/photos_damage_screen.dart';
import '../../features/constat/presentation/screens/vehicle_info_screen.dart';
import '../../features/admin/presentation/screens/admin_constat_detail_screen.dart';
import '../../features/admin/presentation/screens/admin_dashboard_screen.dart';
import '../../features/admin/presentation/screens/admin_users_screen.dart';
import '../../features/admin/presentation/screens/admin_approved_reports_screen.dart';
import '../../features/history/presentation/screens/constat_detail_screen.dart';
import '../../features/history/presentation/screens/party_b_info_screen.dart';
import '../../features/history/presentation/screens/history_screen.dart';
import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/notifications/presentation/screens/notifications_screen.dart';
import '../../features/admin/presentation/screens/admin_insurance_requests_screen.dart';
import '../../features/profile/presentation/screens/insurance_change_request_screen.dart';
import '../../features/profile/presentation/screens/insurance_profile_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../../features/assurance/presentation/screens/assurance_result_screen.dart';
import '../../features/assurance/presentation/screens/scan_assurance_screen.dart';
import '../../features/permis/presentation/screens/permis_result_screen.dart';
import '../../features/permis/presentation/screens/scan_permis_screen.dart';
import '../../features/scan/presentation/screens/ocr_test_screen.dart';
import '../../features/scan/presentation/screens/preview_screen.dart';
import '../../features/scan/presentation/screens/processing_screen.dart';
import '../../features/scan/presentation/screens/result_screen.dart';
import '../../features/scan/presentation/screens/scan_screen.dart';
import '../../features/settings/presentation/screens/settings_screen.dart';
import '../../features/splash/presentation/screens/splash_screen.dart';
import 'route_names.dart';

// Bridges a Riverpod provider into a ChangeNotifier so GoRouter's
// refreshListenable re-evaluates the redirect when the Firestore role loads.
class _RiverpodChangeNotifier extends ChangeNotifier {
  _RiverpodChangeNotifier(Ref ref, ProviderListenable<dynamic> provider) {
    _subscription = ref.listen(provider, (_, _) => notifyListeners());
  }

  late final ProviderSubscription<dynamic> _subscription;

  @override
  void dispose() {
    _subscription.close();
    super.dispose();
  }
}

Provider<GoRouter> get appRouterProvider => _appRouterProvider;

final _appRouterProvider = Provider<GoRouter>((ref) {
  final auth = LocalBackendConfig.enabled
      ? null
      : ref.watch(appSessionAuthProvider);

  // Fires whenever Riverpod session state changes (including when role loads
  // from Firestore), so GoRouter re-runs the redirect guard reactively.
  final sessionNotifier = _RiverpodChangeNotifier(
    ref,
    appSessionProvider.select(
      (session) =>
          (userId: session.currentUser.id, role: session.currentUser.role),
    ),
  );

  return GoRouter(
    initialLocation: RouteNames.splashPath,
    refreshListenable: Listenable.merge([
      _GoRouterRefreshStream(auth?.authStateChanges() ?? const Stream.empty()),
      if (LocalBackendConfig.enabled)
        _RiverpodChangeNotifier(ref, localAuthProvider),
      sessionNotifier,
    ]),
    redirect: (context, state) {
      final isLoggedIn = LocalBackendConfig.enabled
          ? ref.read(localAuthProvider) != null
          : auth!.currentUser != null;
      // Local auth has no Firebase email verification gate. Do not alter profile verification metadata.
      final emailVerified = LocalBackendConfig.enabled
          ? isLoggedIn
          : auth!.currentUser?.emailVerified ?? false;
      final loc = state.matchedLocation;
      if (!(LocalBackendConfig.enabled && LocalBackendConfig.isE2E) &&
          {
            RouteNames.driverProfilePath,
            RouteNames.vehicleProfilePath,
          }.contains(loc)) {
        return RouteNames.profilePath;
      }

      if (LocalBackendConfig.enabled &&
          loc != '/local-unavailable' &&
          !{
            if (LocalBackendConfig.isE2E) RouteNames.registerPath,
            if (LocalBackendConfig.isE2E) ...[
              RouteNames.driverProfilePath,
              RouteNames.vehicleProfilePath,
              RouteNames.insuranceProfilePath,
              RouteNames.settingsPath,
              RouteNames.aboutPath,
              RouteNames.insuranceChangeRequestPath,
              RouteNames.scanPath,
              RouteNames.scanPermisPath,
              RouteNames.permisResultPath,
              RouteNames.scanCarteGrisePath,
              RouteNames.carteGriseResultPath,
              RouteNames.scanAssurancePath,
              RouteNames.assuranceResultPath,
              RouteNames.notificationsPath,
              RouteNames.driverInfoPath,
              RouteNames.vehicleInfoPath,
              RouteNames.insuranceInfoPath,
              RouteNames.photosDamagePath,
              RouteNames.accidentReconstructionPath,
              RouteNames.constatReviewPath,
              RouteNames.constatSignaturePath,
              RouteNames.constatSuccessPath,
              '/history/constat/:id',
              '/history/constat/:id/party-b-info',
            ],
            RouteNames.splashPath,
            RouteNames.loginPath,
            RouteNames.homePath,
            RouteNames.profilePath,
            RouteNames.historyPath,
            RouteNames.constatIntroPath,
            RouteNames.accidentInfoPath,
          }.contains(state.fullPath ?? loc)) {
        return '/local-unavailable';
      }

      final isAuthRoute =
          loc == RouteNames.loginPath || loc == RouteNames.registerPath;
      final isSplashRoute = loc == RouteNames.splashPath;
      final isEmailVerificationRoute = loc == RouteNames.emailVerificationPath;

      if (!isLoggedIn && !isAuthRoute && !isSplashRoute) {
        return RouteNames.loginPath;
      }

      if (isLoggedIn) {
        // Block unverified users from all routes except verification & splash.
        if (!emailVerified && !isEmailVerificationRoute && !isSplashRoute) {
          return RouteNames.emailVerificationPath;
        }

        // Once verified, leave the verification screen.
        if (emailVerified && isEmailVerificationRoute) {
          return RouteNames.homePath;
        }

        // Verified user on auth route → home.
        if (emailVerified && isAuthRoute) {
          return RouteNames.homePath;
        }

        // Admin guard: block if role is null (still loading) OR not admin.
        final isAdminRoute = loc.startsWith('/admin');
        if (isAdminRoute) {
          final session = ref.read(appSessionProvider);
          final role = session.currentUser.role;
          if (role == null || !session.currentUser.isAdmin) {
            return RouteNames.homePath;
          }
        }
      }

      if (LocalBackendConfig.enabled &&
          {
            RouteNames.accidentInfoPath,
            RouteNames.driverInfoPath,
            RouteNames.vehicleInfoPath,
            RouteNames.insuranceInfoPath,
            RouteNames.photosDamagePath,
            RouteNames.accidentReconstructionPath,
            RouteNames.constatReviewPath,
            RouteNames.constatSignaturePath,
          }.contains(loc) &&
          ref.read(appSessionProvider).activeConstat?.status !=
              ConstatStatus.draft) {
        return RouteNames.homePath;
      }
      return null;
    },

    // liste mte3 kol routes mte3 application
    routes: [
      GoRoute(
        path: '/local-unavailable',
        builder: (_, _) => const LocalBackendUnavailable(),
      ),
      GoRoute(
        path: RouteNames.splashPath,
        name: RouteNames.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: RouteNames.loginPath,
        name: RouteNames.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: RouteNames.registerPath,
        name: RouteNames.register,
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: RouteNames.emailVerificationPath,
        name: RouteNames.emailVerification,
        builder: (context, state) => const EmailVerificationScreen(),
      ),

      // route mte3 home ba3d login
      GoRoute(
        path: RouteNames.homePath,
        name: RouteNames.home,
        builder: (context, state) => const HomeScreen(),
      ),
      GoRoute(
        path: RouteNames.profilePath,
        name: RouteNames.profile,
        builder: (context, state) =>
            LocalBackendConfig.enabled && !LocalBackendConfig.isE2E
            ? const LocalBackendProfiles()
            : const ProfileScreen(),
      ),
      GoRoute(
        path: RouteNames.driverProfilePath,
        builder: (_, _) => const DriverInfoScreen(editProfile: true),
      ),
      GoRoute(
        path: RouteNames.vehicleProfilePath,
        builder: (_, state) => VehicleInfoScreen(
          editProfile: true,
          initialManufacturerType: switch (state.extra) {
            (manufacturerType: final String value) => value,
            _ => null,
          },
        ),
      ),
      GoRoute(
        path: RouteNames.insuranceProfilePath,
        name: RouteNames.insuranceProfile,
        builder: (context, state) => const InsuranceProfileScreen(),
      ),
      GoRoute(
        path: RouteNames.insuranceChangeRequestPath,
        name: RouteNames.insuranceChangeRequest,
        builder: (context, state) => const InsuranceChangeRequestScreen(),
      ),
      GoRoute(
        path: RouteNames.scanPath,
        name: RouteNames.scan,
        builder: (context, state) => const ScanScreen(),
      ),
      GoRoute(
        path: RouteNames.ocrTestPath,
        name: RouteNames.ocrTest,
        builder: (context, state) => const OcrTestScreen(),
      ),
      GoRoute(
        path: RouteNames.scanCarteGrisePath,
        name: RouteNames.scanCarteGrise,
        builder: (context, state) => const ScanCarteGriseScreen(),
      ),
      GoRoute(
        path: RouteNames.carteGriseResultPath,
        name: RouteNames.carteGriseResult,
        builder: (context, state) => CarteGriseResultScreen(
          existingFields: state.extra is Map<String, String>
              ? state.extra as Map<String, String>
              : null,
        ),
      ),
      GoRoute(
        path: RouteNames.scanPermisPath,
        name: RouteNames.scanPermis,
        builder: (context, state) => const ScanPermisScreen(),
      ),
      GoRoute(
        path: RouteNames.permisResultPath,
        name: RouteNames.permisResult,
        builder: (context, state) =>
            PermisResultScreen.fromRouteExtra(state.extra),
      ),
      GoRoute(
        path: RouteNames.scanAssurancePath,
        name: RouteNames.scanAssurance,
        builder: (context, state) {
          final (origin: origin, existingFields: existingFields) =
              insuranceScanRouteExtra(state.extra);
          return ScanAssuranceScreen(
            origin: origin,
            existingFields: existingFields,
          );
        },
      ),
      GoRoute(
        path: RouteNames.assuranceResultPath,
        name: RouteNames.assuranceResult,
        builder: (context, state) {
          final (origin: origin, existingFields: existingFields) =
              insuranceScanRouteExtra(state.extra);
          return AssuranceResultScreen(
            origin: origin,
            existingFields: existingFields,
          );
        },
      ),
      GoRoute(
        path: RouteNames.previewPath,
        name: RouteNames.preview,
        builder: (context, state) => const PreviewScreen(),
      ),
      GoRoute(
        path: RouteNames.processingPath,
        name: RouteNames.processing,
        builder: (context, state) => const ProcessingScreen(),
      ),
      GoRoute(
        path: RouteNames.resultPath,
        name: RouteNames.result,
        builder: (context, state) => const ResultScreen(),
      ),
      GoRoute(
        path: RouteNames.historyPath,
        name: RouteNames.history,
        builder: (context, state) =>
            LocalBackendConfig.enabled && !LocalBackendConfig.isE2E
            ? const LocalBackendHistory()
            : const HistoryScreen(),
      ),
      GoRoute(
        path: RouteNames.notificationsPath,
        name: RouteNames.notifications,
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: RouteNames.settingsPath,
        name: RouteNames.settings,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: RouteNames.aboutPath,
        name: RouteNames.about,
        builder: (context, state) => const AboutScreen(),
      ),
      GoRoute(
        path: RouteNames.constatIntroPath,
        name: RouteNames.constatIntro,
        builder: (context, state) => const ConstatIntroScreen(),
      ),
      GoRoute(
        path: RouteNames.accidentInfoPath,
        name: RouteNames.accidentInfo,
        builder: (context, state) => const AccidentInfoScreen(),
      ),
      GoRoute(
        path: RouteNames.driverInfoPath,
        name: RouteNames.driverInfo,
        builder: (context, state) => const DriverInfoScreen(),
      ),
      GoRoute(
        path: RouteNames.vehicleInfoPath,
        name: RouteNames.vehicleInfo,
        builder: (context, state) => VehicleInfoScreen(
          initialManufacturerType: switch (state.extra) {
            (manufacturerType: final String value) => value,
            _ => null,
          },
        ),
      ),
      GoRoute(
        path: RouteNames.insuranceInfoPath,
        name: RouteNames.insuranceInfo,
        builder: (context, state) => const InsuranceInfoScreen(),
      ),
      GoRoute(
        path: RouteNames.photosDamagePath,
        name: RouteNames.photosDamage,
        builder: (context, state) => const PhotosDamageScreen(),
      ),
      GoRoute(
        path: RouteNames.accidentReconstructionPath,
        name: RouteNames.accidentReconstruction,
        builder: (context, state) => AccidentReconstructionScreen(
          returnToReview: state.uri.queryParameters['retour'] == 'verification',
        ),
      ),
      GoRoute(
        path: RouteNames.constatReviewPath,
        name: RouteNames.constatReview,
        builder: (context, state) => const ConstatReviewScreen(),
      ),
      GoRoute(
        path: RouteNames.constatSignaturePath,
        name: RouteNames.constatSignature,
        builder: (context, state) => const ConstatSignatureScreen(),
      ),
      GoRoute(
        path: RouteNames.constatSuccessPath,
        name: RouteNames.constatSuccess,
        builder: (context, state) => const ConstatSuccessScreen(),
      ),
      GoRoute(
        // route detail constat, id howa constatId
        path: '/history/constat/:id',
        name: RouteNames.constatDetail,
        builder: (context, state) {
          // njibou constatId mel url
          final id = state.pathParameters['id'] ?? '';
          // njibou ownerUid ken mawjoud fil query
          final ownerUid = state.uri.queryParameters['ownerUid'];
          // n7ellou detail constat bel id w ownerUid
          return ConstatDetailScreen(constatId: id, ownerUid: ownerUid);
        },
        routes: [
          GoRoute(
            path: 'party-b-info',
            name: 'party-b-info',
            builder: (context, state) {
              final id = state.pathParameters['id'] ?? '';
              final ownerUid = state.uri.queryParameters['ownerUid'];
              return LocalBackendConfig.enabled
                  ? FastifyPartyBReviewScreen(constatId: id, ownerUid: ownerUid)
                  : PartyBInfoScreen(constatId: id, ownerUid: ownerUid);
            },
          ),
        ],
      ),
      GoRoute(
        path: RouteNames.adminDashboardPath,
        name: RouteNames.adminDashboard,
        builder: (context, state) => const AdminDashboardScreen(),
        routes: [
          GoRoute(
            path: 'constat/:id',
            name: RouteNames.adminConstatDetail,
            builder: (context, state) {
              final id = state.pathParameters['id'] ?? '';
              return AdminConstatDetailScreen(constatId: id);
            },
          ),
          GoRoute(
            path: 'users',
            name: RouteNames.adminUsers,
            builder: (context, state) => const AdminUsersScreen(),
          ),
          GoRoute(
            path: 'approved-reports',
            name: RouteNames.adminApprovedReports,
            builder: (context, state) => const AdminApprovedReportsScreen(),
          ),
          GoRoute(
            path: 'insurance-requests',
            name: RouteNames.adminInsuranceRequests,
            builder: (context, state) => const AdminInsuranceRequestsScreen(),
          ),
        ],
      ),
    ],
  );
});

// classe t7awel firebase auth stream l changenotifier
class _GoRouterRefreshStream extends ChangeNotifier {
  _GoRouterRefreshStream(Stream<dynamic> stream) {
    _subscription = stream.asBroadcastStream().listen((_) => notifyListeners());
  }
  // subscription mte3 firebase auth stream
  late final StreamSubscription<dynamic> _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}
