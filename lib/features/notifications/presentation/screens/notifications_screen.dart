import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/app_notification.dart';
import '../../../../core/providers/notifications_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/app_loader.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_route_back.dart';
import '../../../../core/widgets/axiora_main_navigation.dart';
import '../../../../core/widgets/axiora_reveal.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../../history/presentation/widgets/party_b_invitation.dart';

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    if (!LocalBackendConfig.enabled) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !ref.read(notificationsProvider).isLoading) {
        ref.read(notificationsProvider.notifier).loadNotifications();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final inbox = ref.watch(notificationsProvider);
    final notifier = ref.read(notificationsProvider.notifier);

    return AppRouteBack(
      fallback: RouteNames.homePath,
      child: Scaffold(
        bottomNavigationBar: AxioraMainNavigation(
          currentPath: RouteNames.notificationsPath,
          unreadCount: inbox.unreadCount,
        ),
        appBar: AppBar(
          title: const Text('Notifications'),
          leading: const AppRouteBackButton(fallback: RouteNames.homePath),
          actions: [
            IconButton(
              tooltip: 'Actualiser',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: notifier.loadNotifications,
            ),
          ],
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: notifier.loadNotifications,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter,
                      AppSpacing.xs,
                      AppSpacing.gutter,
                      AppSpacing.md,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: AxioraPageHeader(
                            title: 'Suivi de vos dossiers',
                            icon: Icons.notifications_outlined,
                            subtitle: inbox.isLoading
                                ? 'Actualisation…'
                                : inbox.error != null
                                ? 'Actualisation nécessaire'
                                : switch (inbox.unreadCount) {
                                    0 => 'Tout est à jour',
                                    1 => '1 notification non lue',
                                    final count =>
                                      '$count notifications non lues',
                                  },
                          ),
                        ),
                        if (LocalBackendConfig.enabled) ...[
                          const SizedBox(height: AppSpacing.sm),
                          SizedBox(
                            width: double.infinity,
                            child: AppButton(
                              label: 'Rejoindre un constat',
                              icon: Icons.key_outlined,
                              variant: AppButtonVariant.secondary,
                              onPressed: () =>
                                  claimPartyBInvitation(context, ref),
                            ),
                          ),
                        ],
                        if (inbox.unreadCount > 0)
                          TextButton(
                            onPressed: notifier.markAllAsRead,
                            child: const Text('Tout marquer comme lu'),
                          ),
                      ],
                    ),
                  ),
                ),
                if (inbox.isLoading)
                  const SliverToBoxAdapter(
                    child: AppLoader(label: 'Chargement des notifications'),
                  )
                else if (inbox.error != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.gutter),
                      child: EmptyState(
                        isError: true,
                        icon: Icons.error_outline,
                        message: 'Notifications indisponibles',
                        subtitle: inbox.error,
                        actionLabel: 'Réessayer',
                        onAction: notifier.loadNotifications,
                      ),
                    ),
                  )
                else if (inbox.notifications.isEmpty)
                  const SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.notifications_none_outlined,
                      message: 'Aucune notification',
                      subtitle:
                          'Vous verrez ici les mises à jour de vos constats.',
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter,
                      0,
                      AppSpacing.gutter,
                      AppSpacing.lg,
                    ),
                    sliver: SliverList.separated(
                      itemCount: inbox.notifications.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.xs),
                      itemBuilder: (context, index) {
                        final notification = inbox.notifications[index];
                        final card = _NotificationCard(
                          notification: notification,
                          onTap: () => _handleNotificationTap(
                            context,
                            ref,
                            notification,
                          ),
                        );
                        return index == 0 && !notification.read
                            ? AxioraReveal(
                                key: ValueKey(notification.id),
                                child: card,
                              )
                            : card;
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleNotificationTap(
    BuildContext context,
    WidgetRef ref,
    AppNotification notification,
  ) async {
    if (!notification.read) {
      await ref
          .read(notificationsProvider.notifier)
          .markAsRead(notification.id);
    }

    if (LocalBackendConfig.enabled &&
        context.mounted &&
        (notification.type == 'insurance_change_approved' ||
            notification.type == 'insurance_change_rejected')) {
      context.push(RouteNames.insuranceChangeRequestPath);
      return;
    }

    if (notification.constatId != null &&
        notification.constatId!.isNotEmpty &&
        context.mounted) {
      context.push(
        RouteNames.constatDetailPath(
          notification.constatId!,
          ownerUid: notification.ownerUid,
        ),
      );
    }
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({required this.notification, required this.onTap});

  final AppNotification notification;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unread = !notification.read;
    final color = _getTypeColor(
      notification.type,
      theme.brightness == Brightness.dark,
    );
    final localizations = MaterialLocalizations.of(context);
    final date = notification.createdAt.toLocal();
    final linked =
        notification.constatId?.isNotEmpty == true ||
        (LocalBackendConfig.enabled &&
            notification.type.startsWith('insurance_change_'));
    return Card(
      color: unread && theme.brightness == Brightness.light
          ? AppColors.infoLight
          : theme.colorScheme.surface,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_getTypeIcon(notification.type), color: color, size: 24),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${localizations.formatCompactDate(date)} · '
                          '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (unread)
                          const AppBadge(
                            label: 'Non lue',
                            icon: Icons.circle,
                            backgroundColor: AppColors.surface,
                            foregroundColor: AppColors.trustBlue,
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      notification.title,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(notification.body, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
              if (linked) const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }

  IconData _getTypeIcon(String type) {
    switch (type) {
      case 'success':
        return Icons.check_circle_outline;
      case 'warning':
        return Icons.warning_amber_outlined;
      case 'error':
        return Icons.error_outline;
      case 'constat':
        return Icons.assignment_outlined;
      case 'constat_request':
        return Icons.assignment_outlined;
      case 'constat_response':
        return Icons.check_circle_outline;
      case 'admin_approval':
        return Icons.verified_outlined;
      case 'insurance_change_approved':
        return Icons.verified_outlined;
      case 'insurance_change_rejected':
        return Icons.cancel_outlined;
      default:
        return Icons.info_outline;
    }
  }

  Color _getTypeColor(String type, bool isDark) {
    switch (type) {
      case 'success':
        return isDark ? const Color(0xFF81C784) : AppColors.success;
      case 'warning':
        return isDark ? const Color(0xFFFFB74D) : AppColors.warning;
      case 'error':
        return isDark ? const Color(0xFFEF9A9A) : AppColors.error;
      case 'constat':
        return isDark ? const Color(0xFF64B5F6) : AppColors.trustBlue;
      case 'constat_request':
        return isDark ? const Color(0xFF64B5F6) : AppColors.trustBlue;
      case 'constat_response':
        return isDark ? const Color(0xFF81C784) : AppColors.success;
      case 'admin_approval':
        return isDark ? const Color(0xFF38BDF8) : AppColors.primary;
      case 'insurance_change_approved':
        return isDark ? const Color(0xFF81C784) : AppColors.success;
      case 'insurance_change_rejected':
        return isDark ? const Color(0xFFEF9A9A) : AppColors.error;
      default:
        return isDark ? const Color(0xFFB0BEC5) : AppColors.textSecondary;
    }
  }
}
