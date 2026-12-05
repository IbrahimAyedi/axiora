import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/models/history_item.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_loader.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/axiora_main_navigation.dart';
import '../../../../core/widgets/empty_state.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  HistoryItemType? _filter;

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(appSessionProvider);
    final items = session.historyItems
        .where((item) => _filter == null || item.type == _filter)
        .toList();
    final constats = {for (final entry in session.constats) entry.id: entry};

    final status = session.localDossiersStatus;
    final showDossierStatus = _filter != HistoryItemType.scan;
    final loading = showDossierStatus && status == LocalDossiersStatus.loading;
    final unavailable =
        showDossierStatus && status == LocalDossiersStatus.unavailable;
    final refresh = ref.read(appSessionProvider.notifier).refreshLocalBackend;

    return AppPageScaffold(
      title: 'Historique',
      backFallback: RouteNames.homePath,
      scrollBody: false,
      bottomNavigationBar: const AxioraMainNavigation(
        currentPath: RouteNames.historyPath,
      ),
      actions: [
        if (LocalBackendConfig.enabled)
          IconButton(
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: refresh,
          ),
      ],
      body: LayoutBuilder(
        builder: (context, constraints) {
          final gutter = constraints.maxWidth > AppSpacing.readingWidth
              ? (constraints.maxWidth - AppSpacing.readingWidth) / 2 +
                    AppSpacing.gutter
              : AppSpacing.gutter;
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  AppSpacing.md,
                  gutter,
                  AppSpacing.md,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AxioraPageHeader(
                        title: 'Constats et documents',
                        icon: Icons.history_rounded,
                        subtitle:
                            'Retrouvez vos constats et vos numérisations.',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(
                        spacing: AppSpacing.xs,
                        children: [
                          for (final (type, label) in const [
                            (null, 'Tous'),
                            (HistoryItemType.constat, 'Constats'),
                            (HistoryItemType.scan, 'Documents'),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: type == _filter,
                              onSelected: (_) => setState(() => _filter = type),
                            ),
                        ],
                      ),
                      if (loading) ...[
                        const SizedBox(height: AppSpacing.xs),
                        const AppLoader(
                          inline: true,
                          label: 'Actualisation des constats',
                        ),
                      ],
                      if (unavailable)
                        EmptyState(
                          isError: true,
                          icon: Icons.cloud_off_outlined,
                          message: 'Impossible d’actualiser les constats.',
                          actionLabel: LocalBackendConfig.enabled
                              ? 'Réessayer'
                              : null,
                          onAction: LocalBackendConfig.enabled ? refresh : null,
                        ),
                      if (items.isEmpty && !loading && !unavailable)
                        EmptyState(
                          icon: Icons.history_outlined,
                          message: switch (_filter) {
                            HistoryItemType.constat => 'Aucun constat',
                            HistoryItemType.scan => 'Aucun document numérisé',
                            null => 'Aucune activité pour le moment',
                          },
                        ),
                    ],
                  ),
                ),
              ),
              if (items.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    0,
                    gutter,
                    AppSpacing.xl,
                  ),
                  sliver: SliverList.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemBuilder: (context, index) => _HistoryCard(
                      item: items[index],
                      dossier: constats[items[index].referenceId],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Individual card
// ─────────────────────────────────────────────────────────────────────────────

class _HistoryCard extends ConsumerWidget {
  const _HistoryCard({required this.item, required this.dossier});

  final HistoryItem item;
  final Constat? dossier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isConstat = item.type == HistoryItemType.constat;
    final isSubmitted = item.status == 'submitted';
    final status = isConstat ? dossier?.workflowLabel : null;
    final (statusIcon, statusColor, statusBackground) = switch ((
      dossier?.adminReviewStatus,
      dossier?.approvalStatus,
      isSubmitted,
    )) {
      ('approved', _, _) => (
        Icons.check_circle_outline,
        AppColors.success,
        AppColors.successLight,
      ),
      ('rejected', _, _) || (_, 'rejected', _) => (
        Icons.cancel_outlined,
        AppColors.error,
        AppColors.errorLight,
      ),
      (_, 'pending_party_b_registration' || 'pending', _) => (
        Icons.schedule_outlined,
        AppColors.warning,
        AppColors.warningLight,
      ),
      (_, 'correction' || 'correction_requested', _) => (
        Icons.edit_note_outlined,
        AppColors.warning,
        AppColors.warningLight,
      ),
      (_, _, false) => (
        Icons.edit_outlined,
        AppColors.trustBlue,
        AppColors.infoLight,
      ),
      _ => (
        Icons.assignment_turned_in_outlined,
        AppColors.trustBlue,
        AppColors.infoLight,
      ),
    };
    final date = MaterialLocalizations.of(
      context,
    ).formatCompactDate(item.createdAt.toLocal());
    final title = isConstat
        ? item.title
        : switch (item.title) {
            'insurance' => 'Attestation d’assurance',
            'carte_grise' => 'Carte grise',
            'driver_license' => 'Permis de conduire',
            'vehicle_photo' => 'Photo du véhicule',
            'other' => 'Document',
            _ => item.title,
          };
    final subtitle = !isConstat && item.subtitle == 'Numérisation en cours'
        ? switch (item.status) {
            'completed' => 'Numérisation terminée',
            'failed' => 'Échec de la numérisation',
            _ => 'Numérisation en cours',
          }
        : item.subtitle;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: isConstat
            ? () async {
                if (LocalBackendConfig.enabled && !isSubmitted) {
                  final draft = ref
                      .read(appSessionProvider)
                      .constats
                      .where((value) => value.id == item.referenceId)
                      .firstOrNull;
                  if (draft == null) return;
                  try {
                    await ref
                        .read(appSessionProvider.notifier)
                        .openLocalBackendDraft(draft);
                    if (context.mounted) {
                      context.push(RouteNames.accidentInfoPath);
                    }
                  } on LocalBackendException catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(error.message)));
                    }
                  }
                  return;
                }
                final uid = ref.read(appSessionProvider).currentUser.id;
                context.push(
                  RouteNames.constatDetailPath(
                    item.referenceId,
                    ownerUid: item.userId == uid ? null : item.userId,
                  ),
                );
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(AppRadius.input),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Icon(
                    isConstat
                        ? Icons.assignment_outlined
                        : Icons.document_scanner_outlined,
                    color: AppColors.trustBlue,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(date, style: theme.textTheme.bodySmall),
                    Text(title, style: theme.textTheme.titleMedium),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodyMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (status != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      AppBadge(
                        label: status,
                        icon: statusIcon,
                        backgroundColor: statusBackground,
                        foregroundColor: statusColor,
                      ),
                    ],
                  ],
                ),
              ),
              if (isConstat)
                Icon(Icons.chevron_right, color: theme.colorScheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}
