import 'package:flutter/material.dart';

import '../../app/theme/app_tokens.dart';

enum AppButtonVariant { primary, secondary, ghost }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.variant = AppButtonVariant.primary,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final AppButtonVariant variant;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 52)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.sm,
        ),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
        ),
      ),
      animationDuration: AppMotion.resolve(context, AppMotion.quick),
    );
    final content = Text(label, textAlign: TextAlign.center);
    final child = icon == null && !busy
        ? content
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                SizedBox.square(
                  dimension: 18,
                  child: AppMotion.reduced(context)
                      ? const Icon(Icons.hourglass_top, size: 18)
                      : const CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(icon, size: 19),
              const SizedBox(width: AppSpacing.xs),
              Flexible(child: content),
            ],
          );

    return switch (variant) {
      AppButtonVariant.primary => FilledButton(
        onPressed: onPressed,
        style: buttonStyle,
        child: child,
      ),
      AppButtonVariant.secondary => OutlinedButton(
        onPressed: onPressed,
        style: buttonStyle.copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? null
                : theme.colorScheme.primary,
          ),
          side: WidgetStatePropertyAll(
            BorderSide(color: theme.colorScheme.outline),
          ),
        ),
        child: child,
      ),
      AppButtonVariant.ghost => TextButton(
        onPressed: onPressed,
        style: buttonStyle,
        child: child,
      ),
    };
  }
}
