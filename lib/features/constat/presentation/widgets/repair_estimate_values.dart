import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/axiora_reveal.dart';
import '../../data/models/damage_prediction.dart';

/// The three estimator scenarios, in the order presented to the user.
///
/// `moyenne` is supplied by the estimator. It is not derived from the minimum
/// and maximum in Flutter.
List<RepairEstimateValue> repairEstimateValues(CostEstimation estimation) {
  const labels = <String, String>{
    'bas': 'Minimum',
    'moyenne': 'Moyenne',
    'haut': 'Maximum',
  };

  return [
    for (final entry in labels.entries)
      if (estimation.options[entry.key] case final amount?)
        RepairEstimateValue(
          tier: entry.key,
          label: entry.value,
          amount: amount,
        ),
  ];
}

class RepairEstimateValue {
  const RepairEstimateValue({
    required this.tier,
    required this.label,
    required this.amount,
  });

  final String tier;
  final String label;
  final double amount;
}

/// Shared minimum/average/maximum presentation for damage-result screens.
class RepairEstimateValues extends StatelessWidget {
  const RepairEstimateValues({
    super.key,
    required this.estimation,
    required this.backgroundColor,
    required this.borderColor,
    required this.labelColor,
    required this.valueColor,
    this.borderRadius = 14,
  });

  final CostEstimation estimation;
  final Color backgroundColor;
  final Color borderColor;
  final Color labelColor;
  final Color valueColor;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final recommended = estimation.recommendedTotal;
    final values = repairEstimateValues(estimation);
    final bounds = (estimation.options['bas'], estimation.options['haut']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (recommended != null) ...[
          AxioraReveal(
            key: ValueKey(recommended),
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.deepNavy, AppColors.deepBlue],
                ),
                borderRadius: BorderRadius.circular(AppRadius.input),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Total recommandé',
                    style: text.labelMedium?.copyWith(
                      color: AppColors.darkTextSecondary,
                    ),
                  ),
                  Text(
                    '${recommended.toStringAsFixed(2)} TND',
                    style: text.headlineSmall?.copyWith(
                      color: AppColors.darkTextPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (bounds case (
          final double low,
          final double high,
        ) when high >= low) ...[
          _EstimateRange(low: low, high: high, recommended: recommended),
          const SizedBox(height: AppSpacing.sm),
        ],
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            for (final value in values)
              _RepairEstimateValueCard(
                key: ValueKey('repair-estimate-${value.tier}'),
                value: value,
                backgroundColor: backgroundColor,
                borderColor: borderColor,
                labelColor: labelColor,
                valueColor: valueColor,
                borderRadius: borderRadius,
              ),
          ],
        ),
        if (values.length < 3) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Estimation incomplète. Certains scénarios sont indisponibles.',
            style: text.bodySmall,
          ),
        ],
        for (final part in estimation.partEstimates) ...[
          const SizedBox(height: AppSpacing.sm),
          const Divider(),
          const SizedBox(height: AppSpacing.xs),
          Text(
            [part.panel, ?part.operation].join(' · '),
            style: text.titleSmall,
          ),
          const SizedBox(height: AppSpacing.xxs),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xxs,
            children: [
              if (part.total case final amount?)
                Text(
                  '${amount.toStringAsFixed(2)} TND',
                  style: text.labelLarge,
                ),
              if (part.parts case final amount?)
                Text(
                  'Pièces ${amount.toStringAsFixed(2)} TND',
                  style: text.bodySmall,
                ),
              if (part.labor case final amount?)
                Text(
                  'Main-d’œuvre ${amount.toStringAsFixed(2)} TND',
                  style: text.bodySmall,
                ),
              if (part.paint case final amount?)
                Text(
                  'Peinture ${amount.toStringAsFixed(2)} TND',
                  style: text.bodySmall,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _EstimateRange extends StatelessWidget {
  const _EstimateRange({
    required this.low,
    required this.high,
    this.recommended,
  });

  final double low;
  final double high;
  final double? recommended;

  @override
  Widget build(BuildContext context) {
    final amount = recommended;
    final validMarker =
        amount != null && high > low && amount >= low && amount <= high;
    return Semantics(
      label:
          'Fourchette de ${low.toStringAsFixed(2)} à ${high.toStringAsFixed(2)} TND',
      child: SizedBox(
        height: 13,
        child: Stack(
          alignment: Alignment.center,
          fit: StackFit.passthrough,
          children: [
            Container(
              height: 6,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                gradient: const LinearGradient(
                  colors: [AppColors.aiCyan, AppColors.electricBlue],
                ),
              ),
            ),
            if (validMarker)
              Align(
                alignment: Alignment(-1 + 2 * (amount - low) / (high - low), 0),
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.deepNavy,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox(width: 11, height: 11),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RepairEstimateValueCard extends StatelessWidget {
  const _RepairEstimateValueCard({
    super.key,
    required this.value,
    required this.backgroundColor,
    required this.borderColor,
    required this.labelColor,
    required this.valueColor,
    required this.borderRadius,
  });

  final RepairEstimateValue value;
  final Color backgroundColor;
  final Color borderColor;
  final Color labelColor;
  final Color valueColor;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final precision = value.amount.truncateToDouble() == value.amount ? 0 : 2;
    final amount = '${value.amount.toStringAsFixed(precision)} TND';
    return Semantics(
      label: '${value.label} · $amount',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(borderRadius),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value.label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: labelColor,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              amount,
              style: theme.textTheme.labelMedium?.copyWith(
                color: valueColor,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
