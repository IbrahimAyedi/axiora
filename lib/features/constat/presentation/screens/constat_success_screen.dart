import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/insurance_summary_mapper.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/axiora_reveal.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/section_card.dart';

// screen mte3 success ba3d ma user ysubmiti constat
// ywarri summary w approval status ken fama Party B
class ConstatSuccessScreen extends ConsumerWidget {
  const ConstatSuccessScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // nwatchiw session bech njibou active constat
    final session = ref.watch(appSessionProvider);

    // constat eli tsubmita
    final constat = session.activeConstat;
    if (constat == null || constat.status != ConstatStatus.submitted) {
      return AppPageScaffold(
        backFallback: RouteNames.homePath,
        title: 'Suivi de la déclaration',
        body: Column(
          children: [
            const EmptyState(
              message: 'Confirmation indisponible',
              subtitle:
                  'Consultez votre historique pour retrouver l’état du dossier.',
              icon: Icons.assignment_outlined,
            ),
            AppButton(
              label: 'Voir l’historique',
              onPressed: () => context.go(RouteNames.historyPath),
            ),
          ],
        ),
      );
    }

    // theme mte3 app
    final theme = Theme.of(context);

    // insurance snapshot mte3 Party A
    final partyASnap =
        constat.partyAInsuranceSnapshot ?? constat.insuranceSnapshot;

    // insurance target mte3 Party B
    final partyBSnap = constat.partyBTargetInsuranceSnapshot;

    // true ken fama other party insurance
    final hasPartyB = partyBSnap != null;

    // approval status: none, pending, accepted, rejected
    final approvalStatus = constat.approvalStatus;
    final awaitingPartyB = constat.awaitsPartyBRegistration;

    return AppPageScaffold(
      backFallback: RouteNames.homePath,
      title: 'Déclaration enregistrée',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.gutter),
            decoration: BoxDecoration(
              color: AppColors.successLight,
              borderRadius: BorderRadius.circular(AppRadius.hero),
              border: Border.all(
                color: AppColors.success.withValues(alpha: .24),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AxioraReveal(
                  child: Icon(
                    Icons.task_alt_outlined,
                    size: 48,
                    color: AppColors.success,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Votre constat a été enregistré',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                if (awaitingPartyB) ...[
                  const AppBadge(
                    label: 'En attente d’identification de la partie B',
                    icon: Icons.schedule_outlined,
                    backgroundColor: AppColors.warningLight,
                    foregroundColor: AppColors.warning,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                ],
                Text(
                  awaitingPartyB
                      ? 'La partie B recevra une notification après validation indépendante de son contrat.'
                      : _submissionMessage(hasPartyB, approvalStatus),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // section mte3 submission summary
          SectionCard(
            title: 'Récapitulatif de la soumission',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SummaryRow('Numéro de référence', constat.referenceNumber),
                _SummaryRow('Statut', constat.workflowLabel),

                if (constat.submittedAt != null)
                  _SummaryRow(
                    'Soumis le',
                    _formatDateTime(constat.submittedAt!),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // section mte3 vehicle summary
          SectionCard(
            title: 'Véhicule',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SummaryRow(
                  'Immatriculation',
                  (constat.vehicleSnapshot?['plateNumber'] as String?) ?? '--',
                ),
                _SummaryRow(
                  'Marque',
                  (constat.vehicleSnapshot?['brand'] as String?) ?? '--',
                ),
                _SummaryRow(
                  'Modèle',
                  (constat.vehicleSnapshot?['model'] as String?) ?? '--',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          SectionCard(
            title: 'Mon assurance (Partie A)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SummaryRow(
                  'Compagnie',
                  InsuranceSummaryMapper.companyName(
                    partyASnap,
                    fallback: session.mainInsuranceProfile,
                  ),
                ),
                _SummaryRow(
                  'Numéro d\'assurance',
                  InsuranceSummaryMapper.contractNumber(
                    partyASnap,
                    fallback: session.mainInsuranceProfile,
                  ),
                ),
              ],
            ),
          ),

          if (hasPartyB && !awaitingPartyB) ...[
            const SizedBox(height: 16),

            SectionCard(
              title: 'Assurance autre partie',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SummaryRow(
                    'Compagnie',
                    InsuranceSummaryMapper.companyName(partyBSnap),
                  ),
                  _SummaryRow(
                    'Numéro d\'assurance',
                    InsuranceSummaryMapper.contractNumber(partyBSnap),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Statut d\'approbation',
              child: _ApprovalStatusRow(approvalStatus: approvalStatus),
            ),
          ],
          const SizedBox(height: 16),

          SectionCard(
            title: 'Actions',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppButton(
                  label: 'Consulter le dossier',
                  icon: Icons.assignment_outlined,
                  variant: AppButtonVariant.secondary,
                  onPressed: () =>
                      context.push(RouteNames.constatDetailPath(constat.id)),
                ),
                const SizedBox(height: AppSpacing.sm),
                AppButton(
                  label: 'Retour au tableau de bord',
                  icon: Icons.home_outlined,
                  onPressed: () => context.go(RouteNames.homePath),
                ),
                const SizedBox(height: 12),

                AppButton(
                  label: 'Voir l\'historique',
                  icon: Icons.history_outlined,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => context.go(RouteNames.historyPath),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// widget ywarri approval status b icon w color
class _ApprovalStatusRow extends StatelessWidget {
  const _ApprovalStatusRow({required this.approvalStatus});

  // approval status mte3 constat
  final String approvalStatus;

  @override
  Widget build(BuildContext context) {
    final IconData icon;
    final Color color;
    final String label;

    // nختارو icon/color/message حسب approval status
    switch (approvalStatus) {
      case 'pending':
        icon = Icons.pending_outlined;
        color = Colors.orange.shade700;
        label = 'En attente de confirmation de la partie B';
      case 'accepted':
        icon = Icons.check_circle_outline;
        color = Colors.green.shade700;
        label = 'Confirmé par la partie B';
      case 'rejected':
        icon = Icons.cancel_outlined;
        color = Colors.red.shade700;
        label = 'Refusé par la partie B';
      default:
        icon = Icons.hourglass_empty_outlined;
        color = Colors.grey.shade600;
        label = 'Envoi de la demande d\'approbation…';
    }

    return Row(
      children: [
        // status icon
        Icon(icon, color: color),
        const SizedBox(width: 12),

        // status label
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}

// row reusable taffichi label w value fi summary
class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.label, this.value);

  // label mte3 field
  final String label;

  // value mte3 field
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // label
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.labelMedium),
          ),
          const SizedBox(width: 16),

          // value
          Expanded(
            child: Text(
              value.isEmpty ? '--' : value,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}

// message mte3 success يتبدل حسب fama Party B w approval status
String _submissionMessage(bool hasPartyB, String approvalStatus) {
  if (!hasPartyB) return 'Vous pouvez suivre le dossier dans votre historique.';
  return switch (approvalStatus) {
    'pending' => 'La confirmation de la partie B est attendue.',
    'accepted' => 'La partie B a confirmé le constat.',
    'rejected' => 'La partie B a refusé le constat.',
    _ => 'Vous pouvez suivre le dossier dans votre historique.',
  };
}

// tformat DateTime l string readable
String _formatDateTime(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  final hour = value.hour.toString().padLeft(2, '0');
  final minute = value.minute.toString().padLeft(2, '0');
  return '${value.year}-$month-$day $hour:$minute';
}
