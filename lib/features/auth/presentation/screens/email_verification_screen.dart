import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/section_card.dart';

class EmailVerificationScreen extends StatefulWidget {
  const EmailVerificationScreen({super.key});

  @override
  State<EmailVerificationScreen> createState() =>
      _EmailVerificationScreenState();
}

class _EmailVerificationScreenState extends State<EmailVerificationScreen> {
  bool _checking = false;
  bool _resending = false;

  String get _email => FirebaseAuth.instance.currentUser?.email ?? '';

  Future<void> _checkVerification() async {
    if (_checking) return;
    setState(() => _checking = true);

    try {
      await FirebaseAuth.instance.currentUser?.reload();
      final user = FirebaseAuth.instance.currentUser;

      if (!mounted) return;

      if (user != null && user.emailVerified) {
        // reload() updates the User object but can leave the cached ID token
        // carrying email_verified=false. Force a new token before entering
        // authenticated OCR/AI flows that enforce the claim server-side.
        await user.getIdToken(true);
        if (!mounted) return;
        context.go(RouteNames.homePath);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Votre e-mail n\'est pas encore vérifié.'),
            backgroundColor: AppColors.warning,
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Erreur lors de la vérification. Réessayez.'),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resendEmail() async {
    if (_resending) return;
    setState(() => _resending = true);

    try {
      debugPrint('[Auth] Resending verification email');
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      debugPrint('[Auth] Verification email resent successfully.');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('E-mail de vérification renvoyé.'),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      final code = e is FirebaseAuthException ? e.code : 'unknown';
      final msg = e is FirebaseAuthException
          ? (e.message ?? e.toString())
          : e.toString();
      debugPrint('[Auth] sendEmailVerification failed — code: $code');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Impossible d'envoyer l'e-mail de vérification : $msg"),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  Future<void> _signOut() async {
    try {
      await FirebaseAuth.instance.signOut();
      if (!mounted) return;
      context.go(RouteNames.loginPath);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Erreur lors de la déconnexion. Réessayez.'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = _email;
    return AppPageScaffold(
      title: 'Vérification e-mail',
      showBackButton: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AxioraPageHeader(
            title: 'Vérifiez votre adresse e-mail',
            icon: Icons.mark_email_unread_outlined,
            subtitle: 'Ouvrez le lien de vérification, puis revenez ici.',
          ),
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: 'Lien de vérification',
            icon: Icons.mail_outline_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (email.isNotEmpty) ...[
                  Text(email, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: AppSpacing.md),
                ],
                AppButton(
                  label: _checking
                      ? 'Vérification…'
                      : 'J’ai vérifié mon e-mail',
                  icon: Icons.verified_outlined,
                  busy: _checking,
                  onPressed: _checking ? null : _checkVerification,
                ),
                const SizedBox(height: AppSpacing.xs),
                AppButton(
                  label: _resending ? 'Envoi…' : 'Renvoyer l’e-mail',
                  variant: AppButtonVariant.secondary,
                  busy: _resending,
                  onPressed: _resending ? null : _resendEmail,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: 'Se déconnecter',
            variant: AppButtonVariant.ghost,
            onPressed: _signOut,
          ),
        ],
      ),
    );
  }
}
