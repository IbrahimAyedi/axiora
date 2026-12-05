import 'package:flutter/material.dart';

import '../../app/theme/app_tokens.dart';
import 'app_button.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    this.message = 'Aucune donnée disponible',
    this.subtitle,
    this.icon = Icons.inbox_outlined,
    this.isError = false,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final String? subtitle;
  final IconData icon;
  final bool isError;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = isError ? colors.error : colors.primary;
    final tint = isError ? colors.errorContainer : colors.primaryContainer;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.xl,
          horizontal: AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: SizedBox(
                width: 110,
                height: 78,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PositionedDirectional(
                      start: 1,
                      bottom: 8,
                      child: Transform.rotate(
                        angle: -.24,
                        child: Container(
                          width: 52,
                          height: 39,
                          decoration: BoxDecoration(
                            color: tint,
                            borderRadius: BorderRadius.circular(
                              AppRadius.input,
                            ),
                          ),
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      end: 6,
                      top: 4,
                      child: Transform.rotate(
                        angle: .22,
                        child: Container(
                          width: 42,
                          height: 38,
                          decoration: BoxDecoration(
                            border: Border.all(color: colors.outlineVariant),
                            borderRadius: BorderRadius.circular(
                              AppRadius.small,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Container(
                      width: 70,
                      height: 67,
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(AppRadius.panel),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, size: 34, color: accent),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              message,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                subtitle!,
                style: theme.textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: AppSpacing.md),
              AppButton(
                label: actionLabel!,
                onPressed: onAction,
                variant: AppButtonVariant.secondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
