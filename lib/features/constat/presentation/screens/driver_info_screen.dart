import '../../../../core/widgets/document_vision_consent.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/widgets/axiora_image_picker.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/models/driver_profile.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/document_ai_service.dart';
import '../../../../core/providers/ocr_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../profile/presentation/profile_editor_binding.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/utils/constat_field_validation.dart';
import '../../../../core/utils/ocr_date_parser.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_loader.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

// screen mte3 driver information
// user y3abi driver info w ينجم yscan permis b OCR
class DriverInfoScreen extends ConsumerStatefulWidget {
  const DriverInfoScreen({super.key, this.editProfile = false});
  final bool editProfile;

  @override
  ConsumerState<DriverInfoScreen> createState() => _DriverInfoScreenState();
}

class _DriverInfoScreenState extends ConsumerState<DriverInfoScreen>
    with ProfileEditorBinding<DriverInfoScreen> {
  bool get _editing =>
      widget.editProfile &&
      LocalBackendConfig.enabled &&
      LocalBackendConfig.isE2E;
  // key mte3 form bech nvalidiw inputs
  final _formKey = GlobalKey<FormState>();

  // image picker bech na5dhou permis men camera wala gallery
  final _imagePicker = AxioraImagePicker();

  // controllers mte3 driver fields
  late final TextEditingController _fullNameController;
  late final TextEditingController _licenseNumberController;
  late final TextEditingController _nationalIdController;
  final _licenseIssueDateController = TextEditingController();

  // true waqt OCR permis yekhdem
  bool _isScanningPermis = false;
  bool? _latestPermisScanSucceeded;
  String _initialDriverName = '';

  @override
  void initState() {
    super.initState();
    if (_editing) {
      _fullNameController = TextEditingController();
      _licenseNumberController = TextEditingController();
      _nationalIdController = TextEditingController();
      loadEditableProfile('driver', (data) {
        final profile = DriverProfile.fromJson(data);
        _fullNameController.text = profile.fullName;
        _licenseNumberController.text = profile.licenseNumber ?? '';
        _nationalIdController.text = profile.nationalId ?? '';
      });
      return;
    }

    // njibou session data
    final session = ref.read(appSessionProvider);

    // profile conducteur principal
    final profile = session.mainDriverProfile;

    // snapshot saved fi active constat ken mawjoud
    final rawSnapshot = session.activeConstat?.driverSnapshot;
    final snapshot = rawSnapshot == null
        ? null
        : DriverProfile.fromJson(rawSnapshot);
    final official = session.activeConstat?.officialForm.partyA;
    final issueDate =
        official?.licenseIssueDate ??
        snapshot?.licenseIssueDate ??
        OcrDateParser.tryParse(switch (rawSnapshot?['licenseIssueDate']) {
          final String value => value,
          _ => null,
        }) ??
        profile?.licenseIssueDate;
    if (issueDate != null) {
      _licenseIssueDateController.text = issueDate
          .toIso8601String()
          .split('T')
          .first;
    }

    final personalName = composeDriverDisplayName(
      firstName: snapshot?.firstName ?? profile?.firstName,
      lastName: snapshot?.lastName ?? profile?.lastName,
      fullName: snapshot?.fullName.isNotEmpty == true
          ? snapshot!.fullName
          : profile?.fullName,
      birthPlace: snapshot?.birthPlace ?? profile?.birthPlace,
    );
    final reviewedName = snapshot?.driverDocumentScanId != null
        ? snapshot?.fullName
        : profile?.driverDocumentScanId != null
        ? profile?.fullName
        : null;

    // Keep the dedicated location out of the displayed driver identity.
    _fullNameController = TextEditingController(
      text: reviewedName != null && official?.driverFullName == reviewedName
          ? reviewedName
          : official?.displayDriverName.isNotEmpty == true
          ? official!.displayDriverName
          : reviewedName ?? personalName ?? session.currentUser.fullName ?? '',
    );

    _initialDriverName = _fullNameController.text;

    // n3abbiw license number
    _licenseNumberController = TextEditingController(
      text: official?.licenseNumber.isNotEmpty == true
          ? official!.licenseNumber
          : snapshot?.licenseNumber ?? profile?.licenseNumber ?? '',
    );

    // n3abbiw national id
    _nationalIdController = TextEditingController(
      text: snapshot?.nationalId ?? profile?.nationalId ?? '',
    );
  }

  @override
  void dispose() {
    // nfas5ou controllers bech ma ysirch memory leak
    _fullNameController.dispose();
    _licenseNumberController.dispose();
    _nationalIdController.dispose();
    _licenseIssueDateController.dispose();
    super.dispose();
  }

  // tsajel driver draft w temchi lel vehicle step
  Future<void> _continueToVehicle() async {
    // nvalidiw form 9bal ma nkamlou
    if (!_formKey.currentState!.validate()) return;
    if (_editing) {
      await saveEditableProfile({
        'fullName': _fullNameController.text.trim(),
        'licenseNumber': _licenseNumberController.text.trim(),
        'nationalId': _nationalIdController.text.trim(),
      });
      return;
    }

    // nsajlou driver info fi active constat/session
    final fullName = _fullNameController.text.trim();
    await ref
        .read(appSessionProvider.notifier)
        .saveConstatDriverDraft(
          fullName: fullName,
          licenseNumber: _licenseNumberController.text.trim(),
          nationalId: _nationalIdController.text.trim(),
          updateOfficialName: fullName != _initialDriverName.trim(),
          issueDate: _licenseIssueDateController.text.trim(),
        );

    if (!mounted) return;

    // nemchiw lel vehicle info screen
    context.push(RouteNames.vehicleInfoPath);
  }

  // t7el bottom sheet bech user ya5tar camera wala gallery
  Future<void> _choosePermisImageSource() async {
    // nsakrou keyboard ken mawjoud
    FocusScope.of(context).unfocus();

    // nwarriw source sheet
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      sheetAnimationStyle: AppMotion.overlay(context),
      builder: (context) => const _PermisSourceSheet(),
    );

    // ken user cancel, nوقفou
    if (!mounted || source == null) return;

    // nebdew scan permis
    await _scanPermis(source);
  }

  // ta3mel OCR scan lel permis
  Future<void> _scanPermis(ImageSource source) async {
    // ken deja fama scan yekhdem, nوقفou
    if (_isScanningPermis) return;

    // nbadlou state l scanning
    setState(() {
      _isScanningPermis = true;
    });

    try {
      // na5dhou image men camera wala gallery
      final pickedFile = await _imagePicker.pickImage(context, source: source);
      if (!mounted) return;

      // ken user cancel image picker
      if (pickedFile == null) {
        setState(() {
          _isScanningPermis = false;
        });
        return;
      }

      final accepted = await confirmConfiguredDocumentVision(
        context,
        image: File(pickedFile.path),
      );
      if (!mounted) return;
      if (!accepted) {
        setState(() => _isScanningPermis = false);
        return;
      }

      final notifier = ref.read(appSessionProvider.notifier);
      notifier.startPermisScan(source: source.name);
      notifier.markActiveScanProcessing();

      final driverData = await ref
          .read(ocrServiceProvider)
          .readDriverLicense(File(pickedFile.path));
      if (!mounted) return;
      notifier.completePermisScan(driverData);
      setState(() => _latestPermisScanSucceeded = true);

      final confirmed = await context.push<bool>(
        RouteNames.permisResultPath,
        extra: <String, String>{
          if (_fullNameController.text != _initialDriverName)
            'fullName': _fullNameController.text,
          'licenseNumber': _licenseNumberController.text,
          'nationalId': _nationalIdController.text,
          'issueDate': _licenseIssueDateController.text,
        },
      );
      if (!mounted || confirmed != true) return;
      final profile = ref.read(appSessionProvider).mainDriverProfile;
      if (profile == null) return;
      _fullNameController.text = profile.fullName;
      _initialDriverName = profile.fullName;
      _licenseNumberController.text = profile.licenseNumber ?? '';
      _nationalIdController.text = profile.nationalId ?? '';
      _licenseIssueDateController.text =
          profile.licenseIssueDate?.toIso8601String().split('T').first ?? '';
    } catch (error) {
      if (!mounted) return;
      final message = localDocumentScanErrorMessage(error, 'driving_license');
      ref.read(appSessionProvider.notifier).rejectActiveDocumentScan(message);
      setState(() => _latestPermisScanSucceeded = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      // nرجعou scanning false
      if (mounted) {
        setState(() {
          _isScanningPermis = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scanStatus = _isScanningPermis
        ? 'Scan en cours'
        : switch (_latestPermisScanSucceeded) {
            true => 'Nouvelle lecture disponible',
            false => 'Dernier scan non abouti',
            null => 'Aucune nouvelle lecture',
          };
    return AppPageScaffold(
      title: 'Conducteur',
      subtitle: 'Informations conducteur',
      currentStep: _editing ? null : 3,
      totalSteps: _editing ? null : 9,
      body: _editing && profileLoading
          ? const AppLoader()
          : Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_editing) profileStatus(),
                  const AxioraPageHeader(
                    title: 'Conducteur',
                    icon: Icons.person_outline_rounded,
                    subtitle:
                        'Renseignez l’identité, le permis et les coordonnées du conducteur.',
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // checklist mte3 step
                  const SectionCard(
                    title: 'Préparez ces éléments',
                    subtitle: 'Essentiels pour avancer dans la déclaration',
                    child: Column(
                      children: [
                        _ChecklistRow(
                          'Identité et coordonnées du conducteur de chaque partie.',
                        ),
                        _ChecklistRow(
                          'Numéro de permis ou informations de l\'assureur si disponibles.',
                        ),
                        _ChecklistRow(
                          'Prêt pour renseigner les informations du véhicule ensuite.',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // section mte3 driver details
                  SectionCard(
                    title: 'Informations conducteur',
                    subtitle: _latestPermisScanSucceeded == false
                        ? 'Les valeurs déjà présentes sont conservées.'
                        : 'Les valeurs du profil ou du constat restent affichées jusqu’à la confirmation.',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _DocumentScanCard(
                          title: 'Permis de conduire',
                          subtitle:
                              'Lire le permis sur cet appareil, puis vérifier les champs.',
                          status: scanStatus,
                          isScanned: _latestPermisScanSucceeded == true,
                          isScanning: _isScanningPermis,
                          onPressed: _isScanningPermis
                              ? null
                              : _choosePermisImageSource,
                        ),

                        if (_isScanningPermis) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                          const SizedBox(height: 8),
                          Text(
                            'Traitement de l\'image en cours...',
                            style: Theme.of(context).textTheme.bodySmall,
                            textAlign: TextAlign.center,
                          ),
                        ],
                        const SizedBox(height: 16),

                        AppTextInput(
                          label: 'Nom complet',
                          controller: _fullNameController,
                          validator: (value) {
                            final required = Validators.requiredField(
                              value,
                              label: 'Nom complet',
                            );
                            if (required != null || _editing) return required;
                            return value!.trim().split(RegExp(r'\s+')).length <
                                    2
                                ? 'Saisissez le prénom et le nom du conducteur.'
                                : null;
                          },
                        ),
                        const SizedBox(height: 16),

                        AppTextInput(
                          label: 'Numéro de permis',
                          controller: _licenseNumberController,
                          validator: validateDriverLicenseNumber,
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                        ),
                        const SizedBox(height: 16),

                        AppTextInput(
                          label: 'CIN / Carte nationale',
                          controller: _nationalIdController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(8),
                          ],
                          validator: validateTunisianCin,
                          autovalidateMode: AutovalidateMode.always,
                        ),
                        if (!_editing) ...[
                          const SizedBox(height: 16),
                          AppTextInput(
                            label: 'Date de délivrance du permis',
                            controller: _licenseIssueDateController,
                            hint: 'JJ/MM/AAAA',
                            keyboardType: TextInputType.datetime,
                            validator: (value) =>
                                OcrDateParser.tryParse(value) == null
                                ? 'Saisissez une date valide (JJ/MM/AAAA).'
                                : null,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  SectionCard(
                    title: 'Actions',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppButton(
                          label: _editing
                              ? (profileSaving
                                    ? 'Enregistrement...'
                                    : 'Enregistrer et confirmer le profil')
                              : 'Continuer vers le véhicule',
                          icon: Icons.arrow_forward_rounded,
                          onPressed:
                              _editing &&
                                  (profileSaving || profileDocument == null)
                              ? null
                              : _continueToVehicle,
                        ),
                        const SizedBox(height: 12),

                        AppButton(
                          label: _editing
                              ? 'Retour au profil'
                              : 'Retour aux informations accident',
                          icon: Icons.arrow_back_rounded,
                          variant: AppButtonVariant.secondary,
                          onPressed: () => context.pop(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _DocumentScanCard extends StatelessWidget {
  const _DocumentScanCard({
    required this.title,
    required this.subtitle,
    required this.status,
    required this.isScanned,
    required this.isScanning,
    required this.onPressed,
  });

  final String title;
  final String subtitle;
  final String status;
  final bool isScanned;
  final bool isScanning;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = isScanned ? AppColors.success : AppColors.trustBlue;
    final statusBackground = isScanned
        ? AppColors.successLight
        : AppColors.primaryLight;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.badge_outlined,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _ScanStatusChip(
                      label: status,
                      color: statusColor,
                      background: statusBackground,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              isScanning
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    )
                  : const Icon(
                      Icons.document_scanner_outlined,
                      color: AppColors.primary,
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanStatusChip extends StatelessWidget {
  const _ScanStatusChip({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// bottom sheet bech user ya5tar source mte3 permis image
class _PermisSourceSheet extends StatelessWidget {
  const _PermisSourceSheet();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // camera option
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.of(context).pop(ImageSource.camera),
            ),

            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choisir depuis la galerie'),
              onTap: () => Navigator.of(context).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
  }
}

// row sghira mte3 checklist
class _ChecklistRow extends StatelessWidget {
  const _ChecklistRow(this.text);

  // text mte3 checklist item
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // check icon
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.check_circle_outline, size: 18),
          ),
          const SizedBox(width: 10),

          // checklist text
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
