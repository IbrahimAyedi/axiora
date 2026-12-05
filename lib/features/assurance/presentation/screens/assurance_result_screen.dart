import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/models/document_scan.dart';
import '../../../../core/models/insurance_scan_origin.dart';
import '../../../../core/widgets/document_field_origin.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/document_ai_service.dart';
import '../../../../core/services/insurance_confirmation_mapper.dart';
import '../../../../core/services/insurance_ocr_adapter.dart';
import '../../../../core/services/insurance_vehicle_comparison.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

const _importantReviewKeys = <String>{
  'contractNumber',
  'companyName',
  'insuredFullName',
  'startDate',
  'endDate',
};

const _visibleInsuranceFieldKeys = <String>{
  'contractNumber',
  'companyName',
  'insuredFullName',
  'startDate',
  'endDate',
};
bool insuranceFieldNeedsReview(
  String key,
  String value,
  Map<String, double> fieldConfidence,
) =>
    (_importantReviewKeys.contains(key) && value.trim().isEmpty) ||
    (fieldConfidence.containsKey(key) && fieldConfidence[key]! < 0.70);

const _vinMismatchMessage = 'Incohérence entre la carte grise et l’assurance';

class AssuranceResultScreen extends ConsumerStatefulWidget {
  const AssuranceResultScreen({super.key, this.origin, this.existingFields});

  final String? origin;
  final Map<String, String>? existingFields;

  @override
  ConsumerState<AssuranceResultScreen> createState() =>
      _AssuranceResultScreenState();
}

class _AssuranceResultScreenState extends ConsumerState<AssuranceResultScreen> {
  static const _vinKey = 'vehicleSerialNumber';
  static const _vehicleFieldKeys = {
    InsuranceVehicleField.vin: _vinKey,
    InsuranceVehicleField.plate: 'vehicleRegistration',
    InsuranceVehicleField.make: 'vehicleMake',
    InsuranceVehicleField.type: 'vehicleModelOrType',
  };
  static const _fieldKeys = <String>[
    'contractNumber',
    'attestationNumber',
    'companyName',
    'companyCode',
    'insuredFullName',
    'insuredAddress',
    'contractType',
    'usage',
    'startDate',
    'endDate',
    'vehicleMake',
    'vehicleModelOrType',
    _vinKey,
    'vehicleRegistration',
    'fiscalPower',
    'engineCapacity',
    'intermediaryNumber',
    'classNumber',
    'issueDate',
    'issueTime',
    'issuePlace',
    'agency',
    'remarks',
    'assistanceName',
    'assistancePhone',
    'assistanceWhatsapp',
  ];

  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _controllers = {};
  final _imageValues = <String, String>{};
  final _initialValues = <String, String>{};
  final _retained = <String>{};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final session = ref.read(appSessionProvider);
    final scan = session.activeScan;
    final data = _isCurrentCompletedInsuranceScan(scan)
        ? scan!.extractedData
        : null;
    final existing = switch (InsuranceScanOrigin.fromRouteExtra(
      widget.origin,
    )) {
      InsuranceScanOrigin.profile => session.mainInsuranceProfile?.toJson(),
      InsuranceScanOrigin.constatPartyA =>
        session.activeConstat?.partyAInsuranceSnapshot ??
            session.activeConstat?.insuranceSnapshot,
      InsuranceScanOrigin.constatPartyB =>
        session.activeConstat?.partyBTargetInsuranceSnapshot ??
            session.activeConstat?.partyBInsuranceSnapshot,
      _ => null,
    };
    for (final key in _fieldKeys) {
      final fromImage = key == 'insuredAddress'
          ? ''
          : InsuranceOcrAdapter.uiText(data?[key]);
      final saved = existing?[key];
      final retained = _vehicleFieldKeys.containsValue(key)
          ? ''
          : InsuranceOcrAdapter.uiText(
              widget.existingFields?[key] ??
                  (_visibleInsuranceFieldKeys.contains(key) ||
                          key == 'insuredAddress'
                      ? saved
                      : null),
            );
      _imageValues[key] = fromImage;
      final useExisting = fromImage.isEmpty && retained.isNotEmpty;
      if (useExisting) _retained.add(key);
      _initialValues[key] = useExisting ? retained : fromImage;
      _controllers[key] = TextEditingController(text: _initialValues[key]);
    }
    InsuranceOcrAdapter.traceLocalPresence('form', {
      for (final entry in _controllers.entries) entry.key: entry.value.text,
    });
    final comparison = _compareVehicle(session);
    InsuranceOcrAdapter.traceLocalComparison(comparison);
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  bool _isCurrentCompletedInsuranceScan(DocumentScan? scan) {
    return scan?.scanType == DocumentScanType.insurance &&
        scan?.status == DocumentScanStatus.completed;
  }

  Map<String, String> get _reviewedFields => {
    for (final entry in _controllers.entries) entry.key: entry.value.text,
    _vinKey: normalizeInsuranceVin(_controllers[_vinKey]!.text) ?? '',
  };

  InsuranceVehicleComparison _compareVehicle(AppSessionState session) {
    final draft = session.activeConstat;
    final (snapshot, official) = switch (InsuranceScanOrigin.fromRouteExtra(
      widget.origin,
    )) {
      InsuranceScanOrigin.constatPartyA => (
        draft?.vehicleSnapshot,
        draft?.officialForm.partyA,
      ),
      InsuranceScanOrigin.constatPartyB => (
        draft?.partyBVehicleSnapshot,
        draft?.officialForm.partyB,
      ),
      _ => (null, null),
    };
    return InsuranceVehicleComparison(
      insurance: {
        for (final entry in _vehicleFieldKeys.entries)
          entry.key: _controllers[entry.value]!.text,
      },
      registration: {
        InsuranceVehicleField.vin: InsuranceOcrAdapter.normalized(
          snapshot?['vin'],
        ),
        InsuranceVehicleField.plate:
            InsuranceOcrAdapter.normalized(snapshot?['plateNumber']) ??
            official?.plateNumber,
        InsuranceVehicleField.make:
            InsuranceOcrAdapter.normalized(snapshot?['brand']) ??
            official?.brand,
        InsuranceVehicleField.type: official?.vehicleTypeOrModel,
      },
    );
  }

  Future<void> _confirm() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    final notifier = ref.read(appSessionProvider.notifier);
    final session = ref.read(appSessionProvider);
    final scan = session.activeScan;
    if (!_isCurrentCompletedInsuranceScan(scan)) {
      _showError('Le résultat OCR actuel n’est plus disponible.');
      return;
    }

    final origin = InsuranceScanOrigin.fromRouteExtra(widget.origin);
    if (origin == null) {
      _showError('Destination de confirmation d’assurance invalide.');
      return;
    }

    final comparison = _compareVehicle(session);
    if (comparison.hasConflict) {
      final verified = await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlay(context),
        builder: (context) => AlertDialog(
          title: const Text(_vinMismatchMessage),
          content: Text(
            'Vérifiez les champs signalés sur les deux documents.\n\n${[for (final entry in comparison.fields.entries)
              if (entry.value == InsuranceFieldAgreement.different) entry.key.label].join(', ')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Revenir vérifier'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirmer après vérification'),
            ),
          ],
        ),
      );
      if (!mounted || verified != true) return;
    }

    final now = DateTime.now();
    final userId = session.currentUser.id;
    final existing = origin == InsuranceScanOrigin.profile
        ? session.mainInsuranceProfile
        : null;
    InsuranceOcrAdapter.traceLocalPresence('reviewed', _reviewedFields);
    final confirmed = InsuranceConfirmationMapper.fromReviewedFields(
      fields: _reviewedFields,
      id:
          existing?.id ??
          'insurance_${origin.name}_${session.activeConstat?.id ?? userId}',
      userId: userId,
      now: now,
      existing: existing,
      documentScanId: scan!.id,
    );

    setState(() => _saving = true);
    try {
      switch (origin) {
        case InsuranceScanOrigin.profile:
          await notifier.saveConfirmedInsuranceProfile(confirmed);
          notifier.clearTemporaryInsuranceScan();
          if (!mounted) return;
          context.go(RouteNames.insuranceProfilePath);
        case InsuranceScanOrigin.constatPartyA:
          await notifier.saveConfirmedConstatPartyAInsurance(confirmed);
          notifier.clearTemporaryInsuranceScan();
          if (!mounted) return;
          context.pop(confirmed);
        case InsuranceScanOrigin.constatPartyB:
          await notifier.saveConfirmedConstatPartyBInsurance(confirmed);
          notifier.clearTemporaryInsuranceScan();
          if (!mounted) return;
          context.pop(confirmed);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        _showError('Impossible d’enregistrer les informations d’assurance.');
      }
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red),
    );
  }

  Widget _input(
    String key,
    String label, {
    String? hint,
    int maxLines = 1,
    TextInputType? keyboardType,
    bool required = false,
    String? Function(String?)? validator,
    Map<String, double> fieldConfidence = const {},
    Set<String> uncertain = const {},
  }) {
    final lowConfidence = insuranceFieldNeedsReview(
      key,
      _controllers[key]?.text ?? '',
      fieldConfidence,
    );
    final input = AppTextInput(
      label: label,
      hint: hint,
      controller: _controllers[key],
      maxLines: maxLines,
      keyboardType: keyboardType,
      validator: required
          ? (value) => value == null || value.trim().isEmpty
                ? 'Ce champ est obligatoire'
                : null
          : validator,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lowConfidence) InsuranceLowConfidenceField(child: input) else input,
        DocumentFieldOrigin(
          extracted: _imageValues[key],
          controller: _controllers[key]!,
          initialValue: _initialValues[key]!,
          retained: _retained.contains(key),
          uncertain:
              uncertain.contains(key) || (fieldConfidence[key] ?? 1) < 0.70,
        ),
      ],
    );
  }

  Widget _spaced(List<Widget> children) {
    return Column(
      children: [
        for (var index = 0; index < children.length; index++) ...[
          children[index],
          if (index != children.length - 1) const SizedBox(height: 12),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(appSessionProvider);
    final scan = session.activeScan;
    final isCurrent = _isCurrentCompletedInsuranceScan(scan);
    final warnings = isCurrent ? scan!.ocrWarnings : const <String>[];
    final fieldConfidence = isCurrent
        ? scan!.fieldConfidence
        : const <String, double>{};
    final uncertain = {
      for (final warning in warnings)
        if (warning.startsWith('invalid_date:') ||
            warning.startsWith('missing_required:') ||
            warning.startsWith('unverified_identifier:'))
          warning.split(':').last
        else if (warning == 'insurer_confused_with_intermediary')
          'companyName',
    };

    final reviewWarnings = warnings.where((warning) {
      if (!warning.startsWith('missing_required:')) {
        return true;
      }

      final key = warning.split(':').last;

      final optionalField =
          (_fieldKeys.contains(key) && !_importantReviewKeys.contains(key)) ||
          const {'vin', 'plateNumber', 'brand', 'vehicleType'}.contains(key);

      return !optionalField;
    }).toList();

    final initialComparison = _compareVehicle(session);

    final vehicleReviewFields = <InsuranceVehicleField>{
      for (final entry in initialComparison.fields.entries)
        if (entry.value == InsuranceFieldAgreement.different) entry.key,
      if (_controllers[_vinKey]!.text.trim().isNotEmpty &&
          normalizeInsuranceVin(_controllers[_vinKey]!.text) == null)
        InsuranceVehicleField.vin,
    };

    return AppPageScaffold(
      title: 'Vérification assurance',
      subtitle: localVisionPilotEnabled
          ? 'Vision locale. Comparez les valeurs proposées avec votre document avant de confirmer.'
          : 'Relisez et corrigez les informations avant confirmation',
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (reviewWarnings.isNotEmpty) ...[
              const SizedBox(height: 12),
              const InsuranceOcrWarningBanner(),
            ],
            const SizedBox(height: 16),
            SectionCard(
              title: 'Informations principales',
              child: _spaced([
                _input(
                  'contractNumber',
                  'Numéro de contrat',
                  required: true,
                  fieldConfidence: fieldConfidence,
                  uncertain: uncertain,
                ),
                _input(
                  'companyName',
                  'Compagnie d’assurance',
                  required: true,
                  fieldConfidence: fieldConfidence,
                  uncertain: uncertain,
                ),
                _input(
                  'insuredFullName',
                  'Nom complet de l’assuré',
                  required: true,
                  fieldConfidence: fieldConfidence,
                  uncertain: uncertain,
                ),
                _input(
                  'startDate',
                  'Début de validité',
                  hint: 'JJ/MM/AAAA',
                  required: true,
                  fieldConfidence: fieldConfidence,
                  uncertain: uncertain,
                ),
                _input(
                  'endDate',
                  'Fin de validité',
                  hint: 'JJ/MM/AAAA',
                  required: true,
                  fieldConfidence: fieldConfidence,
                  uncertain: uncertain,
                ),
              ]),
            ),
            if (vehicleReviewFields.isNotEmpty ||
                initialComparison.hasConflict) ...[
              const SizedBox(height: 16),
              SectionCard(
                title: 'Comparaison avec la carte grise',
                child: _spaced([
                  for (final entry in _vehicleFieldKeys.entries)
                    if (vehicleReviewFields.contains(entry.key))
                      _input(
                        entry.value,
                        '${entry.key.label} de l’assurance',
                        validator: entry.key == InsuranceVehicleField.vin
                            ? (value) =>
                                  value != null &&
                                      value.trim().isNotEmpty &&
                                      normalizeInsuranceVin(value) == null
                                  ? 'Saisissez un VIN valide de 17 caractères'
                                  : null
                            : null,
                        fieldConfidence: fieldConfidence,
                      ),
                  AnimatedBuilder(
                    animation: Listenable.merge([
                      for (final key in _vehicleFieldKeys.values)
                        _controllers[key]!,
                    ]),
                    builder: (context, _) {
                      final comparison = _compareVehicle(session);
                      final method = comparison.method;
                      final message = comparison.hasConflict
                          ? '$_vinMismatchMessage. Vérifiez les deux documents.'
                          : switch (method) {
                              InsuranceVehicleField.vin =>
                                'Concordance par VIN',
                              InsuranceVehicleField.plate =>
                                'Concordance par immatriculation',
                              _ => 'Vérification automatique impossible',
                            };
                      return Semantics(
                        liveRegion: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              message,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: comparison.hasConflict
                                    ? Theme.of(context).colorScheme.error
                                    : null,
                              ),
                            ),
                            if (comparison.hasConflict && method != null)
                              Text('Méthode de comparaison : ${method.label}'),
                            const SizedBox(height: 8),
                            for (final entry in comparison.fields.entries)
                              if (entry.value ==
                                  InsuranceFieldAgreement.different)
                                Text('${entry.key.label} - incoherence'),
                            const SizedBox(height: 8),
                            const Text(
                              'Ce contrôle compare les deux documents. L’authenticité du contrat reste à vérifier auprès de l’assureur.',
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ]),
              ),
            ] else ...[
              const SizedBox(height: 12),
              const Text('Contrat non vérifié auprès de l’assureur.'),
            ],
            const SizedBox(height: 20),
            AppButton(
              label: _saving ? 'Enregistrement…' : 'Confirmer les informations',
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

class InsuranceOcrWarningBanner extends StatelessWidget {
  const InsuranceOcrWarningBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        border: Border.all(color: Colors.orange.shade300),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.orange.shade800),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Certaines informations nécessitent une vérification.'),
          ),
        ],
      ),
    );
  }
}

class InsuranceLowConfidenceField extends StatelessWidget {
  const InsuranceLowConfidenceField({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.orange.shade400),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          child,
          const SizedBox(height: 4),
          Text(
            'À vérifier',
            style: TextStyle(
              color: Colors.orange.shade800,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class InsuranceOcrConfidenceBanner extends StatelessWidget {
  const InsuranceOcrConfidenceBanner({
    super.key,
    required this.confidence,
    this.needsFieldReview = false,
  });

  final double confidence;
  final bool needsFieldReview;

  @override
  Widget build(BuildContext context) {
    final label = confidence >= 0.70
        ? 'bonne'
        : confidence >= 0.40
        ? 'moyenne'
        : 'faible';
    final color = needsFieldReview
        ? Colors.orange
        : confidence >= 0.70
        ? Colors.green
        : confidence >= 0.40
        ? Colors.orange
        : Theme.of(context).colorScheme.error;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.fact_check_outlined, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              needsFieldReview
                  ? 'Vérification requise — contrôlez les champs signalés.'
                  : 'Confiance OCR $label — vérifiez toujours les valeurs.',
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
