import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/insurance_profile.dart';
import '../../../../core/models/insurance_scan_origin.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../profile_editor_binding.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_loader.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

class InsuranceProfileScreen extends ConsumerStatefulWidget {
  const InsuranceProfileScreen({super.key});

  @override
  ConsumerState<InsuranceProfileScreen> createState() =>
      _InsuranceProfileScreenState();
}

class _InsuranceProfileScreenState extends ConsumerState<InsuranceProfileScreen>
    with ProfileEditorBinding<InsuranceProfileScreen> {
  final _formKey = GlobalKey<FormState>();

  final _insuranceNumberController = TextEditingController();
  final _companyNameController = TextEditingController();
  final _insuredFullNameController = TextEditingController();
  final _startDateController = TextEditingController();
  final _endDateController = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  DateTime? _startDate;
  DateTime? _endDate;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _insuranceNumberController.dispose();
    _companyNameController.dispose();
    _insuredFullNameController.dispose();
    _startDateController.dispose();
    _endDateController.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    if (LocalBackendConfig.enabled) {
      await loadEditableProfile('insurance', (data) {
        _insuranceNumberController.text =
            data['contractNumber'] as String? ?? '';
        _companyNameController.text = data['companyName'] as String? ?? '';
        _insuredFullNameController.text =
            data['insuredFullName'] as String? ?? '';
        _startDate = DateTime.tryParse(data['startDate'] as String? ?? '');
        _endDate = DateTime.tryParse(data['endDate'] as String? ?? '');
        _startDateController.text = _startDate == null
            ? ''
            : _formatDate(_startDate!);
        _endDateController.text = _endDate == null
            ? ''
            : _formatDate(_endDate!);
      });
      if (mounted) setState(() => _loading = false);
      return;
    }
    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(authUser.uid)
          .collection('profile')
          .doc('insurance')
          .get();

      if (doc.exists) {
        final data = doc.data()!;
        final now = DateTime.now();
        final profile = InsuranceProfile.fromJson({
          ...data,
          'id': 'insurance_profile_${authUser.uid}',
          'userId': authUser.uid,
          'isPrimary': true,
          'verificationStatus': ProfileVerificationStatus.confirmed.value,
          'createdAt': data['createdAt'] ?? now.toIso8601String(),
          'updatedAt': data['updatedAt'] ?? now.toIso8601String(),
        });
        ref
            .read(appSessionProvider.notifier)
            .updateMainInsuranceProfileInState(profile);
        _insuranceNumberController.text = profile.contractNumber;
        _companyNameController.text = profile.companyName;
        _insuredFullNameController.text = profile.insuredFullName ?? '';

        _startDate = profile.startDate;
        _endDate = profile.endDate;
        if (_startDate != null) {
          _startDateController.text = _formatDate(_startDate!);
        }
        if (_endDate != null) {
          _endDateController.text = _formatDate(_endDate!);
        }
      } else {
        // Prefill insurance number from account
        final session = ref.read(appSessionProvider);
        _insuranceNumberController.text =
            session.currentUser.insuranceNumber ?? '';
      }
    } catch (_) {
      final session = ref.read(appSessionProvider);
      _insuranceNumberController.text =
          session.currentUser.insuranceNumber ?? '';
    }

    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    if (LocalBackendConfig.enabled) {
      if (_startDate != null &&
          _endDate != null &&
          _startDate!.isAfter(_endDate!)) {
        _unavailable('La date de fin doit suivre la date de début.');
        return;
      }
      setState(() => _saving = true);
      final saved = await saveEditableProfile({
        'contractNumber': _insuranceNumberController.text.trim(),
        'companyName': _companyNameController.text.trim(),
        'insuredFullName': _insuredFullNameController.text.trim(),
        'startDate': _startDate?.toIso8601String(),
        'endDate': _endDate?.toIso8601String(),
      });
      if (mounted) setState(() => _saving = false);
      if (saved && mounted) context.go(RouteNames.homePath);
      return;
    }

    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null) return;

    setState(() => _saving = true);

    try {
      final now = DateTime.now();
      final existing = ref.read(appSessionProvider).mainInsuranceProfile;
      final profile =
          (existing ??
                  InsuranceProfile(
                    id: 'insurance_profile_${authUser.uid}',
                    userId: authUser.uid,
                    contractNumber: _insuranceNumberController.text.trim(),
                    companyName: _companyNameController.text.trim(),
                    isPrimary: true,
                    verificationStatus: ProfileVerificationStatus.confirmed,
                    createdAt: now,
                    updatedAt: now,
                  ))
              .copyWith(
                contractNumber: _insuranceNumberController.text.trim(),
                companyName: _companyNameController.text.trim(),
                insuredFullName: _insuredFullNameController.text.trim(),
                startDate: _startDate,
                endDate: _endDate,
                verificationStatus: ProfileVerificationStatus.confirmed,
                updatedAt: now,
              );

      await ref
          .read(appSessionProvider.notifier)
          .saveConfirmedInsuranceProfile(profile);

      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Profil assurance enregistré avec succès.'),
        ),
      );
      context.go(RouteNames.homePath);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Impossible d\'enregistrer le profil. Veuillez réessayer.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initial = (isStart ? _startDate : _endDate) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2040),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        _startDateController.text = _formatDate(picked);
      } else {
        _endDate = picked;
        _endDateController.text = _formatDate(picked);
      }
    });
  }

  String _formatDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  void _unavailable(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final policy = ref.watch(
      appSessionProvider.select((session) => session.mainInsuranceProfile),
    );
    return AppPageScaffold(
      title: 'Profil assurance',
      subtitle: 'Informations utilisées pour vos constats',
      body: _loading
          ? const SizedBox(
              height: 220,
              child: AppLoader(label: 'Chargement du profil assurance'),
            )
          : Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (policy != null &&
                      policy.contractNumber.trim().isNotEmpty) ...[
                    _PolicyPreview(policy: policy),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  if (LocalBackendConfig.enabled) profileStatus(),
                  SectionCard(
                    title: 'Informations d\'assurance',
                    subtitle:
                        'Ces données pré-rempliront automatiquement vos constats.',
                    icon: Icons.shield_outlined,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppTextInput(
                          label: 'Numéro d\'assurance',
                          controller: _insuranceNumberController,
                          prefixIcon: Icons.tag_outlined,
                          readOnly:
                              !LocalBackendConfig.enabled ||
                              (profileDocument?.data['contractNumber']
                                          as String? ??
                                      '')
                                  .trim()
                                  .isNotEmpty,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          LocalBackendConfig.enabled
                              ? 'Ce numéro est déclaré par vous et sa propriété reste à vérifier auprès de l’assureur. Il permet de vous adresser un constat. Après enregistrement, toute modification nécessite une validation administrateur.'
                              : 'Le numéro d\'assurance est lié à votre compte. Sa modification nécessite une validation administrateur.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurface.withValues(alpha: 0.5),
                                fontStyle: FontStyle.italic,
                              ),
                        ),
                        const SizedBox(height: 10),
                        AppButton(
                          label: 'Demander une modification',
                          icon: Icons.swap_horiz_outlined,
                          variant: AppButtonVariant.secondary,
                          onPressed: () {
                            context.push(RouteNames.insuranceChangeRequestPath);
                          },
                        ),
                        const SizedBox(height: 16),
                        AppTextInput(
                          label: 'Compagnie d\'assurance',
                          controller: _companyNameController,
                          validator: LocalBackendConfig.enabled
                              ? (value) => value == null || value.trim().isEmpty
                                    ? 'Compagnie requise'
                                    : null
                              : null,
                          prefixIcon: Icons.business_outlined,
                        ),
                        const SizedBox(height: 16),
                        AppTextInput(
                          label: 'Nom de l\'assuré',
                          controller: _insuredFullNameController,
                          prefixIcon: Icons.person_outline_rounded,
                        ),
                        const SizedBox(height: 16),
                        GestureDetector(
                          onTap: () => _pickDate(isStart: true),
                          child: AbsorbPointer(
                            child: AppTextInput(
                              label: 'Date de début',
                              controller: _startDateController,
                              prefixIcon: Icons.calendar_today_outlined,
                              hint: 'JJ/MM/AAAA',
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        GestureDetector(
                          onTap: () => _pickDate(isStart: false),
                          child: AbsorbPointer(
                            child: AppTextInput(
                              label: 'Date de fin',
                              controller: _endDateController,
                              prefixIcon: Icons.calendar_month_outlined,
                              hint: 'JJ/MM/AAAA',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppButton(
                    label: _saving
                        ? 'Enregistrement…'
                        : LocalBackendConfig.isE2E
                        ? 'Enregistrer et confirmer'
                        : 'Enregistrer',
                    icon: Icons.save_outlined,
                    onPressed:
                        _saving ||
                            profileSaving ||
                            (LocalBackendConfig.enabled &&
                                profileDocument == null)
                        ? null
                        : _save,
                  ),
                  const SizedBox(height: 12),
                  AppButton(
                    label: 'Scanner mon attestation',
                    icon: Icons.document_scanner_outlined,
                    variant: AppButtonVariant.secondary,
                    onPressed: () => context.push(
                      RouteNames.scanAssurancePath,
                      extra: InsuranceScanOrigin.profile.name,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _PolicyPreview extends StatelessWidget {
  const _PolicyPreview({required this.policy});

  final InsuranceProfile policy;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final dates = MaterialLocalizations.of(context);
    final contract = policy.contractNumber.trim();
    final start = policy.startDate;
    final end = policy.endDate;
    final vehicle = [
      policy.vehicleMake,
      policy.vehicleModelOrType,
      policy.vehicleRegistration,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' · ');
    final (status, statusIcon) = switch (policy.verificationStatus) {
      ProfileVerificationStatus.confirmed => (
        'Confirmé dans le profil',
        Icons.person_outline,
      ),
      ProfileVerificationStatus.extracted => (
        'Extrait du document',
        Icons.document_scanner_outlined,
      ),
      ProfileVerificationStatus.unverified => (
        'Informations déclarées',
        Icons.edit_note,
      ),
    };
    return Container(
      padding: const EdgeInsets.all(AppSpacing.gutter),
      decoration: BoxDecoration(
        gradient: AppGradients.navy,
        borderRadius: BorderRadius.circular(AppRadius.hero),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.shield_outlined, color: AppColors.aiCyan),
          const SizedBox(height: AppSpacing.sm),
          Text(
            policy.companyName.trim().isEmpty
                ? 'Contrat d’assurance'
                : policy.companyName,
            style: text.headlineSmall?.copyWith(
              color: AppColors.darkTextPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            contract.characters.length > 4
                ? 'Contrat •••• ${contract.characters.takeLast(4)}'
                : 'Contrat ••••',
            style: text.bodyMedium?.copyWith(
              color: AppColors.darkTextSecondary,
            ),
          ),
          for (final detail in [
            if (vehicle.isNotEmpty) vehicle,
            if (start != null) 'Début · ${dates.formatCompactDate(start)}',
            if (end != null) 'Fin · ${dates.formatCompactDate(end)}',
            if (policy.documentScanId?.isNotEmpty ?? false)
              'Attestation associée',
          ])
            Text(
              detail,
              style: text.bodyMedium?.copyWith(
                color: AppColors.darkTextSecondary,
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          AppBadge(
            label: status,
            icon: statusIcon,
            foregroundColor: AppColors.darkTextPrimary,
            backgroundColor: AppColors.darkSurface,
          ),
        ],
      ),
    );
  }
}
