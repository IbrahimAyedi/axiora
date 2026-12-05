import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/axiora_main_navigation.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _phoneController = TextEditingController();

  Map<String, dynamic>? _profileData;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    if (LocalBackendConfig.enabled) {
      final user = ref.read(appSessionProvider).currentUser;
      setState(() {
        _profileData = {'email': user.email};
        _loading = false;
      });
      return;
    }
    final authUser = FirebaseAuth.instance.currentUser;
    final session = ref.read(appSessionProvider);

    if (authUser == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }

    final fallbackParts = _splitName(
      session.currentUser.fullName ?? authUser.displayName,
    );

    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(authUser.uid)
          .get();

      final data = snapshot.data() ?? <String, dynamic>{};
      final firstName = _stringOrNull(data['firstName']) ?? fallbackParts[0];
      final lastName = _stringOrNull(data['lastName']) ?? fallbackParts[1];
      final phone =
          _stringOrNull(data['phone']) ??
          session.currentUser.phoneNumber ??
          authUser.phoneNumber ??
          '';

      _firstNameController.text = firstName;
      _lastNameController.text = lastName;
      _phoneController.text = phone;

      if (!mounted) return;
      setState(() {
        _profileData = {
          ...data,
          'firstName': firstName,
          'lastName': lastName,
          'phone': phone,
          'email':
              _stringOrNull(data['email']) ??
              authUser.email ??
              session.currentUser.email,
        };
        _loading = false;
      });
    } catch (_) {
      _firstNameController.text = fallbackParts[0];
      _lastNameController.text = fallbackParts[1];
      _phoneController.text =
          session.currentUser.phoneNumber ?? authUser.phoneNumber ?? '';

      if (!mounted) return;
      setState(() {
        _profileData = {
          'email': authUser.email ?? session.currentUser.email,
          'firstName': fallbackParts[0],
          'lastName': fallbackParts[1],
          'phone': _phoneController.text,
        };
        _loading = false;
      });
    }
  }

  Future<void> _saveProfile() async {
    if (LocalBackendConfig.enabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Modification du compte indisponible : aucune API de compte E2E. Vos champs sont conservés. Utilisez les profils ci-dessous.',
          ),
        ),
      );
      return;
    }
    if (!_formKey.currentState!.validate() || _saving) return;

    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null) return;

    setState(() => _saving = true);

    try {
      final currentData = _profileData ?? const <String, dynamic>{};
      final email =
          _stringOrNull(currentData['email']) ??
          authUser.email ??
          ref.read(appSessionProvider).currentUser.email;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(authUser.uid)
          .set({
            'uid': authUser.uid,
            'firstName': _firstNameController.text.trim(),
            'lastName': _lastNameController.text.trim(),
            'phone': _phoneController.text.trim(),
            'email': email,
            'insuranceId': currentData['insuranceId'],
            'contractNumber': currentData['contractNumber'],
            'agencyCode': currentData['agencyCode'],
            'createdAt':
                currentData['createdAt'] ?? FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));

      ref
          .read(appSessionProvider.notifier)
          .syncCurrentUserProfile(
            firstName: _firstNameController.text.trim(),
            lastName: _lastNameController.text.trim(),
            phone: _phoneController.text.trim(),
          );

      if (!mounted) return;
      setState(() {
        _profileData = {
          ...currentData,
          'uid': authUser.uid,
          'firstName': _firstNameController.text.trim(),
          'lastName': _lastNameController.text.trim(),
          'phone': _phoneController.text.trim(),
          'email': email,
        };
        _saving = false;
      });

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Profil enregistré.')));
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible d’enregistrer le profil.')),
      );
    }
  }

  Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Se déconnecter'),
        content: const Text(
          'Voulez-vous vraiment vous déconnecter de votre compte Axiora ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: AppColors.surface,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Se déconnecter'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    try {
      await ref.read(appSessionProvider.notifier).signOut();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Erreur lors de la déconnexion. Veuillez réessayer.'),
        ),
      );
    }
  }

  String? _stringOrNull(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  List<String> _splitName(String? fullName) {
    final parts =
        fullName
            ?.trim()
            .split(RegExp(r'\s+'))
            .where((value) => value.isNotEmpty)
            .toList() ??
        <String>[];

    if (parts.isEmpty) return ['', ''];
    if (parts.length == 1) return [parts.first, ''];
    return [parts.first, parts.sublist(1).join(' ')];
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(appSessionProvider);
    final local = LocalBackendConfig.enabled;
    final user = session.currentUser;
    final email =
        _stringOrNull(_profileData?['email']) ?? _stringOrNull(user.email);
    final accountName = [
      _stringOrNull(_profileData?['firstName']),
      _stringOrNull(_profileData?['lastName']),
    ].nonNulls.join(' ');
    final name =
        _stringOrNull(accountName) ??
        _stringOrNull(user.fullName) ??
        _stringOrNull(session.mainDriverProfile?.fullName);
    final initials = name
        ?.split(RegExp(r'\s+'))
        .take(2)
        .map((part) => part.characters.first.toUpperCase())
        .join();
    final driver = session.mainDriverProfile;

    return AppPageScaffold(
      backFallback: RouteNames.homePath,
      bottomNavigationBar: const AxioraMainNavigation(
        currentPath: RouteNames.profilePath,
      ),
      title: 'Mon profil',
      actions: [
        IconButton(
          tooltip: 'Paramètres',
          onPressed: () => context.push(RouteNames.settingsPath),
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AxioraPageHeader(
            title: name ?? 'Votre espace personnel',
            subtitle: email,
            initials: initials,
            icon: Icons.person_outline_rounded,
          ),
          const SizedBox(height: AppSpacing.md),
          if (_loading)
            const _ProfileSkeleton()
          else ...[
            if (local) ...[
              SectionCard(
                title: 'Vos profils',
                icon: Icons.directions_car_outlined,
                child: Column(
                  children: [
                    _ProfileLink(
                      label: 'Profil conducteur',
                      detail: _stringOrNull(driver?.fullName),
                      icon: Icons.badge_outlined,
                      route: RouteNames.driverProfilePath,
                    ),
                    const Divider(),
                    _ProfileLink(
                      label: 'Profil véhicule',
                      detail: _stringOrNull(session.mainVehicleProfile?.model),
                      icon: Icons.directions_car_outlined,
                      route: RouteNames.vehicleProfilePath,
                    ),
                    const Divider(),
                    _ProfileLink(
                      label: 'Profil assurance',
                      detail: _stringOrNull(
                        session.mainInsuranceProfile?.companyName,
                      ),
                      icon: Icons.shield_outlined,
                      route: RouteNames.insuranceProfilePath,
                    ),
                    const Divider(),
                    const _ProfileLink(
                      label: 'Documents',
                      icon: Icons.document_scanner_outlined,
                      route: RouteNames.scanPath,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ] else ...[
              SectionCard(
                title: 'Informations personnelles',
                icon: Icons.badge_outlined,
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppTextInput(
                        label: 'Prénom',
                        controller: _firstNameController,
                        prefixIcon: Icons.badge_outlined,
                        validator: (value) =>
                            Validators.requiredField(value, label: 'Prénom'),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      AppTextInput(
                        label: 'Nom',
                        controller: _lastNameController,
                        prefixIcon: Icons.badge_outlined,
                        validator: (value) =>
                            Validators.requiredField(value, label: 'Nom'),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      AppTextInput(
                        label: 'Téléphone',
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        prefixIcon: Icons.phone_outlined,
                        validator: Validators.phone,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      AppButton(
                        label: _saving ? 'Enregistrement…' : 'Enregistrer',
                        icon: Icons.save_outlined,
                        busy: _saving,
                        onPressed: _saving ? null : _saveProfile,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            SectionCard(
              title: 'Informations du compte',
              icon: Icons.manage_accounts_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _InfoRow(label: 'E-mail', value: email),
                  _InfoRow(label: 'Rôle', value: _stringOrNull(user.role)),
                  if (local) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'La modification du compte est indisponible. Les informations du conducteur, du véhicule et de l’assurance se gèrent dans leurs profils.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ] else ...[
                    _InfoRow(
                      label: 'Numéro d’assurance',
                      value: _stringOrNull(_profileData?['insuranceNumber']),
                    ),
                    _InfoRow(
                      label: 'Identifiant d’assurance',
                      value: _stringOrNull(_profileData?['insuranceId']),
                    ),
                    _InfoRow(
                      label: 'Numéro de contrat',
                      value: _stringOrNull(_profileData?['contractNumber']),
                    ),
                    _InfoRow(
                      label: 'Code agence',
                      value: _stringOrNull(_profileData?['agencyCode']),
                    ),
                    Text(
                      'Toute modification du numéro d’assurance nécessite une vérification.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Se déconnecter',
              icon: Icons.logout_rounded,
              variant: AppButtonVariant.secondary,
              onPressed: () => _confirmLogout(context, ref),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProfileLink extends StatelessWidget {
  const _ProfileLink({
    required this.label,
    required this.icon,
    required this.route,
    this.detail,
  });

  final String label;
  final IconData icon;
  final String route;
  final String? detail;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    minTileHeight: AppSpacing.touchTarget,
    title: Text(label),
    subtitle: detail == null ? null : Text(detail!),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => context.push(route),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value ?? 'Indisponible',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: value == null
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHigh;
    return Semantics(
      label: 'Chargement du profil',
      liveRegion: true,
      child: SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final width in [136.0, 208.0, 160.0])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Container(
                  height: AppSpacing.sm,
                  width: width,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
