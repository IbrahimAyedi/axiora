import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/models/document_scan.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/document_ai_service.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/utils/vehicle_registration_date.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/document_field_origin.dart';

// screen mte3 OCR result preview lel carte grise
// ywarri data eli t9rat mel OCR, ywarri confidence level,
// w y5alli user ysalla7ha wala yretake photo 9bal autofill
class CarteGriseResultScreen extends ConsumerStatefulWidget {
  const CarteGriseResultScreen({super.key, this.existingFields});

  final Map<String, String>? existingFields;

  @override
  ConsumerState<CarteGriseResultScreen> createState() =>
      _CarteGriseResultScreenState();
}

class _CarteGriseResultScreenState
    extends ConsumerState<CarteGriseResultScreen> {
  final _formKey = GlobalKey<FormState>();

  final _plateController = TextEditingController();
  final _brandController = TextEditingController();
  final _manufacturerTypeController = TextEditingController();
  final _vinController = TextEditingController();
  final _modelController = TextEditingController();
  final _registrationDateController = TextEditingController();
  final _ownerNameController = TextEditingController();

  late final Map<String, ({String label, TextEditingController controller})>
  _fields = {
    'plateNumber': (label: 'Immatriculation', controller: _plateController),
    'brand': (label: 'Marque', controller: _brandController),
    'manufacturerType': (
      label: 'Type constructeur',
      controller: _manufacturerTypeController,
    ),
    'vin': (label: 'VIN (Numéro de châssis)', controller: _vinController),
    'model': (label: 'Modèle commercial', controller: _modelController),
    'registrationDate': (
      label: 'Première mise en circulation',
      controller: _registrationDateController,
    ),
    if (LocalBackendConfig.enabled && widget.existingFields == null)
      'ownerName': (
        label: 'Nom du propriétaire',
        controller: _ownerNameController,
      ),
  };
  final _imageValues = <String, String>{};
  final _initialValues = <String, String>{};
  final _retained = <String>{};
  final _uncertain = <String>{};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final session = ref.read(appSessionProvider);
    final scan = session.activeScan;
    final data =
        scan?.scanType == DocumentScanType.carteGrise &&
            scan?.status == DocumentScanStatus.completed
        ? scan?.extractedData
        : null;
    if (data?['uncertainFields'] case final List fields) {
      _uncertain.addAll(fields.whereType<String>());
    }
    final profile = session.mainVehicleProfile;
    final Map<String, String?> existing =
        widget.existingFields ??
        {
          'plateNumber': profile?.plateNumber,
          'brand': profile?.brand,
          'vin': profile?.vin,
          'model': profile?.model,
          'registrationDate': civilDate(profile?.firstRegistrationDate),
          'ownerName': profile?.ownerName,
        };
    for (final entry in _fields.entries) {
      final key = entry.key;
      final read = (data?[key] as String? ?? '').trim();
      final previous = (existing[key] ?? '').trim();
      _imageValues[key] = read;
      if (read.isEmpty && previous.isNotEmpty) _retained.add(key);
      final initial = read.isNotEmpty ? read : previous;
      _initialValues[key] = initial;
      entry.value.controller.text = initial;
    }
  }

  @override
  void dispose() {
    _plateController.dispose();
    _brandController.dispose();
    _manufacturerTypeController.dispose();
    _vinController.dispose();
    _modelController.dispose();
    _registrationDateController.dispose();
    _ownerNameController.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final reviewed = {
      for (final entry in _fields.entries)
        entry.key: entry.value.controller.text.trim(),
    };
    if (widget.existingFields != null) {
      context.pop(reviewed);
      return;
    }

    setState(() => _saving = true);
    final session = ref.read(appSessionProvider.notifier);
    try {
      session.updateCarteGriseDraft(
        plateNumber: reviewed['plateNumber']!,
        brand: reviewed['brand']!,
        manufacturerType: reviewed['manufacturerType']!,
        vin: reviewed['vin']!,
        model: reviewed['model'],
        firstRegistrationDate: parseVehicleRegistrationDate(
          reviewed['registrationDate']!,
        ),
        ownerName: reviewed['ownerName'],
      );
      await session.saveConfirmedVehicleProfile();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enregistrement du véhicule impossible. Réessayez.'),
        ),
      );
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }

    if (!mounted) return;
    final openProfile =
        LocalBackendConfig.enabled &&
        LocalBackendConfig.isE2E &&
        ref.read(appSessionProvider).activeConstat?.status !=
            ConstatStatus.draft;
    context.push(
      openProfile ? RouteNames.vehicleProfilePath : RouteNames.vehicleInfoPath,
      extra: (manufacturerType: reviewed['manufacturerType']!),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      title: 'Vérifier la carte grise',
      subtitle: localVisionPilotEnabled
          ? 'Vision locale. Comparez les valeurs proposées avec la carte grise avant de confirmer.'
          : 'Vérifiez les champs avant de confirmer',
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in _fields.entries) ...[
              AppTextInput(
                label: entry.value.label,
                controller: entry.value.controller,
                readOnly: _saving,
                hint: entry.key == 'registrationDate' ? 'JJ/MM/AAAA' : null,
                validator: switch (entry.key) {
                  'registrationDate' =>
                    (value) =>
                        value != null &&
                            value.trim().isNotEmpty &&
                            parseVehicleRegistrationDate(value) == null
                        ? 'Date invalide (JJ/MM/AAAA)'
                        : null,
                  'model' || 'manufacturerType' || 'ownerName' => null,
                  _ when widget.existingFields != null => null,
                  _ => (value) => Validators.requiredField(
                    value,
                    label: entry.value.label,
                  ),
                },
              ),
              DocumentFieldOrigin(
                extracted: _imageValues[entry.key],
                controller: entry.value.controller,
                initialValue: _initialValues[entry.key]!,
                retained: _retained.contains(entry.key),
                uncertain: _uncertain.contains(entry.key),
              ),
              const SizedBox(height: 12),
            ],
            AppButton(
              label: _saving
                  ? 'Enregistrement du véhicule…'
                  : 'Confirmer et utiliser dans le formulaire Véhicule',
              icon: Icons.check_circle_outline,
              onPressed: _saving ? null : _confirm,
            ),
            const SizedBox(height: 12),
            AppButton(
              label: 'Reprendre la photo',
              variant: AppButtonVariant.secondary,
              icon: Icons.camera_alt_outlined,
              onPressed: _saving ? null : () => context.pop(),
            ),
          ],
        ),
      ),
    );
  }
}
