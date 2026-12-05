import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/official_constat_form.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/entity_extraction_service.dart';
import '../../../../core/services/accident_location_service.dart';
import '../../../../core/utils/constat_field_validation.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

// screen mte3 accident information
// user y3abi date, location, description w notes mte3 accident
class AccidentInfoScreen extends ConsumerStatefulWidget {
  const AccidentInfoScreen({super.key});

  @override
  ConsumerState<AccidentInfoScreen> createState() => _AccidentInfoScreenState();
}

class _AccidentInfoScreenState extends ConsumerState<AccidentInfoScreen> {
  // key mte3 form bech nvalidiw inputs
  final _formKey = GlobalKey<FormState>();

  // controllers mte3 fields
  final _locationController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _notesController = TextEditingController();
  final _injuriesController = TextEditingController();
  final _otherDamageController = TextEditingController();
  final _authorityController = TextEditingController();
  final _reportController = TextEditingController();
  bool _hasInjuries = false;
  bool _hasOtherDamage = false;
  bool _policeIntervened = false;

  // date w time mte3 accident
  DateTime? _selectedDateTime;
  bool _showDateTimeError = false;

  // entities extracted mel accident description
  List<Map<String, dynamic>> _extractedEntities = [];

  // true waqt entity extraction yekhdem
  bool _isAnalyzing = false;

  // service mte3 ML Kit Entity Extraction
  final _entityService = EntityExtractionService();

  // focus node bech "Modifier manuellement" yfocus location field
  final _locationFocusNode = FocusNode();
  late final MapController _mapController;
  late final AccidentLocationCoordinator _locationCoordinator;

  @override
  void initState() {
    super.initState();

    // ninitializiw entity extraction service
    _entityService.initialize();
    _mapController = MapController();
    final initialDraft = ref.read(appSessionProvider).activeConstat;
    final official = initialDraft?.officialForm;
    final complementary = official?.complementary;
    _hasInjuries = official?.hasInjuries ?? false;
    _hasOtherDamage = official?.hasOtherMaterialDamage ?? false;
    _policeIntervened = complementary?.policeIntervened ?? false;
    final person = complementary?.injuredPeople.firstOrNull;
    _injuriesController.text =
        (person?['description'] ?? person?['injuryDetails'])?.toString() ?? '';
    _otherDamageController.text =
        complementary?.otherMaterialDamageDetails ?? '';
    _authorityController.text = complementary?.authorityStation ?? '';
    _reportController.text = complementary?.reportNumber ?? '';
    final initialSelection =
        initialDraft?.accidentLatitude != null &&
            initialDraft?.accidentLongitude != null
        ? AccidentLocationSelection(
            latitude: initialDraft!.accidentLatitude!,
            longitude: initialDraft.accidentLongitude!,
            label: initialDraft.accidentLocation ?? '',
          )
        : null;
    _locationCoordinator = AccidentLocationCoordinator(
      service: ref.read(accidentLocationServiceProvider),
      initialSelection: initialSelection,
      persist: (selection) => ref
          .read(appSessionProvider.notifier)
          .saveAccidentLocation(
            location: selection.label,
            latitude: selection.latitude,
            longitude: selection.longitude,
          ),
    );

    // Load existing data if available
    // ken fama active constat fih data 9dima, n3abbiw bih form
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final constat = ref.read(appSessionProvider).activeConstat;
      if (constat != null) {
        _selectedDateTime = constat.accidentDateTime;
        _locationController.text = constat.accidentLocation ?? '';
        _descriptionController.text = constat.accidentDescription ?? '';
        _notesController.text = constat.notes ?? '';
        _extractedEntities = _prepareExtractedEntities(
          constat.extractedEntities ?? [],
        );
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    // nfas5ou controllers bech ma ysirch memory leak
    _locationController.dispose();
    _descriptionController.dispose();
    _notesController.dispose();
    _injuriesController.dispose();
    _otherDamageController.dispose();
    _authorityController.dispose();
    _reportController.dispose();

    // nsakrou entity service
    _entityService.dispose();
    _locationFocusNode.dispose();
    _locationCoordinator.dispose();

    super.dispose();
  }

  // function t5alli user ya5tar date w time mte3 accident
  Future<void> _selectDateTime() async {
    // n7ellou date picker
    final date = await showDatePicker(
      context: context,
      initialDate: _selectedDateTime ?? DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now(),
    );

    // ken user cancel, nوقفou
    if (date == null || !mounted) return;

    // n7ellou time picker
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedDateTime ?? DateTime.now()),
    );

    // ken user cancel, nوقفou
    if (time == null || !mounted) return;

    // nركبو date + time fi DateTime wa7da
    setState(() {
      _selectedDateTime = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      _showDateTimeError = false;
    });
  }

  // t7allel description w تستخرج details kif date, phone, address...
  Future<void> _analyzeDetails() async {
    final description = _descriptionController.text.trim();

    // ken description fergha, nwarriw warning
    if (description.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter accident details first.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    // nbadlou state l analyzing
    setState(() {
      _isAnalyzing = true;
    });

    try {
      // ML Kit Entity Extraction yestخرج entities mel text
      final entities = await _entityService.extractEntities(description);

      if (!mounted) return;

      final preparedEntities = _prepareExtractedEntities(entities);
      final hasInvalidPhone = preparedEntities.any(
        (entity) => entity['type'] == 'Phone' && entity['phoneValid'] != true,
      );

      // nwarriw result lel user
      if (hasInvalidPhone) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(tunisianPhoneValidationMessage),
            backgroundColor: Colors.orange,
          ),
        );
      } else if (entities.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No key details detected.'),
            backgroundColor: Colors.grey,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Detected ${entities.length} key detail(s)'),
            backgroundColor: Colors.green,
          ),
        );
      }

      // nsajlou extracted entities fi state
      setState(() {
        _extractedEntities = preparedEntities;
      });
    } catch (e) {
      // ken analysis tfشل
      debugPrint('Error analyzing details: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Analyse ML Kit indisponible. Vérifiez la connexion pour le premier téléchargement du modèle français, puis réessayez.',
          ),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      // nرجعou analyzing false
      if (mounted) {
        setState(() {
          _isAnalyzing = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> _prepareExtractedEntities(
    Iterable<Map<String, dynamic>> entities,
  ) {
    return entities.map((source) {
      final entity = Map<String, dynamic>.from(source);
      if (entity['type'] == 'Phone') {
        final normalized = normalizeTunisianPhone(entity['text']?.toString());
        entity['phoneValid'] = normalized != null;
        if (normalized != null) entity['text'] = normalized;
      }
      return entity;
    }).toList();
  }

  // tsajel accident details w temchi lel driver info step
  Future<void> _saveAndContinue() async {
    if (_selectedDateTime == null) {
      setState(() => _showDateTimeError = true);
    }
    // nvalidiw form
    if (!_formKey.currentState!.validate() || _selectedDateTime == null) {
      return;
    }

    _extractedEntities = _prepareExtractedEntities(_extractedEntities);

    // nsajlou data fi app session active constat
    final notifier = ref.read(appSessionProvider.notifier);
    final official =
        ref.read(appSessionProvider).activeConstat?.officialForm ??
        const OfficialConstatForm();
    final people = [...official.complementary.injuredPeople];
    if (_hasInjuries && _injuriesController.text.trim().isNotEmpty) {
      final updated = {
        ...?people.firstOrNull,
        'description': _injuriesController.text.trim(),
      };
      if (people.isEmpty) {
        people.add(updated);
      } else {
        people[0] = updated;
      }
    }
    await notifier.saveAccidentDetails(
      dateTime: _selectedDateTime,
      location: _locationController.text.trim(),
      latitude: _locationCoordinator.selection?.latitude,
      longitude: _locationCoordinator.selection?.longitude,
      description: _descriptionController.text.trim(),
      notes: _notesController.text.trim(),
      extractedEntities: _extractedEntities.isEmpty ? null : _extractedEntities,
      officialForm: official.copyWith(
        hasInjuries: _hasInjuries,
        hasOtherMaterialDamage: _hasOtherDamage,
        complementary: ComplementaryDeclaration.fromJson({
          ...official.complementary.toJson(),
          'injuredPeople': people,
          'otherMaterialDamageDetails': _otherDamageController.text.trim(),
          'policeIntervened': _policeIntervened,
          'authorityStation': _authorityController.text.trim(),
          'reportNumber': _reportController.text.trim(),
        }),
      ),
    );

    if (!mounted) return;

    // nemchiw lel driver info screen
    context.push(RouteNames.driverInfoPath);
  }

  Future<void> _useDeviceLocation() async {
    setState(() {});
    final success = await _locationCoordinator.useCurrentLocation();
    if (!mounted) return;
    final selection = _locationCoordinator.selection;
    if (success && selection != null) {
      _locationController.text = selection.label;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _mapController.move(
            LatLng(selection.latitude, selection.longitude),
            16,
          );
        }
      });
      if (selection.reverseGeocodingFailed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Position GPS trouvée. Adresse indisponible : vous pouvez modifier le lieu manuellement.',
            ),
          ),
        );
      }
      return;
    }
    setState(() {});
    final message = switch (_locationCoordinator.lastFailure) {
      AccidentLocationFailure.serviceDisabled =>
        'Activez le service de localisation puis réessayez.',
      AccidentLocationFailure.permissionDenied =>
        'Permission de localisation refusée. La saisie manuelle reste disponible.',
      AccidentLocationFailure.permissionDeniedForever =>
        'Permission refusée définitivement. Activez-la dans les réglages ou saisissez le lieu manuellement.',
      AccidentLocationFailure.timeout =>
        'Le GPS ne répond pas. Réessayez ou saisissez le lieu manuellement.',
      _ => 'Position indisponible. Vous pouvez saisir le lieu manuellement.',
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // true ken app fi dark mode
    final isDark = theme.brightness == Brightness.dark;

    return AppPageScaffold(
      title: 'Informations accident',
      subtitle: 'Informations accident',
      currentStep: 2,
      totalSteps: 9,
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AxioraPageHeader(
              title: 'Informations accident',
              icon: Icons.warning_amber_rounded,
              subtitle:
                  'Renseignez les circonstances de l’accident : date, lieu et description.',
            ),
            const SizedBox(height: AppSpacing.md),

            // section mte3 date w time
            SectionCard(
              title: 'Date et heure',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // button y7el date/time picker
                  OutlinedButton.icon(
                    onPressed: _selectDateTime,
                    icon: const Icon(Icons.calendar_today),
                    label: Text(
                      _selectedDateTime == null
                          ? 'Sélectionner la date et l\'heure'
                          : DateFormat(
                              'yyyy-MM-dd HH:mm',
                            ).format(_selectedDateTime!),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.all(16),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  if (_showDateTimeError) ...[
                    const SizedBox(height: 8),
                    Text(
                      'La date et l\'heure de l\'accident sont requises.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // section mte3 accident location — premium map card
            SectionCard(
              title: 'Lieu',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _locationController,
                    focusNode: _locationFocusNode,
                    decoration: const InputDecoration(
                      hintText: 'ex. Tunis - Centre-ville',
                      prefixIcon: Icon(Icons.edit_location_alt_outlined),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Veuillez saisir le lieu de l\'accident';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _locationController,
                    builder: (context, value, _) {
                      final selection = _locationCoordinator.selection;
                      return _LocationMapPreview(
                        location: value.text.trim(),
                        position: selection == null
                            ? null
                            : LatLng(selection.latitude, selection.longitude),
                        mapController: _mapController,
                        isLocating: _locationCoordinator.isLocating,
                        onGpsPressed: _useDeviceLocation,
                        onManualPressed: () =>
                            _locationFocusNode.requestFocus(),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // section mte3 accident description + entity extraction
            SectionCard(
              title: 'Description',
              subtitle: 'Décrivez ce qui s\'est passé',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _descriptionController,
                    decoration: const InputDecoration(
                      hintText:
                          'ex. Accident le 08/05/2026 à Sfax. Témoin Ali 22333444.',
                    ),
                    maxLines: 4,
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Veuillez saisir la description de l\'accident';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),

                  // button ybda ML Kit entity extraction
                  AppButton(
                    label: _isAnalyzing
                        ? 'Analyse en cours...'
                        : 'Analyser les détails',
                    icon: Icons.auto_awesome,
                    variant: AppButtonVariant.secondary,
                    onPressed: _isAnalyzing ? null : _analyzeDetails,
                  ),

                  // ken fama extracted entities, nwarriwhom fi chips
                  if (_extractedEntities.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Détails détectés :',
                      style: theme.textTheme.labelMedium,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _extractedEntities.asMap().entries.map((entry) {
                        final index = entry.key;
                        final entity = entry.value;
                        if (entity['type'] == 'Phone') {
                          return SizedBox(
                            width: 300,
                            child: TextFormField(
                              key: ValueKey(
                                'extracted-phone-$index-${entity['text']}',
                              ),
                              initialValue: entity['text']?.toString() ?? '',
                              keyboardType: TextInputType.phone,
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9+\s-]'),
                                ),
                              ],
                              autovalidateMode: AutovalidateMode.always,
                              validator: validateTunisianPhone,
                              onChanged: (value) {
                                entity['text'] = value;
                                final normalized = normalizeTunisianPhone(
                                  value,
                                );
                                entity['phoneValid'] = normalized != null;
                                if (normalized != null && normalized != value) {
                                  entity['text'] = normalized;
                                  setState(() {});
                                }
                              },
                              decoration: const InputDecoration(
                                labelText:
                                    'T\u00e9l\u00e9phone d\u00e9tect\u00e9',
                                prefixIcon: Icon(Icons.phone),
                              ),
                            ),
                          );
                        }
                        return Chip(
                          avatar: Icon(
                            _getEntityIcon(entity['type'] as String),
                            size: 16,
                          ),
                          label: Text(
                            '${entity['type']}: ${entity['text']}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          backgroundColor: isDark
                              ? Colors.blue.shade900.withValues(alpha: 0.3)
                              : Colors.blue.shade50,
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // section mte3 additional notes
            SectionCard(
              title: 'Notes complémentaires',
              subtitle: 'Optionnel',
              child: TextFormField(
                controller: _notesController,
                decoration: const InputDecoration(
                  hintText: 'ex. Météo dégagée, circulation modérée',
                ),
                maxLines: 3,
              ),
            ),
            const SizedBox(height: 16),

            SectionCard(
              title: 'Blessés, autres dégâts et intervention',
              child: Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Il y a des blessés'),
                    value: _hasInjuries,
                    onChanged: (value) => setState(() => _hasInjuries = value),
                  ),
                  if (_hasInjuries)
                    AppTextInput(
                      label: 'Détails des blessés',
                      controller: _injuriesController,
                      maxLines: 2,
                      validator: (value) =>
                          (value ?? '').trim().isEmpty &&
                              (ref
                                      .read(appSessionProvider)
                                      .activeConstat
                                      ?.officialForm
                                      .complementary
                                      .injuredPeople
                                      .isEmpty ??
                                  true)
                          ? 'Renseignez les détails des blessés.'
                          : null,
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Il y a d’autres dégâts matériels'),
                    value: _hasOtherDamage,
                    onChanged: (value) =>
                        setState(() => _hasOtherDamage = value),
                  ),
                  if (_hasOtherDamage)
                    AppTextInput(
                      label: 'Détails des autres dégâts',
                      controller: _otherDamageController,
                      maxLines: 2,
                      validator: _requiredDeclaration,
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'La police ou la Garde nationale est intervenue',
                    ),
                    value: _policeIntervened,
                    onChanged: (value) =>
                        setState(() => _policeIntervened = value),
                  ),
                  if (_policeIntervened) ...[
                    AppTextInput(
                      label: 'Unité ou poste de l’autorité',
                      controller: _authorityController,
                      validator: _requiredDeclaration,
                    ),
                    const SizedBox(height: 12),
                    AppTextInput(
                      label: 'Numéro du procès-verbal',
                      controller: _reportController,
                      validator: _requiredDeclaration,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // section mte3 next action
            SectionCard(
              title: 'Actions',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppButton(
                    label: 'Continuer vers le conducteur',
                    icon: Icons.arrow_forward_rounded,
                    onPressed: _saveAndContinue,
                  ),
                  const SizedBox(height: 12),

                  AppButton(
                    label: 'Retour à l\'introduction',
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

  // trajja3 icon حسب entity type
  IconData _getEntityIcon(String type) {
    switch (type) {
      case 'Date':
        return Icons.calendar_today;
      case 'Phone':
        return Icons.phone;
      case 'Address':
        return Icons.location_on;
      case 'Email':
        return Icons.email;
      case 'Money':
        return Icons.attach_money;
      default:
        return Icons.label;
    }
  }
}

String? _requiredDeclaration(String? value) =>
    (value ?? '').trim().isEmpty ? 'Ce champ est obligatoire.' : null;

// ── Premium fake-map location preview ────────────────────────────────────────

class _LocationMapPreview extends StatelessWidget {
  const _LocationMapPreview({
    required this.location,
    required this.position,
    required this.mapController,
    required this.isLocating,
    required this.onGpsPressed,
    required this.onManualPressed,
  });

  final String location;
  final LatLng? position;
  final MapController mapController;
  final bool isLocating;
  final VoidCallback onGpsPressed;
  final VoidCallback onManualPressed;

  @override
  Widget build(BuildContext context) {
    final center = position ?? const LatLng(34.0, 9.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Column(
        children: [
          SizedBox(
            height: 210,
            child: FlutterMap(
              mapController: mapController,
              options: MapOptions(
                initialCenter: center,
                initialZoom: position == null ? 5.8 : 16,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.example.smart_constat',
                ),
                if (position != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: position!,
                        width: 52,
                        height: 52,
                        child: const Icon(
                          Icons.location_on_rounded,
                          size: 44,
                          color: Color(0xFFD32F2F),
                          shadows: [Shadow(blurRadius: 5, color: Colors.white)],
                        ),
                      ),
                    ],
                  ),
                const Positioned(
                  left: 4,
                  right: 4,
                  bottom: 4,
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: ColoredBox(
                      color: Colors.white,
                      child: Padding(
                        padding: EdgeInsets.all(3),
                        child: Text(
                          '© OpenStreetMap contributors',
                          style: TextStyle(fontSize: 10, color: Colors.black),
                        ),
                      ),
                    ),
                  ),
                ),
                if (location.isNotEmpty)
                  Positioned(
                    left: 10,
                    top: 10,
                    right: 10,
                    child: IgnorePointer(
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 300),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            location,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFF0B2D4D),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF4F7FB),
              border: Border(top: BorderSide(color: Color(0xFFD8E2EE))),
            ),
            child: IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: _MapActionButton(
                      icon: Icons.my_location_rounded,
                      label: isLocating
                          ? 'Localisation…'
                          : 'Utiliser ma position',
                      color: const Color(0xFF1769AA),
                      onTap: isLocating ? () {} : onGpsPressed,
                    ),
                  ),
                  const VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: Color(0xFFD8E2EE),
                  ),
                  Expanded(
                    child: _MapActionButton(
                      icon: Icons.edit_outlined,
                      label: 'Modifier manuellement',
                      color: const Color(0xFF0B2D4D),
                      onTap: onManualPressed,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapActionButton extends StatelessWidget {
  const _MapActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Map grid painter ──────────────────────────────────────────────────────────
