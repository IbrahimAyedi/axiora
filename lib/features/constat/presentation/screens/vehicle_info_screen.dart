import '../../../../core/widgets/document_vision_consent.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/widgets/axiora_image_picker.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../profile/presentation/profile_editor_binding.dart';
import '../../../../core/services/document_ai_service.dart';
import '../../../../core/providers/ocr_provider.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/utils/vehicle_registration_date.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_loader.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

// screen mte3 vehicle information
// user y3abi vehicle info w ينجم yscan carte grise b OCR
class VehicleInfoScreen extends ConsumerStatefulWidget {
  const VehicleInfoScreen({
    super.key,
    this.editProfile = false,
    this.initialManufacturerType,
  });
  final bool editProfile;
  final String? initialManufacturerType;

  @override
  ConsumerState<VehicleInfoScreen> createState() => _VehicleInfoScreenState();
}

class _VehicleInfoScreenState extends ConsumerState<VehicleInfoScreen>
    with ProfileEditorBinding<VehicleInfoScreen> {
  bool get _editing =>
      widget.editProfile &&
      LocalBackendConfig.enabled &&
      LocalBackendConfig.isE2E;
  // key mte3 form bech nvalidiw inputs
  final _formKey = GlobalKey<FormState>();

  // image picker bech na5dhou carte grise men camera wala gallery
  final _imagePicker = AxioraImagePicker();

  // controllers mte3 vehicle fields
  late final TextEditingController _plateNumberController;
  late final TextEditingController _brandController;
  late final TextEditingController _manufacturerTypeController;
  late final TextEditingController _vinController;
  final _commercialModelController = TextEditingController();
  final _registrationDateController = TextEditingController();

  // true waqt OCR carte grise yekhdem
  bool _isScanningCarteGrise = false;
  bool? _latestVehicleScanSucceeded;

  @override
  void initState() {
    super.initState();
    final session = ref.read(appSessionProvider);
    final draft = session.activeConstat;
    _manufacturerTypeController = TextEditingController(
      text:
          widget.initialManufacturerType ??
          (_editing ? null : draft?.officialForm.partyA.vehicleTypeOrModel),
    );
    if (_editing) {
      _plateNumberController = TextEditingController();
      _brandController = TextEditingController();
      _vinController = TextEditingController();
      loadEditableProfile('vehicle', (data) {
        _plateNumberController.text = data['plateNumber'] as String? ?? '';
        _brandController.text = data['brand'] as String? ?? '';
        _vinController.text = data['vin'] as String? ?? '';
        _commercialModelController.text = data['model'] as String? ?? '';
        _registrationDateController.text =
            data['firstRegistrationDate'] as String? ?? '';
      });
      return;
    }

    // vehicle profile principal
    final profile = session.mainVehicleProfile;

    // vehicle snapshot saved fi active constat ken mawjoud
    final snapshot = draft?.vehicleSnapshot;

    // n3abbiw plate number men snapshot wala profile
    _plateNumberController = TextEditingController(
      text: snapshot?['plateNumber'] as String? ?? profile?.plateNumber ?? '',
    );

    // n3abbiw brand
    _brandController = TextEditingController(
      text: snapshot?['brand'] as String? ?? profile?.brand ?? '',
    );

    // n3abbiw VIN
    _vinController = TextEditingController(
      text: snapshot?['vin'] as String? ?? profile?.vin ?? '',
    );
  }

  @override
  void dispose() {
    // nfas5ou controllers bech ma ysirch memory leak
    _plateNumberController.dispose();
    _brandController.dispose();
    _manufacturerTypeController.dispose();
    _vinController.dispose();
    _commercialModelController.dispose();
    _registrationDateController.dispose();
    super.dispose();
  }

  // tsajel vehicle draft w temchi lel insurance step
  Future<void> _continueToInsurance() async {
    // nvalidiw form 9bal ma nkamlou
    if (!_formKey.currentState!.validate()) return;
    if (_editing) {
      await saveEditableProfile({
        'plateNumber': _plateNumberController.text.trim(),
        'brand': _brandController.text.trim(),
        'vin': _vinController.text.trim(),
        'model': _commercialModelController.text.trim(),
        'firstRegistrationDate': civilDate(
          parseVehicleRegistrationDate(_registrationDateController.text),
        ),
      });
      return;
    }

    // nsajlou vehicle info fi active constat/session
    await ref
        .read(appSessionProvider.notifier)
        .saveConstatVehicleDraft(
          plateNumber: _plateNumberController.text.trim(),
          brand: _brandController.text.trim(),
          manufacturerType: _manufacturerTypeController.text.trim(),
          vin: _vinController.text.trim(),
        );

    if (!mounted) return;

    // nemchiw lel insurance info screen
    context.push(RouteNames.insuranceInfoPath);
  }

  // t7el bottom sheet bech user ya5tar camera wala gallery
  Future<void> _chooseCarteGriseImageSource() async {
    // nsakrou keyboard ken mawjoud
    FocusScope.of(context).unfocus();

    // nwarriw source sheet
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      sheetAnimationStyle: AppMotion.overlay(context),
      builder: (context) => const _CarteGriseSourceSheet(),
    );

    // ken user cancel, nوقفou
    if (!mounted || source == null) return;

    // nebdew scan carte grise
    await _scanCarteGrise(source);
  }

  // ta3mel OCR scan lel carte grise
  Future<void> _scanCarteGrise(ImageSource source) async {
    // ken deja fama scan yekhdem, nوقفou
    if (_isScanningCarteGrise) return;

    // njibou OCR service men provider

    // nbadlou state l scanning
    setState(() {
      _isScanningCarteGrise = true;
    });

    try {
      // na5dhou image men camera wala gallery
      final pickedFile = await _imagePicker.pickImage(context, source: source);
      if (!mounted) return;

      // ken user cancel image picker
      if (pickedFile == null) {
        setState(() {
          _isScanningCarteGrise = false;
        });
        return;
      }

      final accepted = await confirmConfiguredDocumentVision(
        context,
        image: File(pickedFile.path),
      );
      if (!mounted) return;
      if (!accepted) {
        setState(() => _isScanningCarteGrise = false);
        return;
      }

      final notifier = ref.read(appSessionProvider.notifier);
      notifier.startCarteGriseScan(source: source.name);
      notifier.markActiveScanProcessing();
      final vehicleData = await ref
          .read(ocrServiceProvider)
          .readVehicleRegistration(File(pickedFile.path));
      if (!mounted) return;

      notifier.completeCarteGriseScan(
        plateNumber: vehicleData.plateNumber ?? '',
        ownerName: vehicleData.ownerName ?? '',
        brand: vehicleData.brand ?? '',
        model: vehicleData.model ?? '',
        vin: vehicleData.vin ?? '',
        manufacturerType: vehicleData.manufacturerType,
        registrationDate: vehicleData.registrationDate,
        uncertainFields: vehicleData.uncertainFields,
        confidence: vehicleData.confidence,
      );
      setState(() => _latestVehicleScanSucceeded = true);
      final reviewed = await context.push<Map<String, String>>(
        RouteNames.carteGriseResultPath,
        extra: {
          'plateNumber': _plateNumberController.text,
          'brand': _brandController.text,
          'manufacturerType': _manufacturerTypeController.text,
          'vin': _vinController.text,
          'model': _commercialModelController.text,
          'registrationDate': _registrationDateController.text,
        },
      );
      if (!mounted || reviewed == null) return;
      _plateNumberController.text = reviewed['plateNumber']!;
      _brandController.text = reviewed['brand']!;
      _manufacturerTypeController.text = reviewed['manufacturerType']!;
      _vinController.text = reviewed['vin']!;
      _commercialModelController.text = reviewed['model'] ?? '';
      _registrationDateController.text = reviewed['registrationDate'] ?? '';
    } catch (error) {
      if (!mounted) return;
      setState(() => _latestVehicleScanSucceeded = false);
      final message = localDocumentScanErrorMessage(
        error,
        'vehicle_registration',
      );
      ref.read(appSessionProvider.notifier).rejectActiveDocumentScan(message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      // nرجعou scanning false
      if (mounted) {
        setState(() {
          _isScanningCarteGrise = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      title: 'Véhicule',
      subtitle: 'Informations véhicule',
      currentStep: _editing ? null : 4,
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
                    title: 'Véhicule',
                    icon: Icons.directions_car_outlined,
                    subtitle:
                        'Renseignez les informations figurant sur la carte grise.',
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // checklist mte3 step
                  const SectionCard(
                    title: 'Préparez ces éléments',
                    subtitle: 'Essentiels pour avancer dans la déclaration',
                    child: Column(
                      children: [
                        _ChecklistRow(
                          'Immatriculation, marque, type constructeur et VIN.',
                        ),
                        _ChecklistRow(
                          'Références de propriété ou de contrat liées au véhicule.',
                        ),
                        _ChecklistRow('Prêt pour l\'étape photos et dégâts.'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // section mte3 vehicle details
                  SectionCard(
                    title: 'Informations véhicule',
                    subtitle:
                        'Pré-rempli depuis votre profil véhicule sauvegardé',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _DocumentScanCard(
                          title: 'Carte grise',
                          subtitle:
                              'Scanner le document pour preremplir le vehicule.',
                          scanSucceeded: _latestVehicleScanSucceeded,
                          isScanning: _isScanningCarteGrise,
                          onPressed: _isScanningCarteGrise
                              ? null
                              : _chooseCarteGriseImageSource,
                        ),

                        if (_isScanningCarteGrise) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                          const SizedBox(height: 8),
                          Text(
                            'Traitement de la carte grise...',
                            style: Theme.of(context).textTheme.bodySmall,
                            textAlign: TextAlign.center,
                          ),
                        ],
                        const SizedBox(height: 16),

                        AppTextInput(
                          label: 'Immatriculation',
                          controller: _plateNumberController,
                          validator: (value) => Validators.requiredField(
                            value,
                            label: 'Immatriculation',
                          ),
                        ),
                        const SizedBox(height: 16),

                        AppTextInput(
                          label: 'Marque',
                          controller: _brandController,
                          validator: (value) =>
                              Validators.requiredField(value, label: 'Marque'),
                        ),
                        const SizedBox(height: 16),

                        AppTextInput(
                          label: 'Type constructeur',
                          controller: _manufacturerTypeController,
                          readOnly: _editing,
                          hint: _editing ? 'Renseigné dans le constat' : null,
                          validator: _editing
                              ? null
                              : (value) => Validators.requiredField(
                                  value,
                                  label: 'Type constructeur',
                                ),
                        ),
                        const SizedBox(height: 16),

                        AppTextInput(
                          label: 'VIN (Numéro de châssis)',
                          controller: _vinController,
                          hint: 'Donnée document optionnelle',
                        ),
                        if (_editing) ...[
                          const SizedBox(height: 16),
                          AppTextInput(
                            label: 'Modèle commercial',
                            controller: _commercialModelController,
                          ),
                          const SizedBox(height: 16),
                          AppTextInput(
                            label: 'Première mise en circulation',
                            hint: 'JJ/MM/AAAA',
                            controller: _registrationDateController,
                            validator: (value) =>
                                value != null &&
                                    value.trim().isNotEmpty &&
                                    parseVehicleRegistrationDate(value) == null
                                ? 'Date invalide (JJ/MM/AAAA)'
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
                              : 'Continuer vers l\'assurance',
                          icon: Icons.arrow_forward_rounded,
                          onPressed:
                              _editing &&
                                  (profileSaving || profileDocument == null)
                              ? null
                              : _continueToInsurance,
                        ),
                        const SizedBox(height: 12),

                        AppButton(
                          label: _editing
                              ? 'Retour au profil'
                              : 'Retour aux informations conducteur',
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
    required this.scanSucceeded,
    required this.isScanning,
    required this.onPressed,
  });

  final String title;
  final String subtitle;
  final bool? scanSucceeded;
  final bool isScanning;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isScanned = !isScanning && scanSucceeded == true;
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
                  Icons.directions_car_filled_outlined,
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
                      label: isScanning
                          ? 'Scan en cours'
                          : switch (scanSucceeded) {
                              true => 'Nouvelle lecture disponible',
                              false => 'Dernier scan non abouti',
                              null => 'Aucune nouvelle lecture',
                            },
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

// bottom sheet bech user ya5tar source mte3 carte grise image
class _CarteGriseSourceSheet extends StatelessWidget {
  const _CarteGriseSourceSheet();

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
