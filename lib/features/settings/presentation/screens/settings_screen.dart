import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/providers/theme_provider.dart';
import '../../../../core/storage/cache_keys.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/section_card.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool notificationsEnabled = true;
  bool soundEnabled = true;
  bool vibrationEnabled = true;
  String language = 'English';

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final isDarkMode = themeMode == ThemeMode.dark;

    return AppPageScaffold(
      title: 'Paramètres',
      backFallback: RouteNames.profilePath,
      body: Column(
        children: [
          SectionCard(
            title: 'Apparence',
            icon: Icons.palette_outlined,
            child: _CustomSwitchTile(
              title: 'Mode sombre',
              subtitle: isDarkMode
                  ? 'Thème sombre activé'
                  : 'Thème clair activé',
              value: isDarkMode,
              onChanged: (value) {
                ref.read(themeModeProvider.notifier).toggleTheme();
              },
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SectionCard(
            title: 'Notifications et retour tactile',
            icon: Icons.notifications_outlined,
            child: Column(
              children: [
                _CustomSwitchTile(
                  title: 'Notifications',
                  value: notificationsEnabled,
                  onChanged: (value) =>
                      setState(() => notificationsEnabled = value),
                ),
                const SizedBox(height: AppSpacing.sm),
                _CustomSwitchTile(
                  title: 'Son',
                  value: soundEnabled,
                  onChanged: (value) => setState(() => soundEnabled = value),
                ),
                const SizedBox(height: AppSpacing.sm),
                _CustomSwitchTile(
                  title: 'Vibration',
                  value: vibrationEnabled,
                  onChanged: (value) =>
                      setState(() => vibrationEnabled = value),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SectionCard(
            title: 'Langue',
            icon: Icons.language_rounded,
            subtitle: 'La sélection est disponible en aperçu.',
            child: DropdownButtonFormField<String>(
              initialValue: language,
              items: const [
                DropdownMenuItem(value: 'English', child: Text('Anglais')),
                DropdownMenuItem(value: 'French', child: Text('Français')),
                DropdownMenuItem(value: 'Arabic', child: Text('Arabe')),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => language = value);
                }
              },
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SectionCard(
            title: 'Compte',
            icon: Icons.manage_accounts_outlined,
            child: AppButton(
              label: 'Se déconnecter',
              icon: Icons.logout_rounded,
              variant: AppButtonVariant.secondary,
              onPressed: () async {
                if (LocalBackendConfig.enabled) {
                  await ref.read(appSessionProvider.notifier).signOut();
                  if (context.mounted) context.go(RouteNames.loginPath);
                  return;
                }
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool(CacheKeys.rememberMe, false);
                await FirebaseAuth.instance.signOut();
                if (!context.mounted) return;
                context.go(RouteNames.loginPath);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomSwitchTile extends StatelessWidget {
  const _CustomSwitchTile({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    value: value,
    onChanged: onChanged,
  );
}
