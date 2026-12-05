import '../../../../core/services/local_backend.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/constat_recovery_service.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/section_card.dart';

// Reusable intro wrapper for constat flow entry points.
class ConstatFlowScreen extends ConsumerWidget {
  const ConstatFlowScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.description,
    required this.checklist,
    required this.primaryLabel,
    required this.primaryRoute,
    this.secondaryLabel,
    this.secondaryRoute,
    this.showBackButton = true,
    this.iconColor,
    this.currentStep,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color? iconColor;
  final String description;
  final List<String> checklist;
  final String primaryLabel;
  final String primaryRoute;
  final String? secondaryLabel;
  final String? secondaryRoute;
  final bool showBackButton;
  final int? currentStep;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppPageScaffold(
      title: title,
      subtitle: subtitle,
      showBackButton: showBackButton,
      currentStep: currentStep,
      totalSteps: currentStep == null ? null : 9,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AxioraPageHeader(title: title, icon: icon, subtitle: description),
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: 'Ce que vous allez faire',
            icon: Icons.checklist_rounded,
            iconColor: iconColor,
            child: Column(
              children: [
                for (final item in checklist)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          color: Theme.of(context).colorScheme.primary,
                          size: 18,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(child: Text(item)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // ── Primary action ────────────────────────────────────────────────
          AppButton(
            label: primaryLabel,
            onPressed: () => _onPrimaryPressed(context, ref),
          ),

          if (secondaryLabel != null && secondaryRoute != null) ...[
            const SizedBox(height: 12),
            AppButton(
              label: secondaryLabel!,
              variant: AppButtonVariant.secondary,
              onPressed: () => context.push(secondaryRoute!),
            ),
          ],
        ],
      ),
    );
  }

  // ken user bech ybda constat nouveau (accidentInfoPath) w fama brouillon
  // mkhazen localement, na3rdou dialogue bech y5tar y-reprendih wala ybda nouveau.
  Future<void> _onPrimaryPressed(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(appSessionProvider.notifier);
    final recovery = ref.read(appSessionProvider).recovery.status;

    if (primaryRoute == RouteNames.accidentInfoPath &&
        recovery != ConstatRecoveryStatus.none &&
        recovery != ConstatRecoveryStatus.editableDraft &&
        recovery != ConstatRecoveryStatus.failedSubmission &&
        recovery != ConstatRecoveryStatus.recoveredSubmitted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La récupération locale doit être vérifiée depuis l’accueil avant de créer un nouveau constat.',
          ),
        ),
      );
      return;
    }

    if (primaryRoute == RouteNames.accidentInfoPath &&
        notifier.hasResumableLocalDraft()) {
      final activeId = ref.read(appSessionProvider).activeConstat?.id;
      final resume = await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlay(context),
        builder: (dialogContext) => AlertDialog(
          title: const Text('Brouillon trouvé'),
          content: Text(
            LocalBackendConfig.enabled
                ? 'Reprenez le brouillon ou supprimez-le définitivement pour en créer un nouveau.'
                : 'Un brouillon de constat est en cours. Voulez-vous le reprendre ?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(
                LocalBackendConfig.enabled
                    ? 'Supprimer le brouillon'
                    : 'Nouveau',
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Reprendre'),
            ),
          ],
        ),
      );

      if (!context.mounted || resume == null) return;

      if (resume == true) {
        notifier.restoreLocalDraft();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Brouillon restauré avec succès.')),
        );
        context.push(primaryRoute);
        return;
      }

      final discardResult = await notifier.discardActiveDraft(
        expectedId: activeId,
      );
      if (!context.mounted) return;
      if (discardResult != DraftDiscardResult.success &&
          discardResult != DraftDiscardResult.nothingToDiscard) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Le brouillon n’a pas pu être supprimé en toute sécurité. Vos données sont conservées.',
            ),
          ),
        );
        return;
      }
    }

    await _applyConstatStep(ref, primaryRoute);
    if (!context.mounted) return;
    if (LocalBackendConfig.enabled &&
        ref.read(appSessionProvider).activeConstat == null) {
      return;
    }
    context.push(primaryRoute);
  }
}

Future<void> _applyConstatStep(WidgetRef ref, String route) async {
  final notifier = ref.read(appSessionProvider.notifier);

  switch (route) {
    case RouteNames.accidentInfoPath:
      await notifier.startDraftConstat();
      break;
    case RouteNames.driverInfoPath:
      notifier.updateAccidentStep();
      break;
    case RouteNames.vehicleInfoPath:
      notifier.updateDriverStep();
      break;
    case RouteNames.insuranceInfoPath:
      // Apply vehicle snapshot to the draft before entering the insurance step.
      notifier.updateVehicleStep();
      break;
    case RouteNames.photosDamagePath:
      // Insurance data is saved directly by InsuranceInfoScreen via
      // saveConstatInsuranceDraft() — no additional step action needed here.
      break;
    case RouteNames.constatReviewPath:
      notifier.updateDamageStep();
      break;
    case RouteNames.constatSuccessPath:
      notifier.submitConstat();
      break;
    default:
      break;
  }
}

String? previousConstatRoute(String route) {
  switch (route) {
    case RouteNames.accidentInfoPath:
      return RouteNames.constatIntroPath;
    case RouteNames.driverInfoPath:
      return RouteNames.accidentInfoPath;
    case RouteNames.vehicleInfoPath:
      return RouteNames.driverInfoPath;
    case RouteNames.insuranceInfoPath:
      return RouteNames.vehicleInfoPath;
    case RouteNames.photosDamagePath:
      return RouteNames.insuranceInfoPath;
    case RouteNames.constatReviewPath:
      return RouteNames.photosDamagePath;
    case RouteNames.constatSignaturePath:
      return RouteNames.constatReviewPath;
    case RouteNames.constatSuccessPath:
      return RouteNames.constatSignaturePath;
    default:
      return null;
  }
}
