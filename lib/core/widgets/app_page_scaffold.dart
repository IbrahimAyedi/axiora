import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../app/theme/app_tokens.dart';
import 'app_route_back.dart';
import 'axiora_reveal.dart';

class AppPageScaffold extends StatelessWidget {
  static final _premiumTheme = AppTheme.darkTheme;

  const AppPageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions,
    this.showBackButton = true,
    this.currentStep,
    this.totalSteps,
    this.scrollBody = true,
    this.premium = false,
    this.backFallback,
    this.bottomNavigationBar,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final bool scrollBody;
  final List<Widget>? actions;
  final bool showBackButton;
  final bool premium;
  final String? backFallback;
  final Widget? bottomNavigationBar;

  /// When both are provided, a step progress indicator is shown below the
  /// app bar. [subtitle] becomes the step label shown next to the step count.
  final int? currentStep;
  final int? totalSteps;

  @override
  Widget build(BuildContext context) {
    if (!premium) return _buildPage(context);
    return Theme(
      data: _premiumTheme,
      child: Builder(builder: _buildPage),
    );
  }

  Widget _buildPage(BuildContext context) {
    final theme = Theme.of(context);
    final hasSteps = currentStep != null && totalSteps != null;

    final scaffold = Scaffold(
      resizeToAvoidBottomInset: scrollBody,
      bottomNavigationBar: bottomNavigationBar,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: showBackButton
            ? backFallback != null
                  ? AppRouteBackButton(fallback: backFallback!)
                  : Builder(
                      builder: (ctx) {
                        if (!ctx.canPop()) return const SizedBox.shrink();
                        return IconButton(
                          icon: const Icon(Icons.arrow_back_rounded, size: 22),
                          tooltip: 'Retour',
                          onPressed: ctx.pop,
                        );
                      },
                    )
            : null,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (!hasSteps && subtitle != null)
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.darkTextSecondary,
                ),
              ),
          ],
        ),
        actions: actions,
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (hasSteps)
              _StepBanner(
                current: currentStep!,
                total: totalSteps!,
                label: subtitle,
              ),
            Expanded(
              child: scrollBody
                  ? SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.gutter,
                        AppSpacing.md,
                        AppSpacing.gutter,
                        AppSpacing.xl,
                      ),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: AppSpacing.readingWidth,
                          ),
                          child: SizedBox(width: double.infinity, child: body),
                        ),
                      ),
                    )
                  : body,
            ),
          ],
        ),
      ),
    );
    return showBackButton && backFallback != null
        ? AppRouteBack(fallback: backFallback!, child: scaffold)
        : scaffold;
  }
}

// ── Step progress banner ─────────────────────────────────────────────────────

class _StepBanner extends StatelessWidget {
  const _StepBanner({required this.current, required this.total, this.label});

  final int current;
  final int total;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.xs,
        AppSpacing.gutter,
        AppSpacing.sm,
      ),
      constraints: const BoxConstraints(maxWidth: AppSpacing.readingWidth),
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Étape $current sur $total',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              if (label != null) Text(label!, style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          ExcludeSemantics(
            child: Row(
              children: List.generate(total, (i) {
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: i == current - 1
                        ? AxioraReveal(
                            key: ValueKey(current),
                            offset: 0,
                            child: _Segment(color: theme.colorScheme.primary),
                          )
                        : _Segment(
                            color: i < current - 1
                                ? theme.colorScheme.secondary
                                : theme.colorScheme.outlineVariant,
                          ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    height: 4,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(AppRadius.pill),
    ),
  );
}
