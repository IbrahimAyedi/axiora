import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/insurance_scan_origin.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/axiora_main_navigation.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/section_card.dart';

class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppPageScaffold(
      backFallback: RouteNames.homePath,
      bottomNavigationBar: const AxioraMainNavigation(
        unreadCount: 0,
        currentPath: RouteNames.scanPath,
      ),
      title: 'Scanner',
      subtitle: 'Documents et photos',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AxioraPageHeader(
            icon: Icons.camera_alt_outlined,
            title: 'Documents et preuves photo',
            subtitle:
                'Numérisez vos pièces ou ajoutez des photos à votre constat.',
          ),
          const SizedBox(height: AppSpacing.md),
          // ── Scan mode card ───────────────────────────────────────────
          SectionCard(
            title: 'Type de capture',
            subtitle: 'Choisissez le document ou le véhicule à photographier.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ScanModeRow(
                  icon: Icons.directions_car_outlined,
                  title: 'Photos pour un constat',
                  subtitle: 'Photos et inspection des dégâts',
                  onTap: () => context.push(
                    LocalBackendConfig.enabled
                        ? RouteNames.constatIntroPath
                        : RouteNames.previewPath,
                  ),
                  primary: true,
                ),
                const SizedBox(height: AppSpacing.xs),
                _ScanModeRow(
                  icon: Icons.badge_outlined,
                  title: 'Carte grise',
                  subtitle: 'Lire la carte grise',
                  onTap: () => context.push(RouteNames.scanCarteGrisePath),
                ),
                const SizedBox(height: AppSpacing.xs),
                _ScanModeRow(
                  icon: Icons.credit_card_outlined,
                  title: 'Permis de conduire',
                  subtitle: 'Lire le permis',
                  onTap: () => context.push(RouteNames.scanPermisPath),
                ),
                const SizedBox(height: AppSpacing.xs),
                _ScanModeRow(
                  icon: Icons.shield_outlined,
                  title: 'Attestation d’assurance',
                  subtitle: 'Lire l’attestation',
                  onTap: () => context.push(
                    RouteNames.scanAssurancePath,
                    extra: InsuranceScanOrigin.profile.name,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpacing.sm),

          // ── Guidance card ────────────────────────────────────────────
          SectionCard(
            title: 'Pour une image lisible',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _guidanceTip(
                  theme,
                  Icons.wb_sunny_outlined,
                  'Choisissez un éclairage uniforme',
                ),
                _guidanceTip(
                  theme,
                  Icons.crop_free_outlined,
                  'Cadrez le document en entier',
                ),
                _guidanceTip(
                  theme,
                  Icons.flash_off_outlined,
                  'Évitez les reflets du flash',
                ),
                _guidanceTip(
                  theme,
                  Icons.straighten_outlined,
                  'Placez le document à plat',
                ),
                _guidanceTip(
                  theme,
                  Icons.rate_review_outlined,
                  'Vérifiez les champs extraits avant d’enregistrer',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScanModeRow extends StatelessWidget {
  const _ScanModeRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (primary) {
      return AppButton(label: title, icon: icon, onPressed: onTap);
    }

    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(AppRadius.button),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.button),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    Text(subtitle, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _guidanceTip(ThemeData theme, IconData icon, String text) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Icon(icon, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
      ],
    ),
  );
}
