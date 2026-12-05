import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';

// widget sghir yaffichi label fi badge
class AppBadge extends StatelessWidget {
  const AppBadge({
    super.key,
    required this.label,
    this.backgroundColor = AppColors.surfaceAlt,
    this.foregroundColor = AppColors.textPrimary,
    this.icon,
  });

  // text eli bech yban fi badge
  final String label;

  // couleur mte3 background
  final Color backgroundColor;

  // couleur mte3 text
  final Color foregroundColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      // padding dakhel badge
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),

      // decoration mte3 badge: couleur + rounded corners
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),

      // label mte3 badge
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: foregroundColor, size: 14),
            const SizedBox(width: AppSpacing.xxs),
          ],
          Flexible(
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: foregroundColor),
            ),
          ),
        ],
      ),
    );
  }
}
