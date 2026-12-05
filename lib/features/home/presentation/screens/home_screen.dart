import '../../../../core/services/local_backend.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/providers/notifications_provider.dart';
import '../../../../core/services/constat_recovery_service.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/automotive_artwork.dart';
import '../../../../core/widgets/axiora_reveal.dart';
import '../../../../core/widgets/axiora_main_navigation.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (!LocalBackendConfig.enabled) return;
        ref.read(notificationsProvider.notifier).loadNotifications();
        ref.read(appSessionProvider.notifier).refreshLocalBackend();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(appSessionProvider);
    final notifications = ref.watch(notificationsProvider);
    final isAdmin = session.currentUser.isAdmin;
    final firstName = session.displayName?.split(RegExp(r'\s+')).first;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppColors.midnightNavy,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  AppSpacing.gutter,
                  AppSpacing.xs,
                  AppSpacing.sm,
                  AppSpacing.xs,
                ),
                child: Row(
                  children: [
                    const Text(
                      'AXIORA',
                      style: TextStyle(
                        color: AppColors.darkTextPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                        letterSpacing: 3,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: notifications.unreadCount == 0
                          ? 'Notifications'
                          : 'Notifications · ${notifications.unreadCount} non lues',
                      onPressed: () =>
                          context.push(RouteNames.notificationsPath),
                      color: AppColors.darkTextPrimary,
                      icon: Badge.count(
                        count: notifications.unreadCount,
                        isLabelVisible: notifications.unreadCount > 0,
                        child: const Icon(Icons.notifications_outlined),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Mon profil',
                      onPressed: () => context.push(RouteNames.profilePath),
                      color: AppColors.darkTextPrimary,
                      icon: const Icon(Icons.account_circle_outlined),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: isAdmin
                    ? const ColoredBox(
                        color: AppColors.background,
                        child: _AdminHomeBody(),
                      )
                    : _Dashboard(
                        session: session,
                        firstName: firstName,
                        notifications: notifications,
                      ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: AxioraMainNavigation(
          unreadCount: notifications.unreadCount,
          isAdmin: isAdmin,
        ),
      ),
    );
  }
}

class _Dashboard extends StatelessWidget {
  const _Dashboard({
    required this.session,
    required this.firstName,
    required this.notifications,
  });

  final AppSessionState session;
  final String? firstName;
  final NotificationsState notifications;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final insurance = session.mainInsuranceProfile;
    final insuranceComplete =
        insurance != null &&
        (!LocalBackendConfig.enabled ||
            (insurance.contractNumber.trim().isNotEmpty &&
                insurance.companyName.trim().isNotEmpty));
    final active = session.activeConstat;
    final showActiveDraft =
        active != null &&
        active.status == ConstatStatus.draft &&
        session.recovery.status == ConstatRecoveryStatus.none;
    final firstNotification = notifications.notifications.firstOrNull;
    final recovery = session.recovery;
    Constat? latest;
    for (final dossier in session.constats) {
      if (latest == null || dossier.updatedAt.isAfter(latest.updatedAt)) {
        latest = dossier;
      }
    }
    final latestDossier = latest;

    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.gutter,
        AppSpacing.xs,
        AppSpacing.gutter,
        AppSpacing.xl,
      ),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.hero),
          child: Stack(
            children: [
              const Positioned.fill(
                child: ColoredBox(
                  color: AppColors.darkSurface,
                  child: AxioraReveal(
                    child: AutomotiveArtwork(alignment: Alignment.center),
                  ),
                ),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: AppGradients.dashboardArtwork,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  AppSpacing.gutter,
                  AppSpacing.gutter,
                  AppSpacing.gutter,
                  168,
                ),
                child: Text(
                  firstName == null || firstName!.isEmpty
                      ? 'Bonjour'
                      : 'Bonjour, $firstName',
                  style: text.headlineLarge?.copyWith(
                    color: AppColors.darkTextPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        FilledButton(
          onPressed: () => context.push(RouteNames.constatIntroPath),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.electricBlue,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 56),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.button),
            ),
          ),
          child: const Row(
            children: [
              Icon(Icons.add_rounded),
              SizedBox(width: AppSpacing.sm),
              Expanded(child: Text('Déclarer un accident')),
              Icon(Icons.arrow_forward_rounded),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (recovery.status != ConstatRecoveryStatus.none) ...[
          Card(child: _RecoveryCard(recovery: recovery)),
          const SizedBox(height: AppSpacing.md),
        ],
        _InsuranceProfileCard(
          isComplete: insuranceComplete,
          status: session.localProfilesStatus,
        ),
        const SizedBox(height: AppSpacing.lg),
        _HomeSectionTitle('Services'),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 450 ? 3 : 2;
            final width =
                (constraints.maxWidth - (columns - 1) * AppSpacing.xs) /
                columns;
            final services = [
              (
                Icons.shield_outlined,
                'Assurance',
                RouteNames.insuranceProfilePath,
              ),
              if (LocalBackendConfig.enabled && LocalBackendConfig.isE2E)
                (
                  Icons.directions_car_outlined,
                  'Véhicule',
                  RouteNames.vehicleProfilePath,
                ),
              (
                Icons.document_scanner_outlined,
                'Documents',
                RouteNames.scanPath,
              ),
              (Icons.folder_open_outlined, 'Constats', RouteNames.historyPath),
              (Icons.person_outline_rounded, 'Profil', RouteNames.profilePath),
              (Icons.settings_outlined, 'Paramètres', RouteNames.settingsPath),
              (Icons.info_outline_rounded, 'À propos', RouteNames.aboutPath),
            ];

            return Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final (icon, title, route) in services)
                  SizedBox(
                    width: width,
                    child: _HomeTile(
                      icon: icon,
                      title: title,
                      onTap: () => context.push(route),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: AppSpacing.lg),
        _HomeSectionTitle('Dernier dossier'),
        const SizedBox(height: AppSpacing.sm),
        if (showActiveDraft) ...[
          _ActiveDraftCard(constat: active),
          if (latestDossier != null && latestDossier.id != active.id)
            const SizedBox(height: AppSpacing.xs),
        ],
        if (latestDossier != null &&
            (!showActiveDraft || latestDossier.id != active.id))
          _HomeTile(
            icon: Icons.assignment_outlined,
            title: latestDossier.referenceNumber,
            subtitle:
                '${MaterialLocalizations.of(context).formatCompactDate(latestDossier.updatedAt.toLocal())} · ${latestDossier.workflowLabel}',
            onTap: () => context.push(
              RouteNames.constatDetailPath(
                latestDossier.id,
                ownerUid: latestDossier.userId == session.currentUser.id
                    ? null
                    : latestDossier.userId,
              ),
            ),
          )
        else if (latestDossier == null &&
            active == null &&
            session.localDossiersStatus == LocalDossiersStatus.ready)
          _HomeTile(
            icon: Icons.folder_open_outlined,
            title: 'Aucun constat',
            subtitle: 'Vos dossiers apparaîtront ici.',
            onTap: () => context.push(RouteNames.historyPath),
          ),
        if (session.localDossiersStatus == LocalDossiersStatus.loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Text(
              'Chargement des constats…',
              style: TextStyle(color: AppColors.darkTextSecondary),
            ),
          )
        else if (session.localDossiersStatus == LocalDossiersStatus.unavailable)
          _HomeTile(
            icon: Icons.sync_problem,
            title: 'Dossiers indisponibles',
            onTap: () => context.push(RouteNames.historyPath),
          )
        else ...[
          const SizedBox(height: AppSpacing.xs),
          _DossierCounts(constats: session.constats),
        ],
        const SizedBox(height: AppSpacing.lg),
        _HomeSectionTitle('Notifications'),
        const SizedBox(height: AppSpacing.sm),
        _HomeTile(
          icon: Icons.notifications_outlined,
          title: firstNotification?.title ?? 'Aucune notification récente',
          subtitle: firstNotification?.body,
          onTap: () {
            final id = firstNotification?.constatId;
            context.push(
              id == null
                  ? RouteNames.notificationsPath
                  : RouteNames.constatDetailPath(
                      id,
                      ownerUid: firstNotification?.ownerUid,
                    ),
            );
          },
        ),
      ],
    );
  }
}

class _HomeSectionTitle extends StatelessWidget {
  const _HomeSectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: Theme.of(
        context,
      ).textTheme.titleLarge?.copyWith(color: AppColors.darkTextPrimary),
    ),
  );
}

class _HomeTile extends StatelessWidget {
  const _HomeTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: AppColors.darkSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: const BorderSide(color: AppColors.darkBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.deepBlue,
                    borderRadius: BorderRadius.circular(AppRadius.input),
                    border: Border.all(color: AppColors.darkBorder),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xs),
                    child: Icon(icon, size: 20, color: AppColors.aiCyan),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: text.labelLarge?.copyWith(
                          color: AppColors.darkTextPrimary,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: text.bodySmall?.copyWith(
                            color: AppColors.darkTextSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 17,
                  color: AppColors.darkTextSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DossierCounts extends StatelessWidget {
  const _DossierCounts({required this.constats});

  final List<Constat> constats;

  @override
  Widget build(BuildContext context) {
    final counts = [
      (
        constats.where((c) => c.status == ConstatStatus.draft).length,
        'Brouillons',
      ),
      (
        constats.where((c) => c.awaitsPartyBRegistration).length,
        'Identification de B',
      ),
      (
        constats.where((c) => c.approvalStatus == 'pending').length,
        'Confirmation de B',
      ),
      (
        constats
            .where(
              (c) =>
                  c.approvalStatus == 'accepted' && c.adminReviewStatus == null,
            )
            .length,
        'Confirmés',
      ),
      (
        constats.where((c) => c.adminReviewStatus == 'approved').length,
        'Approuvés',
      ),
    ];
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        for (final (count, label) in counts)
          AppBadge(
            label: '$count $label',
            foregroundColor: AppColors.darkTextSecondary,
            backgroundColor: AppColors.darkSurface,
          ),
      ],
    );
  }
}

class _InsuranceProfileCard extends StatelessWidget {
  const _InsuranceProfileCard({required this.isComplete, required this.status});

  final bool isComplete;
  final LocalProfilesStatus status;

  @override
  Widget build(BuildContext context) {
    final (title, action) = switch (status) {
      LocalProfilesStatus.loading => ('Chargement du profil assurance…', null),
      LocalProfilesStatus.unavailable => (
        'Profil assurance indisponible',
        'Ouvrir',
      ),
      LocalProfilesStatus.ready =>
        isComplete
            ? ('Profil assurance complété', 'Modifier')
            : ('Profil assurance à compléter', 'Compléter'),
    };
    return Material(
      color: AppColors.deepBlue,
      borderRadius: BorderRadius.circular(AppRadius.card),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.xs,
          AppSpacing.xs,
        ),
        child: Row(
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.deepNavy,
              ),
              child: Padding(
                padding: EdgeInsets.all(AppSpacing.xs),
                child: Icon(Icons.shield_outlined, color: AppColors.aiCyan),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: AppColors.darkTextPrimary,
                ),
              ),
            ),
            if (action != null)
              TextButton(
                onPressed: () => context.push(RouteNames.insuranceProfilePath),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.darkTextPrimary,
                ),
                child: Text(action),
              )
            else
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.aiCyan,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AdminHomeBody extends StatelessWidget {
  const _AdminHomeBody();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: GestureDetector(
            onTap: () => context.push(RouteNames.adminDashboardPath),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: AppGradients.navy,
                borderRadius: BorderRadius.circular(20),
                boxShadow: AppShadows.hero,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.admin_panel_settings,
                                color: Colors.white,
                                size: 12,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'ADMIN',
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Tableau de bord admin',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Consulter les constats en attente d\'approbation.',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 13,
                            color: Colors.white.withValues(alpha: 0.80),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.arrow_forward_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: _AdminQuickTile(
                  icon: Icons.folder_open_rounded,
                  label: 'Dossiers à examiner',
                  accentColor: AppColors.warning,
                  onTap: () => context.push(RouteNames.adminDashboardPath),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _AdminQuickTile(
                  icon: Icons.people_alt_outlined,
                  label: 'Utilisateurs',
                  accentColor: AppColors.trustBlue,
                  onTap: () => context.push(RouteNames.adminUsersPath),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _AdminQuickTile(
                  icon: Icons.verified_rounded,
                  label: 'Rapports approuvés',
                  accentColor: AppColors.success,
                  onTap: () =>
                      context.push(RouteNames.adminApprovedReportsPath),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Admin quick tile (role-specific variant) ─────────────────────────────────

class _AdminQuickTile extends StatelessWidget {
  const _AdminQuickTile({
    required this.icon,
    required this.label,
    required this.accentColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: accentColor.withValues(alpha: 0.18),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: accentColor.withValues(alpha: 0.07),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 18, color: accentColor),
            ),
            const SizedBox(height: 7),
            Text(
              label,
              style: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Bottom navigation bar ────────────────────────────────────────────────────

class _RecoveryCard extends ConsumerWidget {
  const _RecoveryCard({required this.recovery});

  final ConstatRecoveryState recovery;

  Future<void> _retry(BuildContext context, WidgetRef ref) async {
    final result = await ref
        .read(appSessionProvider.notifier)
        .retryRecoveredSubmission();
    if (!context.mounted) return;
    if (result == ConstatSubmitResult.signatureRequired) {
      context.push(RouteNames.constatSignaturePath);
      return;
    }
    final success =
        result == ConstatSubmitResult.success ||
        result == ConstatSubmitResult.successLocalCleanupPending;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'Synchronisation terminée.'
              : 'La synchronisation reste en attente. Vos données sont conservées.',
        ),
      ),
    );
  }

  Future<void> _newDraft(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(appSessionProvider.notifier);
    final result = await notifier.discardActiveDraft();
    if (!context.mounted) return;
    if (result != DraftDiscardResult.success &&
        result != DraftDiscardResult.nothingToDiscard) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Le brouillon ne peut pas être supprimé pour le moment. Vos données sont conservées.',
          ),
        ),
      );
      return;
    }
    await notifier.startDraftConstat();
    if (context.mounted && ref.read(appSessionProvider).activeConstat != null) {
      context.push(RouteNames.accidentInfoPath);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = recovery.status;
    final (title, message, color, icon) = switch (status) {
      ConstatRecoveryStatus.checking => (
        'Vérification du brouillon',
        'La synchronisation locale est en cours de vérification.',
        AppColors.trustBlue,
        Icons.sync_rounded,
      ),
      ConstatRecoveryStatus.editableDraft => (
        'Brouillon disponible',
        'Votre constat local peut être repris.',
        AppColors.accent,
        Icons.edit_note_rounded,
      ),
      ConstatRecoveryStatus.failedSubmission => (
        'Constat non synchronisé',
        'Vos données sont conservées.',
        AppColors.error,
        Icons.cloud_off_rounded,
      ),
      ConstatRecoveryStatus.cleanupPending => (
        'Constat déjà envoyé',
        'Nettoyage local en attente. Le constat ne sera pas renvoyé.',
        AppColors.accent,
        Icons.cleaning_services_rounded,
      ),
      ConstatRecoveryStatus.verificationUnavailable => (
        'Synchronisation non vérifiée',
        'Impossible de vérifier la synchronisation pour le moment. Vos données locales sont conservées.',
        AppColors.accent,
        Icons.wifi_off_rounded,
      ),
      ConstatRecoveryStatus.corrupt => (
        'Récupération locale illisible',
        'Les données brutes sont conservées et ne seront pas remplacées automatiquement.',
        AppColors.error,
        Icons.warning_amber_rounded,
      ),
      ConstatRecoveryStatus.unsupportedVersion => (
        'Récupération locale incompatible',
        'Cette version de l’application ne peut pas encore lire ce brouillon.',
        AppColors.error,
        Icons.system_update_alt_rounded,
      ),
      ConstatRecoveryStatus.inconsistent => (
        'Synchronisation incohérente',
        'Aucune donnée locale n’a été supprimée. Réessayez la vérification.',
        AppColors.error,
        Icons.rule_rounded,
      ),
      ConstatRecoveryStatus.discardPending => (
        'Suppression en attente',
        'Le brouillon est conservé jusqu’à confirmation de sa suppression distante.',
        AppColors.accent,
        Icons.delete_sweep_rounded,
      ),
      ConstatRecoveryStatus.recoveredSubmitted => (
        'Constat envoyé confirmé',
        'Une ancienne copie locale a été réconciliée avec le constat envoyé.',
        AppColors.success,
        Icons.cloud_done_rounded,
      ),
      ConstatRecoveryStatus.none => ('', '', Colors.transparent, Icons.check),
    };

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (status == ConstatRecoveryStatus.checking)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(message),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (status == ConstatRecoveryStatus.editableDraft ||
                  status == ConstatRecoveryStatus.failedSubmission)
                TextButton(
                  onPressed: () {
                    final notifier = ref.read(appSessionProvider.notifier);
                    notifier.restoreLocalDraft();
                    if (ref.read(appSessionProvider).activeConstat != null) {
                      context.push(RouteNames.accidentInfoPath);
                    }
                  },
                  child: const Text('Reprendre'),
                ),
              if (status == ConstatRecoveryStatus.editableDraft)
                TextButton(
                  onPressed: () => _newDraft(context, ref),
                  child: const Text('Nouveau'),
                ),
              if (status == ConstatRecoveryStatus.failedSubmission)
                FilledButton(
                  onPressed: () => _retry(context, ref),
                  child: const Text('Réessayer'),
                ),
              if (status == ConstatRecoveryStatus.cleanupPending ||
                  status == ConstatRecoveryStatus.verificationUnavailable ||
                  status == ConstatRecoveryStatus.inconsistent ||
                  status == ConstatRecoveryStatus.discardPending)
                FilledButton(
                  onPressed: () {
                    final notifier = ref.read(appSessionProvider.notifier);
                    if (status == ConstatRecoveryStatus.cleanupPending ||
                        status == ConstatRecoveryStatus.discardPending) {
                      notifier.retryRecoveryMaintenance();
                    } else {
                      notifier.retryRecoveryCheck();
                    }
                  },
                  child: Text(
                    status == ConstatRecoveryStatus.cleanupPending
                        ? 'Réessayer le nettoyage'
                        : 'Réessayer',
                  ),
                ),
              if (status == ConstatRecoveryStatus.corrupt ||
                  status == ConstatRecoveryStatus.unsupportedVersion)
                TextButton(
                  onPressed: () => ref
                      .read(appSessionProvider.notifier)
                      .discardUnreadableRecovery(),
                  child: const Text('Supprimer les données locales'),
                ),
              if (status == ConstatRecoveryStatus.recoveredSubmitted)
                TextButton(
                  onPressed: () => ref
                      .read(appSessionProvider.notifier)
                      .dismissRecoveryNotice(),
                  child: const Text('Compris'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Active draft card ────────────────────────────────────────────────────────

class _ActiveDraftCard extends ConsumerWidget {
  const _ActiveDraftCard({required this.constat});

  final Constat constat;

  void _showDiscardDialog(BuildContext context, WidgetRef ref) {
    showDialog<void>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer ce brouillon ?'),
        content: const Text('Ce brouillon sera retiré de vos constats actifs.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Conserver'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final result = await ref
                  .read(appSessionProvider.notifier)
                  .discardActiveDraft(expectedId: constat.id);
              if (!context.mounted || result == DraftDiscardResult.success) {
                return;
              }
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    result == DraftDiscardResult.cleanupFailed &&
                            LocalBackendConfig.enabled
                        ? 'Brouillon supprimé du serveur. Réessayez pour terminer le nettoyage local.'
                        : 'Le brouillon est conservé car sa suppression n’a pas pu être confirmée.',
                  ),
                ),
              );
            },
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    final isDark = theme.brightness == Brightness.dark;

    final updateDate = MaterialLocalizations.of(
      context,
    ).formatCompactDate(constat.updatedAt.toLocal());

    String currentStep;
    String nextRoute;
    if (constat.driverSnapshot == null) {
      currentStep = 'Étape 3 sur 9 · Conducteur';
      nextRoute = RouteNames.driverInfoPath;
    } else if (constat.vehicleSnapshot == null) {
      currentStep = 'Étape 4 sur 9 · Véhicule';
      nextRoute = RouteNames.vehicleInfoPath;
    } else if (((constat.partyAInsuranceSnapshot?['insuranceNumber'] as String?)
                ?.isNotEmpty !=
            true) &&
        ((constat.insuranceSnapshot?['insuranceNumber'] as String?)
                ?.isNotEmpty !=
            true)) {
      currentStep = 'Étape 5 sur 9 · Assurance';
      nextRoute = RouteNames.insuranceInfoPath;
    } else if (constat.photoScanIds.isEmpty &&
        constat.officialForm.sketch.isEmpty &&
        constat.officialForm.reconstruction == null) {
      currentStep = 'Étape 6 sur 9 · Photos et dégâts';
      nextRoute = RouteNames.photosDamagePath;
    } else if (constat.officialForm.reconstructionError != null) {
      currentStep = 'Étape 7 sur 9 · Reconstitution';
      nextRoute = RouteNames.accidentReconstructionPath;
    } else {
      currentStep = 'Étape 8 sur 9 · Vérification';
      nextRoute = RouteNames.constatReviewPath;
    }

    if (LocalBackendConfig.enabled) {
      currentStep = 'Brouillon à reprendre';
      nextRoute = RouteNames.accidentInfoPath;
    }

    final cardColor = isDark
        ? theme.colorScheme.surface
        : AppColors.warningLight;
    final borderColor = isDark
        ? theme.colorScheme.outline.withValues(alpha: 0.3)
        : AppColors.warning.withValues(alpha: 0.4);
    final accentColor = AppColors.warning;
    final iconBgColor = isDark
        ? accentColor.withValues(alpha: 0.2)
        : accentColor.withValues(alpha: 0.08);

    return Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(22),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Brouillon',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  updateDate,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: iconBgColor,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.assignment_outlined,
                    color: accentColor,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        constat.referenceNumber,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        currentStep,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            Row(
              children: [
                TextButton(
                  onPressed: () => _showDiscardDialog(context, ref),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.error,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  child: const Text('Supprimer'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => context.push(nextRoute),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accentColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                    label: const Text(
                      'Reprendre',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
