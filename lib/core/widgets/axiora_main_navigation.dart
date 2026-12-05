import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/router/route_names.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';

class AxioraMainNavigation extends StatelessWidget {
  const AxioraMainNavigation({
    this.unreadCount = 0,
    this.isAdmin = false,
    this.currentPath = RouteNames.homePath,
    super.key,
  });

  final int unreadCount;
  final bool isAdmin;
  final String currentPath;

  @override
  Widget build(BuildContext context) {
    final destinations = [
      (Icons.home_rounded, 'Accueil', RouteNames.homePath),
      if (isAdmin)
        (Icons.people_alt_outlined, 'Utilisateurs', RouteNames.adminUsersPath)
      else ...[
        (Icons.assignment_outlined, 'Constats', RouteNames.historyPath),
        (Icons.document_scanner_outlined, 'Scanner', RouteNames.scanPath),
      ],
      (Icons.notifications_outlined, 'Alertes', RouteNames.notificationsPath),
      (Icons.person_outline_rounded, 'Profil', RouteNames.profilePath),
    ];
    return Material(
      color: AppColors.deepNavy,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xxs,
            vertical: AppSpacing.xxs,
          ),
          child: Row(
            children: [
              for (final (icon, label, route) in destinations)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: route == currentPath,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.input),
                      onTap: route == currentPath
                          ? null
                          : () => context.go(route),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: AppSpacing.touchTarget,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.xxs),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: route == currentPath
                                      ? AppColors.deepBlue
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.pill,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.sm,
                                    vertical: AppSpacing.xxs,
                                  ),
                                  child: Badge.count(
                                    count: unreadCount,
                                    isLabelVisible:
                                        route == RouteNames.notificationsPath &&
                                        unreadCount > 0,
                                    child: Icon(
                                      icon,
                                      size: 20,
                                      color: route == currentPath
                                          ? AppColors.darkTextPrimary
                                          : AppColors.darkTextSecondary,
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                label,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: route == currentPath
                                          ? AppColors.darkTextPrimary
                                          : AppColors.darkTextSecondary,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
