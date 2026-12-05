import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_theme.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/axiora_reveal.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/providers/app_session_provider.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  bool _showButtons = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkSession());
  }

  Future<void> _checkSession() async {
    if (!mounted) return;

    if (LocalBackendConfig.enabled) {
      context.go(
        ref.read(localAuthProvider) == null
            ? RouteNames.loginPath
            : RouteNames.homePath,
      );
      return;
    }
    User? currentUser;
    try {
      final auth = ref.read(appSessionAuthProvider);
      currentUser = auth.currentUser;
      // The initial event arrives after Firebase restores the saved session.
      currentUser = await auth.authStateChanges().first;
    } catch (_) {
      // A temporary auth service failure must not discard a saved session.
    }

    if (!mounted) return;
    if (currentUser != null) {
      context.go(
        currentUser.emailVerified
            ? RouteNames.homePath
            : RouteNames.emailVerificationPath,
      );
      return;
    }
    setState(() => _showButtons = true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.navySystemUi,
      child: Scaffold(
        backgroundColor: AppColors.midnightNavy,
        body: DecoratedBox(
          decoration: const BoxDecoration(gradient: AppGradients.splash),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 420),
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AxioraReveal(
                            child: Column(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.hero,
                                  ),
                                  child: Image.asset(
                                    'assets/images/logo.png',
                                    width: 88,
                                    height: 88,
                                    cacheWidth: 264,
                                    excludeFromSemantics: true,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.lg),
                                Text(
                                  'Axiora',
                                  style: text.displaySmall?.copyWith(
                                    color: AppColors.darkTextPrimary,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  'Votre constat automobile',
                                  textAlign: TextAlign.center,
                                  style: text.bodyLarge?.copyWith(
                                    color: AppColors.darkTextSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxl),
                          AnimatedSwitcher(
                            duration: AppMotion.resolve(
                              context,
                              AppMotion.standard,
                            ),
                            child: _showButtons
                                ? const _CtaButtons()
                                : const _LoadingIndicator(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CtaButtons extends StatelessWidget {
  const _CtaButtons();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Primary — Se connecter
        SizedBox(
          height: 56,
          child: ElevatedButton(
            onPressed: () => context.go(RouteNames.loginPath),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: AppColors.deepNavy,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              textStyle: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
            child: const Text('Se connecter'),
          ),
        ),
        const SizedBox(height: 12),

        // Secondary — Créer un compte
        SizedBox(
          height: 56,
          child: OutlinedButton(
            onPressed: () => context.push(RouteNames.registerPath),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(
                color: Colors.white.withValues(alpha: 0.40),
                width: 1.4,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              textStyle: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
            child: const Text('Créer un compte'),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Loading indicator (shown while session is being checked)
// ─────────────────────────────────────────────────────────────────────────────

class _LoadingIndicator extends StatelessWidget {
  const _LoadingIndicator();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SizedBox(
        width: 26,
        height: 26,
        child: CircularProgressIndicator(
          color: AppColors.aiCyan,
          strokeWidth: 2.5,
        ),
      ),
    );
  }
}
