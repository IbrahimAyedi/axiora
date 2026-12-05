import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/services/cloud_functions_service.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/storage/cache_keys.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/app_route_back.dart';
import '../widgets/auth_form.dart';
import '../widgets/auth_icon.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();

  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _insuranceNumberController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _submitting = false;
  bool _hidePassword = true;
  bool _hideConfirmation = true;

  Future<void> _rollbackIncompleteRegistration() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await user.delete();
    } catch (deleteError) {
      debugPrint(
        '[Register] Failed to delete incomplete Auth account: $deleteError',
      );
      try {
        await FirebaseAuth.instance.signOut();
      } catch (signOutError) {
        debugPrint(
          '[Register] Failed to sign out incomplete account: $signOutError',
        );
      }
    }
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _phoneController.dispose();
    _insuranceNumberController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  // ── Business logic — TRUSTED BACKEND REGISTRATION ──────────────────────────

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    if (mounted) setState(() => _submitting = true);

    if (LocalBackendConfig.enabled) {
      try {
        await ref
            .read(localBackendProvider)
            .register(_emailController.text.trim(), _passwordController.text);
        if (!mounted) return;
        _passwordController.clear();
        _confirmPasswordController.clear();
        context.go(RouteNames.loginPath);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Demande reçue. La création du compte n’est pas confirmée. Connectez-vous séparément.',
            ),
          ),
        );
      } on LocalBackendException catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(error.message)));
        }
      } finally {
        if (mounted) {
          _passwordController.clear();
          _confirmPasswordController.clear();
          setState(() => _submitting = false);
        }
      }
      return;
    }

    try {
      // Step 1: Create Firebase Auth account
      await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );

      // Step 2: Call trusted backend for registration
      // Backend will create users/{uid} and insurance_users/{number}
      try {
        await CloudFunctionsService.instance.registerUser(
          firstName: _firstNameController.text.trim(),
          lastName: _lastNameController.text.trim(),
          phone: _phoneController.text.trim(),
          insuranceNumber: _insuranceNumberController.text.trim(),
        );
      } on CloudFunctionsServiceException catch (e) {
        debugPrint(
          '[Register] registerUser callable failed: ${e.code} - ${e.message}',
        );

        // Handle specific callable errors
        String message;
        switch (e.code) {
          case 'already-exists':
            message = "Ce numéro d'assurance est déjà enregistré.";
            break;
          case 'invalid-argument':
            message = e.message;
            break;
          case 'failed-precondition':
            message = 'Erreur de cohérence. Veuillez contacter le support.';
            break;
          case 'unauthenticated':
            message = 'Session expirée. Reconnectez-vous.';
            break;
          default:
            message = 'Inscription échouée. Veuillez réessayer.';
        }

        // Registration is only successful when the trusted profile and
        // insurance mapping exist. Never leave an Auth-only account behind.
        await _rollbackIncompleteRegistration();

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), backgroundColor: AppColors.error),
        );
        return;
      } catch (e) {
        debugPrint('[Register] registerUser unexpected error: $e');
        await _rollbackIncompleteRegistration();

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Inscription échouée. Vérifiez votre connexion.'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }

      // Step 3: Send verification email
      try {
        debugPrint('[Auth] Sending verification email');
        await FirebaseAuth.instance.currentUser?.sendEmailVerification();
        debugPrint('[Auth] Verification email sent successfully.');
      } catch (e) {
        final code = e is FirebaseAuthException ? e.code : 'unknown';
        final msg = e is FirebaseAuthException
            ? (e.message ?? e.toString())
            : e.toString();
        debugPrint('[Auth] sendEmailVerification failed — code: $code');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                "Impossible d'envoyer l'e-mail de vérification : $msg",
              ),
              backgroundColor: AppColors.warning,
            ),
          );
        }
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(CacheKeys.rememberMe, true);

      if (!mounted) return;
      context.go(RouteNames.emailVerificationPath);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;

      String message;
      switch (e.code) {
        case 'email-already-in-use':
          message = 'Un compte existe déjà pour cet e-mail.';
          break;
        case 'weak-password':
          message = 'Le mot de passe est trop faible.';
          break;
        case 'invalid-email':
          message = 'Adresse e-mail invalide.';
          break;
        default:
          message = 'Inscription échouée. Veuillez réessayer.';
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible de créer le profil. Veuillez réessayer.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const e2e = LocalBackendConfig.enabled && LocalBackendConfig.isE2E;
    void returnToLogin() => popOrGo(context, RouteNames.loginPath);

    return AppRouteBack(
      fallback: RouteNames.loginPath,
      child: AuthPage(
        title: 'Créer votre espace',
        description: 'Préparez vos prochains constats avec Axiora.',
        formKey: _formKey,
        onBack: returnToLogin,
        alternatePrompt: 'Déjà un compte ?',
        alternateLabel: 'Se connecter',
        onAlternate: returnToLogin,
        fields: [
          if (e2e) ...[
            const Text(
              'Utilisez votre adresse e-mail. Vous pourrez vous connecter après la création du compte.',
            ),
            const SizedBox(height: AppSpacing.md),
          ] else ...[
            const _SectionHeader(
              icon: AuthGlyph.person,
              label: 'Informations personnelles',
            ),
            const SizedBox(height: AppSpacing.sm),
            _nameFields(),
            const SizedBox(height: AppSpacing.sm),
            AuthField(
              label: 'Téléphone',
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              icon: AuthGlyph.phone,
              hint: '+216 00 000 000',
              validator: Validators.phone,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          AuthField(
            label: 'Adresse e-mail',
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            icon: AuthGlyph.mail,
            hint: 'exemple@email.com',
            validator: Validators.email,
          ),
          if (!e2e) ...[
            const _SectionSeparator(),
            const _SectionHeader(icon: AuthGlyph.shield, label: 'Assurance'),
            const SizedBox(height: AppSpacing.sm),
            AuthField(
              label: "Numéro d'assurance",
              controller: _insuranceNumberController,
              icon: AuthGlyph.card,
              hint: 'INS-2026-0001',
              validator: (value) =>
                  Validators.requiredField(value, label: "Numéro d'assurance"),
            ),
          ],
          const _SectionSeparator(),
          const _SectionHeader(
            icon: AuthGlyph.lock,
            label: 'Sécurité du compte',
          ),
          const SizedBox(height: AppSpacing.sm),
          AuthField(
            label: 'Mot de passe',
            controller: _passwordController,
            obscureText: _hidePassword,
            icon: AuthGlyph.lock,
            visibilityTooltip: _hidePassword
                ? 'Afficher le mot de passe'
                : 'Masquer le mot de passe',
            onToggleVisibility: () =>
                setState(() => _hidePassword = !_hidePassword),
            validator: e2e
                ? (value) =>
                      value == null || value.length < 12 || value.length > 128
                      ? 'Utilisez 12 à 128 caractères'
                      : null
                : Validators.password,
          ),
          const SizedBox(height: AppSpacing.sm),
          AuthField(
            label: 'Confirmer le mot de passe',
            controller: _confirmPasswordController,
            obscureText: _hideConfirmation,
            icon: AuthGlyph.lockCheck,
            visibilityTooltip: _hideConfirmation
                ? 'Afficher la confirmation'
                : 'Masquer la confirmation',
            onToggleVisibility: () =>
                setState(() => _hideConfirmation = !_hideConfirmation),
            validator: (value) =>
                Validators.confirmPassword(value, _passwordController.text),
          ),
          const SizedBox(height: AppSpacing.lg),
          AuthSubmitButton(
            label: 'Créer mon compte',
            progressLabel: 'Création…',
            submitting: _submitting,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }

  Widget _nameFields() {
    final firstName = AuthField(
      label: 'Prénom',
      controller: _firstNameController,
      validator: (value) => Validators.requiredField(value, label: 'Prénom'),
    );
    final lastName = AuthField(
      label: 'Nom',
      controller: _lastNameController,
      validator: (value) => Validators.requiredField(value, label: 'Nom'),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final minimumPairWidth = MediaQuery.textScalerOf(context).scale(160);
        if (constraints.maxWidth < minimumPairWidth) {
          return Column(
            children: [
              firstName,
              const SizedBox(height: AppSpacing.sm),
              lastName,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: firstName),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: lastName),
          ],
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.label});

  final AuthGlyph icon;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: const BoxDecoration(
            color: Color(0x809AC3F3),
            borderRadius: BorderRadius.all(Radius.circular(AppRadius.input)),
          ),
          alignment: Alignment.center,
          child: AuthIcon(icon, size: 18, color: AppColors.deepBlue),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: AppColors.deepBlue,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class _SectionSeparator extends StatelessWidget {
  const _SectionSeparator();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
    child: Divider(height: 1, color: Color(0x40809FBF)),
  );
}
