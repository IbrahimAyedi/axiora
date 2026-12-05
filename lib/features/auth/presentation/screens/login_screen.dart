import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/services/auth_session_recovery_service.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/utils/validators.dart';
import '../widgets/auth_form.dart';
import '../widgets/auth_glass_surface.dart';
import '../widgets/auth_icon.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.sessionRecovery});

  final AuthSessionRecoveryCoordinator? sessionRecovery;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _submitting = false;
  bool _hidePassword = true;

  AuthSessionRecoveryCoordinator get _sessionRecovery =>
      widget.sessionRecovery ?? authSessionRecovery;

  @override
  void initState() {
    super.initState();
    final recoveryMessage = _sessionRecovery.consumePendingLoginMessage();
    if (recoveryMessage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(recoveryMessage)));
      });
    }
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _sendPasswordReset() async {
    if (LocalBackendConfig.enabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Réinitialisation indisponible en mode local.'),
        ),
      );
      return;
    }
    final prefill = _identifierController.text.trim();

    // Dialog owns its own controller via StatefulWidget — avoids the
    // '_dependents.isEmpty' crash that fires when a manually-disposed
    // TextEditingController is still attached during the pop animation.
    final enteredEmail = await showDialog<String>(
      context: context,
      barrierColor: const Color(0xA608142C),
      animationStyle: AppMotion.reduced(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => Theme(
        data: AuthPage.theme,
        child: _ForgotPasswordDialog(initialEmail: prefill),
      ),
    );

    if (enteredEmail == null || enteredEmail.isEmpty || !mounted) return;

    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: enteredEmail);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'E-mail de réinitialisation envoyé. Vérifiez votre boîte mail.',
          ),
          backgroundColor: AppColors.success,
        ),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      final message = switch (e.code) {
        'user-not-found' => 'Aucun compte trouvé pour cet e-mail.',
        'invalid-email' => 'Adresse e-mail invalide.',
        _ => 'Impossible d\'envoyer l\'e-mail. Veuillez réessayer.',
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    if (LocalBackendConfig.enabled) {
      try {
        final user = await ref
            .read(localBackendProvider)
            .login(_identifierController.text.trim(), _passwordController.text);
        _passwordController.clear();
        ref.read(localAuthProvider.notifier).state = user;
        if (mounted) context.go(RouteNames.homePath);
      } on LocalBackendException catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(error.message)));
        }
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
      return;
    }
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _identifierController.text.trim(),
        password: _passwordController.text,
      );
      _sessionRecovery.markAuthenticated();

      // Refresh token so emailVerified reflects the current state.
      await FirebaseAuth.instance.currentUser?.reload();

      if (!mounted) return;

      final emailVerified =
          FirebaseAuth.instance.currentUser?.emailVerified ?? false;
      if (!emailVerified) {
        context.go(RouteNames.emailVerificationPath);
        return;
      }

      context.go(RouteNames.homePath);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);

      String message;
      switch (e.code) {
        case 'user-not-found':
          message = 'Aucun compte trouvé pour cet e-mail.';
          break;
        case 'wrong-password':
          message = 'Mot de passe incorrect.';
          break;
        case 'invalid-email':
          message = 'Adresse e-mail invalide.';
          break;
        case 'invalid-credential':
          message = 'E-mail ou mot de passe incorrect.';
          break;
        default:
          message = 'Connexion échouée. Veuillez réessayer.';
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => AuthPage(
    title: 'Connexion',
    description: 'Retrouvez vos constats et documents.',
    formKey: _formKey,
    alternatePrompt: 'Pas de compte ?',
    alternateLabel: 'Créer un compte',
    onAlternate: () => context.push(RouteNames.registerPath),
    fields: [
      AuthField(
        label: 'Adresse e-mail',
        hint: 'exemple@email.com',
        controller: _identifierController,
        icon: AuthGlyph.mail,
        keyboardType: TextInputType.emailAddress,
        validator: (value) => Validators.requiredField(value, label: 'Email'),
      ),
      const SizedBox(height: AppSpacing.md),
      AuthField(
        label: 'Mot de passe',
        controller: _passwordController,
        obscureText: _hidePassword,
        icon: AuthGlyph.lock,
        validator: Validators.password,
        visibilityTooltip: _hidePassword
            ? 'Afficher le mot de passe'
            : 'Masquer le mot de passe',
        onToggleVisibility: () =>
            setState(() => _hidePassword = !_hidePassword),
      ),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton(
          onPressed: _sendPasswordReset,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, AppSpacing.touchTarget),
          ),
          child: const Text('Mot de passe oublié ?'),
        ),
      ),
      const SizedBox(height: AppSpacing.xs),
      AuthSubmitButton(
        label: 'Se connecter',
        progressLabel: 'Connexion…',
        submitting: _submitting,
        onPressed: _submit,
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// Dialog widget that owns its own TextEditingController so disposal is
// handled by the widget lifecycle — prevents the '_dependents.isEmpty'
// assertion that fires when a controller is disposed while the TextField
// inside the exit animation still holds a reference to it.
// ---------------------------------------------------------------------------

class _ForgotPasswordDialog extends StatefulWidget {
  const _ForgotPasswordDialog({required this.initialEmail});

  final String initialEmail;

  @override
  State<_ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<_ForgotPasswordDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetAnimationDuration: AppMotion.resolve(context, AppMotion.quick),
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      constraints: const BoxConstraints(maxWidth: 420),
      elevation: 0,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      child: AuthGlassSurface(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Align(
                alignment: AlignmentDirectional.centerStart,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0x80F4FAFF),
                    border: Border.fromBorderSide(
                      BorderSide(color: Color(0x8095B9DE)),
                    ),
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(AppSpacing.xs),
                    child: AuthIcon(AuthGlyph.lock, color: AppColors.trustBlue),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Semantics(
                header: true,
                child: Text(
                  'Mot de passe oublié',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              const Text(
                'Saisissez votre adresse e-mail pour recevoir un lien de réinitialisation.',
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _ctrl,
                keyboardType: TextInputType.emailAddress,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Adresse e-mail',
                  prefixIcon: AuthIcon(AuthGlyph.mail),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              AuthSubmitButton(
                label: 'Envoyer',
                submitting: false,
                progressLabel: 'Envoi…',
                onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Align(
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(null),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, AppSpacing.touchTarget),
                  ),
                  child: const Text('Annuler'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
