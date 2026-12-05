import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/providers/notifications_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/axiora_reveal.dart';

class PartyBInvitationActions extends ConsumerStatefulWidget {
  const PartyBInvitationActions({required this.constatId, super.key});

  final String constatId;

  @override
  ConsumerState<PartyBInvitationActions> createState() =>
      _PartyBInvitationActionsState();
}

class _PartyBInvitationActionsState
    extends ConsumerState<PartyBInvitationActions> {
  bool _working = false;

  Future<void> _manage({required bool revoke}) async {
    if (_working) return;
    setState(() => _working = true);
    final backend = ref.read(localBackendProvider);
    try {
      if (revoke) {
        await backend.revokePartyBInvitation(widget.constatId);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Invitation révoquée.')));
        }
        return;
      }
      final code = await backend.issuePartyBInvitation(widget.constatId);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        animationStyle: AppMotion.overlay(context),
        builder: (context) => AlertDialog(
          scrollable: true,
          icon: const Icon(Icons.lock_outline_rounded),
          title: const Text('Invitation pour la partie B'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Transmettez ce code en privé à la partie B. Il est valable '
                '24 heures et remplace le code précédent.',
              ),
              const SizedBox(height: AppSpacing.sm),
              AxioraReveal(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.deepNavy,
                    borderRadius: BorderRadius.circular(AppRadius.input),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: SelectableText(
                      code,
                      style: const TextStyle(
                        color: AppColors.darkTextPrimary,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fermer'),
            ),
          ],
        ),
      );
    } on LocalBackendException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'La partie B utilise le code depuis ses notifications. Transmettez-le en privé.',
      ),
      const SizedBox(height: AppSpacing.sm),
      AppButton(
        label: 'Générer ou remplacer l’invitation',
        icon: Icons.person_add_alt_1,
        busy: _working,
        onPressed: _working ? null : () => _manage(revoke: false),
      ),
      TextButton(
        onPressed: _working ? null : () => _manage(revoke: true),
        child: const Text('Révoquer l’invitation'),
      ),
    ],
  );
}

Future<void> claimPartyBInvitation(BuildContext context, WidgetRef ref) async {
  final backend = ref.read(localBackendProvider);
  final owner = backend.owner;
  var code = '';
  final invitation = await showDialog<String>(
    context: context,
    animationStyle: AppMotion.overlay(context),
    builder: (context) => AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.key_outlined),
      title: const Text('Rejoindre un constat'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Confirmez d’abord vos profils conducteur, véhicule et assurance. '
            'Saisissez ensuite le code transmis par la partie A.',
          ),
          const SizedBox(height: 12),
          TextField(
            onChanged: (value) => code = value.trim(),
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Code d’invitation'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(code),
          child: const Text('Rejoindre'),
        ),
      ],
    ),
  );
  if (invitation == null || !context.mounted || backend.owner != owner) return;
  try {
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(invitation)) {
      throw const LocalBackendException('Vérifiez le format du code.');
    }
    await backend.claimPartyBInvitation(invitation);
    if (!context.mounted || backend.owner != owner) return;
    await ref.read(notificationsProvider.notifier).loadNotifications();
    if (!context.mounted || backend.owner != owner) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Constat associé à votre compte.')),
    );
  } on LocalBackendException catch (error) {
    if (!context.mounted || backend.owner != owner) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error.status == 404
              ? 'Invitation indisponible. Vérifiez le code et vos profils confirmés.'
              : error.message,
        ),
      ),
    );
  }
}
