import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';
import 'axiora_reveal.dart';

/// A compact navy header for a section that continues on a readable surface.
class AxioraPageHeader extends StatelessWidget {
  const AxioraPageHeader({
    super.key,
    required this.title,
    required this.icon,
    this.subtitle,
    this.initials,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final String? initials;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AxioraReveal(
      offset: 6,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: AppGradients.navy,
          borderRadius: const BorderRadius.all(Radius.circular(AppRadius.hero)),
          border: Border.all(color: AppColors.darkBorder),
          boxShadow: AppShadows.hero,
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Container(
                  constraints: const BoxConstraints(
                    minWidth: AppSpacing.touchTarget,
                    minHeight: AppSpacing.touchTarget,
                  ),
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: AppColors.deepNavy,
                    borderRadius: BorderRadius.circular(AppRadius.button),
                    border: Border.all(color: AppColors.darkInputBorder),
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: initials == null
                        ? Icon(icon, size: 24, color: AppColors.aiCyan)
                        : Text(
                            initials!,
                            textAlign: TextAlign.center,
                            style: text.titleMedium?.copyWith(
                              color: AppColors.aiCyan,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: text.headlineMedium?.copyWith(
                    color: AppColors.darkTextPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  subtitle!,
                  style: text.bodyMedium?.copyWith(
                    color: AppColors.darkTextSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
