import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/models/document_scan.dart';
import '../../../../core/services/document_ai_service.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/utils/constat_field_validation.dart';
import '../../../../core/utils/ocr_date_parser.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/document_field_origin.dart';

class PermisResultScreen extends ConsumerStatefulWidget {
  const PermisResultScreen({super.key, this.existingDriverFields});

  factory PermisResultScreen.fromRouteExtra(Object? extra) {
    if (extra is! Map) return const PermisResultScreen();
    return PermisResultScreen(
      existingDriverFields: {
        for (final key in const [
          'fullName',
          'licenseNumber',
          'nationalId',
          'issueDate',
        ])
          if (extra[key] case final String value) key: value,
      },
    );
  }

  /// Unsaved values from the Conducteur screen, when the scan started there.
  final Map<String, String>? existingDriverFields;

  @override
  ConsumerState<PermisResultScreen> createState() => _PermisResultScreenState();
}

class _PermisResultScreenState extends ConsumerState<PermisResultScreen> {
  static const _labels = {
    'lastName': 'Nom',
    'firstName': 'Prénom',
    'licenseNumber': 'Numéro de permis',
    'nationalId': 'CIN',
    'dateOfBirth': 'Date de naissance',
    'birthPlace': 'Lieu de naissance',
    'issueDate': 'Date de délivrance',
    'expiryDate': 'Date d’expiration',
    'category': 'Catégories de permis',
  };
  static const _dates = {'dateOfBirth', 'issueDate', 'expiryDate'};
  static const _demo =
      bool.fromEnvironment('AXIORA_DEMO_MODE') ||
      (LocalBackendConfig.enabled && LocalBackendConfig.isE2E);

  final _formKey = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{};
  final _retained = <String>{};
  Map<String, dynamic>? _scanData;
  final _readValues = <String, String?>{};
  final _initialValues = <String, String>{};
  String? _unsplitName;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final session = ref.read(appSessionProvider);
    final activeScan = session.activeScan;
    final scan = activeScan?.scanType == DocumentScanType.driverLicense &&
            activeScan?.status == DocumentScanStatus.completed
        ? activeScan?.extractedData
        : null;
    _scanData = scan;
    String? scanned(String key) => switch (scan?[key]) {
      final String value => value,
      _ => null,
    };
    final snapshot = session.activeConstat?.driverSnapshot;
    final official = session.activeConstat?.officialForm.partyA;
    final profile = session.mainDriverProfile;
    final form = widget.existingDriverFields;

    String? firstValue(List<Object?> values) {
      for (final value in values) {
        if (value is DateTime) {
          return value.toIso8601String().split('T').first;
        }
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return null;
    }

    final existing = {
      'firstName': firstValue([
        official?.driverFirstName,
        snapshot?['firstName'],
        profile?.firstName,
      ]),
      'lastName': firstValue([
        official?.driverLastName,
        snapshot?['lastName'],
        profile?.lastName,
      ]),
      'licenseNumber': firstValue([
        form?['licenseNumber'],
        official?.licenseNumber,
        snapshot?['licenseNumber'],
        profile?.licenseNumber,
      ]),
      'nationalId': firstValue([
        form?['nationalId'],
        snapshot?['nationalId'],
        profile?.nationalId,
      ]),
      'dateOfBirth': firstValue([
        snapshot?['dateOfBirth'],
        profile?.dateOfBirth,
      ]),
      'birthPlace': firstValue([snapshot?['birthPlace'], profile?.birthPlace]),
      'issueDate': firstValue([
        form?['issueDate'],
        official?.licenseIssueDate,
        snapshot?['licenseIssueDate'],
        profile?.licenseIssueDate,
      ]),
      'expiryDate': firstValue([
        snapshot?['licenseExpiryDate'],
        profile?.licenseExpiryDate,
      ]),
      'category': firstValue([
        snapshot?['licenseCategory'],
        profile?.licenseCategory,
      ]),
    };

    final fullName = firstValue([
      form?['fullName'],
      official?.driverFullName,
      snapshot?['fullName'],
      profile?.fullName,
    ]);
    final existingParts = composeDriverDisplayName(
      firstName: existing['firstName'],
      lastName: existing['lastName'],
    );
    final scannedParts = composeDriverDisplayName(
      firstName: scanned('firstName'),
      lastName: scanned('lastName'),
    );
    final keepUnsplitName =
        scannedParts == null &&
        fullName != null &&
        (form?['fullName'] != null
            ? fullName.toLowerCase() != existingParts?.toLowerCase()
            : existingParts == null);
    if (keepUnsplitName) _unsplitName = fullName;

    String? displayValue(String key, String? value) {
      if (value == null || !_dates.contains(key)) return value;
      return OcrDateParser.normalise(value.split('T').first);
    }

    for (final key in _labels.keys) {
      final current = displayValue(key, existing[key]);
      final read = displayValue(key, scanned(key));
      _readValues[key] = read;
      if (keepUnsplitName && (key == 'firstName' || key == 'lastName')) {
        _controllers[key] = TextEditingController();
        _initialValues[key] = '';
        continue;
      }
      if (read == null && current != null) {
        _retained.add(key);
      }
      _controllers[key] = TextEditingController(text: read ?? current);
      _initialValues[key] = read ?? current ?? '';
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _value(String key) => _controllers[key]!.text.trim();

  String? _validate(String key, String? text) {
    final value = text?.trim() ?? '';
    if (value.isEmpty) {
      if (_unsplitName != null &&
          (key == 'firstName' && _value('lastName').isNotEmpty ||
              key == 'lastName' && _value('firstName').isNotEmpty)) {
        return 'Renseignez le nom et le prénom pour remplacer le nom complet.';
      }
      return null;
    }
    if (_dates.contains(key) && OcrDateParser.tryParse(value) == null) {
      return 'Saisissez une date valide (JJ/MM/AAAA).';
    }
    return switch (key) {
      'licenseNumber' => validateDriverLicenseNumber(value),
      'nationalId' => validateTunisianCin(value),
      _ => null,
    };
  }

  Future<void> _confirm() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final notifier = ref.read(appSessionProvider.notifier);
    final first = _value('firstName');
    final last = _value('lastName');
    final fullName =
        composeDriverDisplayName(firstName: first, lastName: last) ??
        _unsplitName ??
        '';
    try {
      await notifier.saveConstatDriverDraft(
        fullName: fullName,
        licenseNumber: _value('licenseNumber'),
        nationalId: _value('nationalId'),
        firstName: first,
        lastName: last,
        dateOfBirth: _value('dateOfBirth'),
        birthPlace: _value('birthPlace'),
        issueDate: _value('issueDate'),
        expiryDate: _value('expiryDate'),
        category: _value('category'),
        reviewedPermit: true,
      );
      // The local draft sync already confirms and captures the driver profile.
      if (!LocalBackendConfig.enabled ||
          ref.read(appSessionProvider).activeConstat == null) {
        await notifier.saveConfirmedDriverProfile(attachToDraft: false);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible d’enregistrer le conducteur. Réessayez.'),
        ),
      );
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    if (widget.existingDriverFields != null && context.canPop()) {
      context.pop(true);
    } else {
      context.go(RouteNames.driverInfoPath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _scanData;
    final uncertain = switch (data?['uncertainFields']) {
      final List values => values.whereType<String>().toSet(),
      _ => const <String>{},
    };
    final fullName = data?['fullName'];

    return AppPageScaffold(
      title: 'Résultat de lecture du permis',
      subtitle: localVisionPilotEnabled
          ? 'Vision locale. Comparez les valeurs proposées avec votre permis avant de confirmer.'
          : 'Vérifiez les champs avant de confirmer',
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_unsplitName != null)
              Text('Nom complet conservé : $_unsplitName'),
            if (_readValues['firstName'] == null &&
                _readValues['lastName'] == null &&
                fullName is String && fullName.isNotEmpty)
              Text('Nom complet lu sur cette image : $fullName'),
            const SizedBox(height: 16),
            for (final entry in _labels.entries) ...[
              AppTextInput(
                key: ValueKey(entry.key),
                label: entry.value,
                controller: _controllers[entry.key],
                hint: _dates.contains(entry.key) ? 'JJ/MM/AAAA' : null,
                validator: (value) => _validate(entry.key, value),
                keyboardType: entry.key == 'nationalId'
                    ? TextInputType.number
                    : null,
                inputFormatters: entry.key == 'nationalId'
                    ? [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(8),
                      ]
                    : null,
              ),
              DocumentFieldOrigin(
                extracted: _readValues[entry.key],
                controller: _controllers[entry.key]!,
                initialValue: _initialValues[entry.key]!,
                retained: _retained.contains(entry.key),
                uncertain: uncertain.contains(entry.key),
              ),
              const SizedBox(height: 12),
            ],
            AppButton(
              label: 'Confirmer et utiliser dans le formulaire Conducteur',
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
            if (kDebugMode && !_demo)
              ExpansionTile(
                title: const Text('Diagnostic OCR (DEBUG)'),
                children: [
                  for (final entry in _labels.entries)
                    ListTile(
                      dense: true,
                      title: Text(entry.value),
                      subtitle: Text(
                        uncertain.contains(entry.key)
                            ? 'À vérifier'
                            : data?[entry.key] == null
                            ? 'Absent'
                            : 'Reconnu',
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
