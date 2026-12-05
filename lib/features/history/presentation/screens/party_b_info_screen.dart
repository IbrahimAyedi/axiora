import '../../../../core/widgets/document_vision_consent.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/widgets/axiora_image_picker.dart';

import '../../../../core/models/insurance_ocr_response.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/models/insurance_profile.dart';
import '../../../../core/models/ocr_result.dart';
import '../../../../core/models/official_constat_form.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/providers/ocr_provider.dart';
import '../../../../core/widgets/section_card.dart';
import '../../../constat/presentation/screens/signature_capture_screen.dart';

part 'fastify_party_b_review.dart';

Future<bool> savePartyBInfoSequentially({
  required Future<bool> Function() saveDriver,
  required Future<bool> Function() saveVehicle,
  required Future<bool> Function() saveInsurance,
}) async {
  if (!await saveDriver()) return false;
  if (!await saveVehicle()) return false;
  return saveInsurance();
}

class PartyBInfoScreen extends ConsumerStatefulWidget {
  const PartyBInfoScreen({required this.constatId, this.ownerUid, super.key});

  final String constatId;

  /// UID of the user who owns the constat. Present when navigating from a
  /// cross-user approval notification so that Firestore saves go to the
  /// correct owner path. The constat is already loaded into session state by
  /// [ConstatDetailScreen] before this screen is pushed, so no fetch is
  /// needed here.
  final String? ownerUid;

  @override
  ConsumerState<PartyBInfoScreen> createState() => _PartyBInfoScreenState();
}

class _PartyBInfoScreenState extends ConsumerState<PartyBInfoScreen> {
  final _formKey = GlobalKey<FormState>();
  final _imagePicker = AxioraImagePicker();

  // Driver controllers
  late final TextEditingController _driverFullNameController;
  late final TextEditingController _driverFirstNameController;
  late final TextEditingController _driverLastNameController;
  late final TextEditingController _driverAddressController;
  late final TextEditingController _driverLicenseNumberController;
  late final TextEditingController _driverLicenseIssueDateController;
  late final TextEditingController _driverNationalIdController;
  late final TextEditingController _driverPhoneNumberController;

  // Vehicle controllers
  late final TextEditingController _vehiclePlateNumberController;
  late final TextEditingController _vehicleBrandController;
  late final TextEditingController _vehicleModelController;
  late final TextEditingController _vehicleVinController;
  late final TextEditingController _vehicleComingFromController;
  late final TextEditingController _vehicleGoingToController;

  // Insurance controllers
  late final TextEditingController _insuranceNumberController;
  late final TextEditingController _insuranceCompanyNameController;
  late final TextEditingController _insurancePolicyHolderNameController;
  late final TextEditingController _insurancePolicyTypeController;
  late final TextEditingController _insuranceAgencyController;
  late final TextEditingController _insuranceValidFromController;
  late final TextEditingController _insuranceValidToController;

  // Official insured and side-specific declaration fields.
  late final TextEditingController _insuredFirstNameController;
  late final TextEditingController _insuredLastNameController;
  late final TextEditingController _insuredAddressController;
  late final TextEditingController _insuredPhoneController;
  late final TextEditingController _insuredProfessionController;
  late final TextEditingController _apparentDamageController;
  late final TextEditingController _observationsController;
  late Set<String> _circumstances;
  FormPoint? _initialImpact;

  bool _isScanningPermis = false;
  bool _isScanningCarteGrise = false;
  bool _isScanningAssurance = false;
  bool _isSaving = false;
  late List<FormPoint> _signature;

  @override
  void initState() {
    super.initState();
    final notifier = ref.read(appSessionProvider.notifier);
    final constat = notifier.getConstatById(widget.constatId);
    final official = constat?.officialForm.partyB ?? const OfficialPartyForm();

    // Initialize driver controllers
    _driverFullNameController = TextEditingController(
      text: constat?.partyBDriverSnapshot?['fullName'] as String? ?? '',
    );
    _driverFirstNameController = TextEditingController(
      text: official.driverFirstName,
    );
    _driverLastNameController = TextEditingController(
      text: official.driverLastName,
    );
    _driverAddressController = TextEditingController(
      text: official.driverAddress,
    );
    _driverLicenseNumberController = TextEditingController(
      text: official.licenseNumber.isNotEmpty
          ? official.licenseNumber
          : constat?.partyBDriverSnapshot?['licenseNumber'] as String? ?? '',
    );
    _driverLicenseIssueDateController = TextEditingController(
      text: official.licenseIssueDate?.toIso8601String().split('T').first ?? '',
    );
    _driverNationalIdController = TextEditingController(
      text: constat?.partyBDriverSnapshot?['nationalId'] as String? ?? '',
    );
    _driverPhoneNumberController = TextEditingController(
      text: constat?.partyBDriverSnapshot?['phoneNumber'] as String? ?? '',
    );
    _insuredFirstNameController = TextEditingController(
      text: official.insuredFirstName,
    );
    _insuredLastNameController = TextEditingController(
      text: official.insuredLastName,
    );
    _insuredAddressController = TextEditingController(
      text: official.insuredAddress,
    );
    _insuredPhoneController = TextEditingController(
      text: official.insuredPhoneNumber.isNotEmpty
          ? official.insuredPhoneNumber
          : constat?.partyBDriverSnapshot?['phoneNumber'] as String? ?? '',
    );
    _insuredProfessionController = TextEditingController(
      text: official.insuredProfession,
    );
    _signature = List.of(constat?.officialForm.partyB.signature ?? const []);

    // Initialize vehicle controllers
    _vehiclePlateNumberController = TextEditingController(
      text: constat?.partyBVehicleSnapshot?['plateNumber'] as String? ?? '',
    );
    _vehicleBrandController = TextEditingController(
      text: constat?.partyBVehicleSnapshot?['brand'] as String? ?? '',
    );
    _vehicleModelController = TextEditingController(
      text: constat?.partyBVehicleSnapshot?['model'] as String? ?? '',
    );
    _vehicleVinController = TextEditingController(
      text: constat?.partyBVehicleSnapshot?['vin'] as String? ?? '',
    );
    _vehicleComingFromController = TextEditingController(
      text: official.comingFrom,
    );
    _vehicleGoingToController = TextEditingController(text: official.goingTo);

    // Initialize insurance controllers
    _insuranceNumberController = TextEditingController(
      text:
          constat?.partyBInsuranceSnapshot?['insuranceNumber'] as String? ?? '',
    );
    _insuranceCompanyNameController = TextEditingController(
      text: constat?.partyBInsuranceSnapshot?['companyName'] as String? ?? '',
    );
    _insurancePolicyHolderNameController = TextEditingController(
      text:
          constat?.partyBInsuranceSnapshot?['policyHolderName'] as String? ??
          '',
    );
    _insurancePolicyTypeController = TextEditingController(
      text: constat?.partyBInsuranceSnapshot?['policyType'] as String? ?? '',
    );
    _insuranceAgencyController = TextEditingController(text: official.agency);
    _insuranceValidFromController = TextEditingController(
      text:
          official.insuranceValidFrom?.toIso8601String().split('T').first ?? '',
    );
    _insuranceValidToController = TextEditingController(
      text: official.insuranceValidTo?.toIso8601String().split('T').first ?? '',
    );
    _apparentDamageController = TextEditingController(
      text: official.apparentDamage,
    );
    _observationsController = TextEditingController(
      text: official.observations,
    );
    _circumstances = Set.of(official.circumstanceIds);
    _initialImpact = official.initialImpact;
  }

  @override
  void dispose() {
    _driverFullNameController.dispose();
    _driverFirstNameController.dispose();
    _driverLastNameController.dispose();
    _driverAddressController.dispose();
    _driverLicenseNumberController.dispose();
    _driverLicenseIssueDateController.dispose();
    _driverNationalIdController.dispose();
    _driverPhoneNumberController.dispose();
    _vehiclePlateNumberController.dispose();
    _vehicleBrandController.dispose();
    _vehicleModelController.dispose();
    _vehicleVinController.dispose();
    _vehicleComingFromController.dispose();
    _vehicleGoingToController.dispose();
    _insuranceNumberController.dispose();
    _insuranceCompanyNameController.dispose();
    _insurancePolicyHolderNameController.dispose();
    _insurancePolicyTypeController.dispose();
    _insuranceAgencyController.dispose();
    _insuranceValidFromController.dispose();
    _insuranceValidToController.dispose();
    _insuredFirstNameController.dispose();
    _insuredLastNameController.dispose();
    _insuredAddressController.dispose();
    _insuredPhoneController.dispose();
    _insuredProfessionController.dispose();
    _apparentDamageController.dispose();
    _observationsController.dispose();
    super.dispose();
  }

  Future<void> _openSignature() async {
    if (_isSaving) return;
    final userId = ref.read(appSessionProvider).currentUser.id;
    final notifier = ref.read(appSessionProvider.notifier);
    final constat = notifier.getConstatById(widget.constatId);
    if (userId.isEmpty ||
        constat?.approvalRequestedToUid != userId ||
        (widget.ownerUid != null && constat?.userId != widget.ownerUid)) {
      return;
    }

    FocusScope.of(context).unfocus();
    final result = await Navigator.of(context).push<List<FormPoint>>(
      MaterialPageRoute(
        builder: (_) => SignatureCaptureScreen(initialPoints: _signature),
      ),
    );
    if (!mounted || result == null) return;
    final current = ref
        .read(appSessionProvider.notifier)
        .getConstatById(widget.constatId);
    if (ref.read(appSessionProvider).currentUser.id != userId ||
        current?.userId != constat?.userId ||
        current?.approvalRequestedToUid != userId) {
      return;
    }
    setState(() => _signature = result);
  }

  Future<void> _saveAndReturn() async {
    if (!_formKey.currentState!.validate() || _isSaving) return;
    if (_signature.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Votre signature est requise.')),
      );
      return;
    }

    if (_initialImpact == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Le point de choc initial B est requis.')),
      );
      return;
    }

    final validFrom = DateTime.tryParse(
      _insuranceValidFromController.text.trim(),
    );
    final validTo = DateTime.tryParse(_insuranceValidToController.text.trim());
    if (validFrom != null && validTo != null && validFrom.isAfter(validTo)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Les dates de validité sont inversées.')),
      );
      return;
    }

    final fullName = _driverFullNameController.text.trim().isNotEmpty
        ? _driverFullNameController.text.trim()
        : '${_driverFirstNameController.text.trim()} ${_driverLastNameController.text.trim()}'
              .trim();
    final officialParty = OfficialPartyForm(
      driverFirstName: _driverFirstNameController.text.trim(),
      driverLastName: _driverLastNameController.text.trim(),
      driverFullName: fullName,
      driverAddress: _driverAddressController.text.trim(),
      licenseNumber: _driverLicenseNumberController.text.trim(),
      licenseIssueDate: DateTime.tryParse(
        _driverLicenseIssueDateController.text.trim(),
      ),
      insuredFirstName: _insuredFirstNameController.text.trim(),
      insuredLastName: _insuredLastNameController.text.trim(),
      insuredAddress: _insuredAddressController.text.trim(),
      insuredPhoneNumber: _insuredPhoneController.text.trim(),
      insuredProfession: _insuredProfessionController.text.trim(),
      plateNumber: _vehiclePlateNumberController.text.trim(),
      brand: _vehicleBrandController.text.trim(),
      vehicleTypeOrModel: _vehicleModelController.text.trim(),
      comingFrom: _vehicleComingFromController.text.trim(),
      goingTo: _vehicleGoingToController.text.trim(),
      companyName: _insuranceCompanyNameController.text.trim(),
      insuranceNumber: _insuranceNumberController.text.trim(),
      agency: _insuranceAgencyController.text.trim(),
      insuranceValidFrom: validFrom,
      insuranceValidTo: validTo,
      circumstanceIds: List.unmodifiable(_circumstances),
      initialImpact: _initialImpact,
      apparentDamage: _apparentDamageController.text.trim(),
      observations: _observationsController.text.trim(),
      signature: List.unmodifiable(_signature),
    );

    final notifier = ref.read(appSessionProvider.notifier);
    setState(() => _isSaving = true);

    try {
      final saved = await savePartyBInfoSequentially(
        saveDriver: () => notifier.savePartyBDriverInfo(
          constatId: widget.constatId,
          fullName: fullName,
          licenseNumber: _driverLicenseNumberController.text.trim(),
          nationalId: _driverNationalIdController.text.trim(),
          phoneNumber: _insuredPhoneController.text.trim(),
          signature: _signature,
          officialParty: officialParty,
        ),
        saveVehicle: () => notifier.savePartyBVehicleInfo(
          constatId: widget.constatId,
          plateNumber: _vehiclePlateNumberController.text.trim(),
          brand: _vehicleBrandController.text.trim(),
          model: _vehicleModelController.text.trim(),
          vin: _vehicleVinController.text.trim(),
        ),
        saveInsurance: () => notifier.savePartyBInsuranceInfo(
          constatId: widget.constatId,
          insuranceNumber: _insuranceNumberController.text.trim(),
          companyName: _insuranceCompanyNameController.text.trim(),
          policyHolderName: _insurancePolicyHolderNameController.text.trim(),
          policyType: _insurancePolicyTypeController.text.trim(),
        ),
      );

      if (!mounted) return;
      if (!saved) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Impossible d’enregistrer vos informations. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vos informations ont été enregistrées.'),
          backgroundColor: Colors.green,
        ),
      );
      context.pop();
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // Permis OCR methods
  Future<void> _choosePermisImageSource() async {
    FocusScope.of(context).unfocus();

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      sheetAnimationStyle: AppMotion.overlay(context),
      builder: (context) =>
          const _ImageSourceSheet(title: 'Numériser le permis'),
    );

    if (!mounted || source == null) return;
    await _scanPermis(source);
  }

  Future<void> _scanPermis(ImageSource source) async {
    if (_isScanningPermis) return;

    setState(() {
      _isScanningPermis = true;
    });

    try {
      final pickedFile = await _imagePicker.pickImage(context, source: source);
      if (!mounted) return;

      if (pickedFile == null) {
        setState(() {
          _isScanningPermis = false;
        });
        return;
      }

      final image = File(pickedFile.path);
      final accepted = await confirmConfiguredDocumentVision(
        context,
        image: image,
      );
      if (!mounted) return;
      if (!accepted) {
        setState(() => _isScanningPermis = false);
        return;
      }

      final driverData = await ref
          .read(ocrServiceProvider)
          .readDriverLicense(image);
      if (driverData.displayName == null &&
          driverData.licenseNumber == null &&
          driverData.nationalId == null) {
        throw const FormatException('Aucune donnée de permis reconnue.');
      }
      if (!mounted) return;

      _applyDriverLicenseData(driverData);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Permis lu sur cet appareil. Vérifiez les champs préremplis.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible de lire le permis. Réessayez.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isScanningPermis = false;
        });
      }
    }
  }

  void _applyDriverLicenseData(DriverLicenseData data) {
    _fillController(_driverFullNameController, data.displayName);
    _fillController(_driverLicenseNumberController, data.licenseNumber);
    _fillController(_driverNationalIdController, data.nationalId);
  }

  // Carte Grise OCR methods
  Future<void> _chooseCarteGriseImageSource() async {
    FocusScope.of(context).unfocus();

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      sheetAnimationStyle: AppMotion.overlay(context),
      builder: (context) =>
          const _ImageSourceSheet(title: 'Numériser la carte grise'),
    );

    if (!mounted || source == null) return;
    await _scanCarteGrise(source);
  }

  Future<void> _scanCarteGrise(ImageSource source) async {
    if (_isScanningCarteGrise) return;

    setState(() {
      _isScanningCarteGrise = true;
    });

    try {
      final pickedFile = await _imagePicker.pickImage(context, source: source);
      if (!mounted) return;

      if (pickedFile == null) {
        setState(() {
          _isScanningCarteGrise = false;
        });
        return;
      }

      final image = File(pickedFile.path);
      final accepted = await confirmConfiguredDocumentVision(
        context,
        image: image,
      );
      if (!mounted) return;
      if (!accepted) {
        setState(() => _isScanningCarteGrise = false);
        return;
      }

      final vehicleData = await ref
          .read(ocrServiceProvider)
          .readVehicleRegistration(image);
      if (vehicleData.plateNumber == null &&
          vehicleData.brand == null &&
          vehicleData.model == null &&
          vehicleData.vin == null) {
        throw const FormatException('Aucune donnée de carte grise reconnue.');
      }
      if (!mounted) return;

      _applyVehicleDocumentData(vehicleData);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Carte grise lue sur cet appareil. Vérifiez les champs préremplis.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible de lire la carte grise. Réessayez.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isScanningCarteGrise = false;
        });
      }
    }
  }

  void _applyVehicleDocumentData(VehicleDocumentData data) {
    _fillController(_vehiclePlateNumberController, data.plateNumber);
    _fillController(_vehicleBrandController, data.brand);
    _fillController(_vehicleModelController, data.model);
    _fillController(_vehicleVinController, data.vin);
  }

  // Assurance OCR methods
  Future<void> _chooseAssuranceImageSource() async {
    FocusScope.of(context).unfocus();

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      sheetAnimationStyle: AppMotion.overlay(context),
      builder: (context) =>
          const _ImageSourceSheet(title: 'Numériser l’attestation'),
    );

    if (!mounted || source == null) return;
    await _scanAssurance(source);
  }

  Future<void> _scanAssurance(ImageSource source) async {
    if (_isScanningAssurance) return;

    setState(() {
      _isScanningAssurance = true;
    });

    try {
      final pickedFile = await _imagePicker.pickImage(context, source: source);
      if (!mounted) return;

      if (pickedFile == null) {
        setState(() {
          _isScanningAssurance = false;
        });
        return;
      }

      final image = File(pickedFile.path);
      final accepted = await confirmConfiguredDocumentVision(
        context,
        image: image,
      );
      if (!mounted) return;
      if (!accepted) {
        setState(() => _isScanningAssurance = false);
        return;
      }

      final response = await ref.read(ocrServiceProvider).readInsurance(image);
      if (!mounted) return;

      if (response.success && response.fields != null) {
        _applyInsuranceOcrFields(response.fields!);

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Attestation lue sur cet appareil. Vérifiez les champs préremplis.',
            ),
          ),
        );
      } else {
        // Backend returned an error or no fields — form stays editable.
        final msg =
            response.error ?? 'Impossible de lire les données d’assurance.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible de lire l’attestation. Réessayez.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isScanningAssurance = false;
        });
      }
    }
  }

  void _applyInsuranceOcrFields(InsuranceOcrFields fields) {
    _fillController(
      _insuranceNumberController,
      fields.contractNumber ?? fields.insuranceNumber,
    );
    _fillController(_insuranceCompanyNameController, fields.companyName);
    _fillController(
      _insurancePolicyHolderNameController,
      fields.insuredFullName,
    );
    _fillController(_insurancePolicyTypeController, fields.contractType);
    _fillController(_insuranceAgencyController, fields.agency);
    _fillController(_insuranceValidFromController, fields.startDate);
    _fillController(_insuranceValidToController, fields.endDate);
  }

  bool _fillController(TextEditingController controller, String? value) {
    final trimmedValue = value?.trim();
    if (trimmedValue == null || trimmedValue.isEmpty) return false;

    controller.value = TextEditingValue(
      text: trimmedValue,
      selection: TextSelection.collapsed(offset: trimmedValue.length),
    );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      title: 'Compléter vos informations',
      subtitle: 'Informations de la partie B',
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AxioraPageHeader(
              title: 'Compléter vos informations',
              icon: Icons.edit_document,
              subtitle:
                  'Renseignez le conducteur, le véhicule et l’assurance avant de confirmer le constat.',
            ),
            const SizedBox(height: AppSpacing.md),

            // Driver Information Section
            SectionCard(
              title: 'Informations du conducteur',
              subtitle: 'Identité et permis',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppButton(
                    label: _isScanningPermis
                        ? 'Lecture du permis…'
                        : 'Numériser le permis',
                    icon: Icons.document_scanner_outlined,
                    variant: AppButtonVariant.secondary,
                    onPressed: _isScanningPermis
                        ? null
                        : _choosePermisImageSource,
                  ),
                  if (_isScanningPermis) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Nom complet enregistré',
                    controller: _driverFullNameController,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: AppTextInput(
                          label: 'Prénom',
                          controller: _driverFirstNameController,
                          validator: (value) =>
                              Validators.requiredField(value, label: 'Prénom'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppTextInput(
                          label: 'Nom',
                          controller: _driverLastNameController,
                          validator: (value) =>
                              Validators.requiredField(value, label: 'Nom'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Adresse du conducteur',
                    controller: _driverAddressController,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Adresse du conducteur',
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Numéro de permis',
                    controller: _driverLicenseNumberController,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Numéro de permis',
                    ),
                  ),
                  const SizedBox(height: 16),
                  _DateTextField(
                    label: 'Date de délivrance du permis',
                    controller: _driverLicenseIssueDateController,
                    requiredField: true,
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'CIN / Carte nationale',
                    controller: _driverNationalIdController,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Informations de l’assuré',
              subtitle: 'Identité du titulaire de l’assurance',
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: AppTextInput(
                          label: 'Prénom',
                          controller: _insuredFirstNameController,
                          validator: (value) => Validators.requiredField(
                            value,
                            label: 'Prénom de l’assuré',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppTextInput(
                          label: 'Nom',
                          controller: _insuredLastNameController,
                          validator: (value) => Validators.requiredField(
                            value,
                            label: 'Nom de l’assuré',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Téléphone de l’assuré',
                    controller: _insuredPhoneController,
                    keyboardType: TextInputType.phone,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Téléphone de l’assuré',
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Profession (facultative)',
                    controller: _insuredProfessionController,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Vehicle Information Section
            SectionCard(
              title: 'Informations du véhicule',
              subtitle: 'Identification du véhicule',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppButton(
                    label: _isScanningCarteGrise
                        ? 'Lecture de la carte grise…'
                        : 'Numériser la carte grise',
                    icon: Icons.document_scanner_outlined,
                    variant: AppButtonVariant.secondary,
                    onPressed: _isScanningCarteGrise
                        ? null
                        : _chooseCarteGriseImageSource,
                  ),
                  if (_isScanningCarteGrise) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Immatriculation',
                    controller: _vehiclePlateNumberController,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Immatriculation',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: AppTextInput(
                          label: 'Marque',
                          controller: _vehicleBrandController,
                          validator: (value) =>
                              Validators.requiredField(value, label: 'Marque'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppTextInput(
                          label: 'Modèle',
                          controller: _vehicleModelController,
                          validator: (value) =>
                              Validators.requiredField(value, label: 'Modèle'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'VIN',
                    controller: _vehicleVinController,
                    hint: 'Champ facultatif du justificatif',
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: AppTextInput(
                          label: 'Provenance',
                          controller: _vehicleComingFromController,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppTextInput(
                          label: 'Destination',
                          controller: _vehicleGoingToController,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Insurance Information Section
            SectionCard(
              title: 'Informations d’assurance',
              subtitle: 'Contrat et dates de validité',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppButton(
                    label: _isScanningAssurance
                        ? 'Lecture de l’attestation…'
                        : 'Numériser l’attestation',
                    icon: Icons.document_scanner_outlined,
                    variant: AppButtonVariant.secondary,
                    onPressed: _isScanningAssurance
                        ? null
                        : _chooseAssuranceImageSource,
                  ),
                  if (_isScanningAssurance) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Numéro de contrat',
                    controller: _insuranceNumberController,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Numéro de contrat',
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Compagnie d’assurance',
                    controller: _insuranceCompanyNameController,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Compagnie d’assurance',
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Nom du titulaire',
                    controller: _insurancePolicyHolderNameController,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Nom du titulaire',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _DateTextField(
                          label: 'Valide du',
                          controller: _insuranceValidFromController,
                          requiredField: true,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _DateTextField(
                          label: 'Valide au',
                          controller: _insuranceValidToController,
                          requiredField: true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Circonstances du véhicule B',
              subtitle: '${_circumstances.length} sélectionnée(s)',
              child: Column(
                children: [
                  for (final id in officialCircumstanceIds)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _circumstances.contains(id),
                      title: Text(
                        '${officialCircumstanceIds.indexOf(id) + 1}. ${officialCircumstanceLabels[id]}',
                      ),
                      onChanged: (checked) => setState(() {
                        if (checked ?? false) {
                          _circumstances.add(id);
                        } else {
                          _circumstances.remove(id);
                        }
                      }),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Choc et dégâts du véhicule B',
              child: Column(
                children: [
                  _PartyBImpactSelector(
                    value: _initialImpact,
                    onChanged: (value) =>
                        setState(() => _initialImpact = value),
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Dégâts apparents',
                    controller: _apparentDamageController,
                    maxLines: 3,
                  ),
                  const SizedBox(height: 16),
                  AppTextInput(
                    label: 'Observations',
                    controller: _observationsController,
                    maxLines: 3,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Signature du conducteur / véhicule B',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_signature.isNotEmpty) ...[
                    SignaturePreview(points: _signature),
                    const SizedBox(height: 12),
                  ],
                  AppButton(
                    label: _signature.isEmpty
                        ? 'Ajouter ma signature'
                        : 'Modifier ma signature',
                    icon: Icons.draw_outlined,
                    variant: AppButtonVariant.secondary,
                    onPressed: _isSaving ? null : _openSignature,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Actions
            SectionCard(
              title: 'Actions',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppButton(
                    label: _isSaving
                        ? 'Enregistrement…'
                        : 'Enregistrer et revenir',
                    icon: Icons.check,
                    onPressed: _isSaving ? null : _saveAndReturn,
                  ),
                  const SizedBox(height: 12),
                  AppButton(
                    label: 'Annuler',
                    icon: Icons.close,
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

class _DateTextField extends StatelessWidget {
  const _DateTextField({
    required this.label,
    required this.controller,
    this.requiredField = false,
  });

  final String label;
  final TextEditingController controller;
  final bool requiredField;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    decoration: InputDecoration(
      labelText: '$label (YYYY-MM-DD)',
      border: const OutlineInputBorder(),
    ),
    validator: (value) {
      final text = value?.trim() ?? '';
      if (text.isEmpty) return requiredField ? 'Champ requis · $label' : null;
      return DateTime.tryParse(text) == null ? 'Date invalide' : null;
    },
  );
}

class _PartyBImpactSelector extends StatelessWidget {
  const _PartyBImpactSelector({required this.value, required this.onChanged});

  final FormPoint? value;
  final ValueChanged<FormPoint> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Point de choc initial. Touchez la silhouette du véhicule.'),
      const SizedBox(height: 8),
      AspectRatio(
        aspectRatio: 2.8,
        child: LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            onTapDown: (details) => onChanged(
              FormPoint(
                x: details.localPosition.dx / constraints.maxWidth,
                y: details.localPosition.dy / constraints.maxHeight,
              ),
            ),
            child: CustomPaint(painter: _PartyBVehiclePainter(value)),
          ),
        ),
      ),
    ],
  );
}

class _PartyBVehiclePainter extends CustomPainter {
  const _PartyBVehiclePainter(this.value);

  final FormPoint? value;

  @override
  void paint(Canvas canvas, Size size) {
    const color = Color(0xFF2E7D32);
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        size.width * .12,
        size.height * .18,
        size.width * .76,
        size.height * .64,
      ),
      const Radius.circular(24),
    );
    canvas.drawRRect(body, Paint()..color = color.withValues(alpha: .12));
    canvas.drawRRect(
      body,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final point = value;
    if (point != null) {
      canvas.drawCircle(
        Offset(point.x * size.width, point.y * size.height),
        8,
        Paint()..color = Colors.red,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PartyBVehiclePainter oldDelegate) =>
      oldDelegate.value != value;
}

class _ImageSourceSheet extends StatelessWidget {
  const _ImageSourceSheet({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.of(context).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choisir dans la galerie'),
              onTap: () => Navigator.of(context).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
  }
}
