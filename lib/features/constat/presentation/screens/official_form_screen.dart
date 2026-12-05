import '../../../../core/services/local_backend.dart';
import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/models/official_constat_form.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/section_card.dart';
import '../widgets/form_drawing_pad.dart';
import '../widgets/impact_selector.dart';

class OfficialFormScreen extends ConsumerStatefulWidget {
  const OfficialFormScreen({super.key});

  @override
  ConsumerState<OfficialFormScreen> createState() => _OfficialFormScreenState();
}

class _OfficialFormScreenState extends ConsumerState<OfficialFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _PartyControllers _a;
  late final _PartyControllers _b;
  late final TextEditingController _details;
  late final TextEditingController _injured;
  late final TextEditingController _otherDamage;
  late final TextEditingController _authorityType;
  late final TextEditingController _reportNumber;
  late final TextEditingController _habitualDriver;
  late final TextEditingController _expertise;
  late final TextEditingController _authorityStation;
  late final TextEditingController _driverDateOfBirth;
  late final TextEditingController _driverCapacity;
  late final TextEditingController _usualGarage;
  late final TextEditingController _tripPurpose;
  late final TextEditingController _expertiseGarage;
  late final TextEditingController _expertiseAvailableAt;
  late final TextEditingController _expertisePhone;
  late final TextEditingController _otherDamageOwnerName;
  late final TextEditingController _otherDamageOwnerAddress;
  late final TextEditingController _declarationPlace;
  late final TextEditingController _declarationDate;
  bool _hasInjuries = false;
  bool _hasOtherDamage = false;
  bool _policeIntervened = false;
  bool _hasPoliceReport = false;
  bool _hasGardeNationaleReport = false;
  bool _isHabitualDriver = true;
  bool _isEmployeeOfInsured = false;
  List<Map<String, dynamic>> _injuredPeople = [];
  List<FormPoint> _insuredSignature = [];
  List<Witness> _witnesses = [];
  List<FormPoint> _sketch = [];

  @override
  void initState() {
    super.initState();
    final constat = ref.read(appSessionProvider).activeConstat;
    final official = constat?.officialForm ?? const OfficialConstatForm();
    _a = _PartyControllers.from(
      official.partyA,
      driver: constat?.driverSnapshot,
      vehicle: constat?.vehicleSnapshot,
      insurance: constat?.partyAInsuranceSnapshot ?? constat?.insuranceSnapshot,
      insuredPhoneNumber: ref.read(appSessionProvider).currentUser.phoneNumber,
    );
    _b = _PartyControllers.from(
      official.partyB,
      driver: constat?.partyBDriverSnapshot,
      vehicle: constat?.partyBVehicleSnapshot,
      insurance:
          constat?.partyBInsuranceSnapshot ??
          constat?.partyBTargetInsuranceSnapshot,
    );
    final complementary = official.complementary;
    _details = TextEditingController(
      text: complementary.detailedAccidentCircumstances.isNotEmpty
          ? complementary.detailedAccidentCircumstances
          : constat?.accidentDescription ?? '',
    );
    _injured = TextEditingController(
      text: complementary.injuredPeople
          .map((person) => person['description']?.toString() ?? '')
          .where((text) => text.isNotEmpty)
          .join('\n'),
    );
    _otherDamage = TextEditingController(
      text: complementary.otherMaterialDamageDetails,
    );
    _authorityType = TextEditingController(text: complementary.authorityType);
    _reportNumber = TextEditingController(text: complementary.reportNumber);
    _habitualDriver = TextEditingController(
      text:
          complementary.habitualDriverDetails['description']?.toString() ?? '',
    );
    _expertise = TextEditingController(
      text: complementary.expertiseDetails['description']?.toString() ?? '',
    );
    _authorityStation = TextEditingController(
      text: complementary.authorityStation.isNotEmpty
          ? complementary.authorityStation
          : complementary.authorityType,
    );
    _driverDateOfBirth = TextEditingController(
      text: _dateText(complementary.driverDateOfBirth),
    );
    _driverCapacity = TextEditingController(text: complementary.driverCapacity);
    _usualGarage = TextEditingController(text: complementary.usualGarage);
    _tripPurpose = TextEditingController(text: complementary.tripPurpose);
    _expertiseGarage = TextEditingController(
      text: complementary.expertiseGarage,
    );
    _expertiseAvailableAt = TextEditingController(
      text: _dateText(complementary.expertiseAvailableAt),
    );
    _expertisePhone = TextEditingController(text: complementary.expertisePhone);
    _otherDamageOwnerName = TextEditingController(
      text: complementary.otherDamageOwnerName,
    );
    _otherDamageOwnerAddress = TextEditingController(
      text: complementary.otherDamageOwnerAddress,
    );
    _declarationPlace = TextEditingController(
      text: complementary.declarationPlace,
    );
    _declarationDate = TextEditingController(
      text: _dateText(complementary.declarationDate),
    );
    _hasInjuries = official.hasInjuries;
    _hasOtherDamage = official.hasOtherMaterialDamage;
    _policeIntervened = complementary.policeIntervened;
    _hasPoliceReport = complementary.hasPoliceReport;
    _hasGardeNationaleReport = complementary.hasGardeNationaleReport;
    _isHabitualDriver = complementary.isHabitualDriver ?? true;
    _isEmployeeOfInsured = complementary.isEmployeeOfInsured ?? false;
    _injuredPeople = complementary.injuredPeople
        .map(Map<String, dynamic>.from)
        .toList();
    _insuredSignature = List.of(complementary.insuredSignature);
    _witnesses = List.of(official.witnesses);
    _sketch = List.of(official.sketch);
  }

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    for (final controller in [
      _details,
      _injured,
      _otherDamage,
      _authorityType,
      _reportNumber,
      _habitualDriver,
      _expertise,
      _authorityStation,
      _driverDateOfBirth,
      _driverCapacity,
      _usualGarage,
      _tripPurpose,
      _expertiseGarage,
      _expertiseAvailableAt,
      _expertisePhone,
      _otherDamageOwnerName,
      _otherDamageOwnerAddress,
      _declarationPlace,
      _declarationDate,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  OfficialConstatForm _currentForm() => OfficialConstatForm(
    hasInjuries: _hasInjuries,
    hasOtherMaterialDamage: _hasOtherDamage,
    witnesses: List.unmodifiable(_witnesses),
    partyA: _a.value,
    partyB: _b.value,
    sketch: List.unmodifiable(_sketch),
    complementary: ComplementaryDeclaration(
      detailedAccidentCircumstances: _details.text.trim(),
      injuredPeople: _hasInjuries
          ? List.unmodifiable(_injuredPeople)
          : const [],
      otherMaterialDamageDetails: _hasOtherDamage
          ? _otherDamage.text.trim()
          : '',
      policeIntervened:
          _policeIntervened || _hasPoliceReport || _hasGardeNationaleReport,
      hasPoliceReport: _hasPoliceReport,
      hasGardeNationaleReport: _hasGardeNationaleReport,
      authorityStation:
          _policeIntervened || _hasPoliceReport || _hasGardeNationaleReport
          ? _authorityStation.text.trim()
          : '',
      authorityType: _policeIntervened ? _authorityStation.text.trim() : '',
      reportNumber: _policeIntervened ? _reportNumber.text.trim() : '',
      habitualDriverDetails: _habitualDriver.text.trim().isEmpty
          ? const {}
          : {'description': _habitualDriver.text.trim()},
      expertiseDetails: _expertise.text.trim().isEmpty
          ? const {}
          : {'description': _expertise.text.trim()},
      isHabitualDriver: _isHabitualDriver,
      driverDateOfBirth: DateTime.tryParse(_driverDateOfBirth.text.trim()),
      isEmployeeOfInsured: _isEmployeeOfInsured,
      driverCapacity: _driverCapacity.text.trim(),
      usualGarage: _usualGarage.text.trim(),
      tripPurpose: _tripPurpose.text.trim(),
      expertiseGarage: _expertiseGarage.text.trim(),
      expertiseAvailableAt: DateTime.tryParse(
        _expertiseAvailableAt.text.trim(),
      ),
      expertisePhone: _expertisePhone.text.trim(),
      otherDamageOwnerName: _hasOtherDamage
          ? _otherDamageOwnerName.text.trim()
          : '',
      otherDamageOwnerAddress: _hasOtherDamage
          ? _otherDamageOwnerAddress.text.trim()
          : '',
      declarationPlace: _declarationPlace.text.trim(),
      declarationDate: DateTime.tryParse(_declarationDate.text.trim()),
      insuredSignature: List.unmodifiable(_insuredSignature),
    ),
  );

  Future<void> _persistCurrentForm() =>
      ref.read(appSessionProvider.notifier).saveOfficialForm(_currentForm());

  Future<void> _saveAndContinue() async {
    if (LocalBackendConfig.enabled) {
      await _persistCurrentForm();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Brouillon sauvegardé localement. La soumission est indisponible en mode local.',
            ),
          ),
        );
      }
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_a.impact == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Le point de choc initial de la partie A est requis.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    await _persistCurrentForm();
    if (!mounted) return;
    context.push(RouteNames.photosDamagePath);
  }

  Future<void> _addWitness() async {
    final result = await showDialog<Witness>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (context) => const WitnessEditorDialog(),
    );
    if (!mounted) return;
    if (result != null && result.name.isNotEmpty) {
      setState(() => _witnesses.add(result));
      await _persistCurrentForm();
    }
  }

  Future<void> _removeWitness(int index) async {
    setState(() => _witnesses.removeAt(index));
    await _persistCurrentForm();
  }

  Future<void> _editWitness(int index) async {
    final result = await showDialog<Witness>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (context) => WitnessEditorDialog(initial: _witnesses[index]),
    );
    if (!mounted || result == null || result.name.isEmpty) return;
    setState(() => _witnesses[index] = result);
    await _persistCurrentForm();
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      title: 'Constat officiel',
      subtitle: 'Véhicules A et B - déclaration officielle',
      currentStep: 6,
      totalSteps: 10,
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PartyCard(
              letter: 'A',
              controllers: _a,
              isRequired: true,
              color: Colors.blue,
            ),
            const SizedBox(height: 16),
            const SectionCard(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.people_outline),
                title: Text('Partie B'),
                subtitle: Text(
                  'Cette partie sera complétée par le conducteur B.',
                ),
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Témoins',
              subtitle: 'Ajoutez un témoin si nécessaire.',
              child: Column(
                children: [
                  for (var index = 0; index < _witnesses.length; index++)
                    ListTile(
                      key: ValueKey(
                        '${_witnesses[index].name}|${_witnesses[index].phoneNumber}|$index',
                      ),
                      contentPadding: EdgeInsets.zero,
                      title: Text(_witnesses[index].name),
                      subtitle: Text(
                        '${_witnesses[index].address} · ${_witnesses[index].phoneNumber}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _removeWitness(index),
                      ),
                      onTap: () => _editWitness(index),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _addWitness,
                      icon: const Icon(Icons.person_add_alt),
                      label: const Text('Ajouter un témoin'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              child: ExpansionTile(
                key: const ValueKey('accident-diagram'),
                tilePadding: EdgeInsets.zero,
                initiallyExpanded: _sketch.isNotEmpty,
                leading: const Icon(Icons.edit_road_outlined),
                title: const Text('Schéma de l’accident'),
                subtitle: const Text('Un dessin pour clarifier la situation'),
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Tracez la route, placez A et B, puis indiquez leurs directions.',
                    ),
                  ),
                  FormDrawingPad(
                    points: _sketch,
                    height: 150,
                    emptyLabel: 'Route · Véhicules A et B · Directions',
                    onChanged: (value) => _sketch = value,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Détails complémentaires',
              child: Column(
                children: [
                  _field(_details, 'Circonstances détaillées', lines: 4),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Police ou Garde nationale intervenue'),
                    value: _policeIntervened,
                    onChanged: (value) =>
                        setState(() => _policeIntervened = value),
                  ),
                  if (_policeIntervened) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Procès-verbal de Police'),
                      value: _hasPoliceReport,
                      onChanged: (value) =>
                          setState(() => _hasPoliceReport = value ?? false),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Procès-verbal de Garde nationale'),
                      value: _hasGardeNationaleReport,
                      onChanged: (value) => setState(
                        () => _hasGardeNationaleReport = value ?? false,
                      ),
                    ),
                    _field(
                      _authorityStation,
                      'Poste / brigade',
                      required: true,
                    ),
                    const SizedBox(height: 12),
                    _field(
                      _reportNumber,
                      'Numéro de procès-verbal',
                      required: true,
                    ),
                  ],
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Conducteur habituel et qualité'),
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Le conducteur est habituel'),
                        value: _isHabitualDriver,
                        onChanged: (value) =>
                            setState(() => _isHabitualDriver = value),
                      ),
                      _dateField(
                        _driverDateOfBirth,
                        'Date de naissance du conducteur',
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Employé de l’assuré'),
                        value: _isEmployeeOfInsured,
                        onChanged: (value) =>
                            setState(() => _isEmployeeOfInsured = value),
                      ),
                      if (!_isHabitualDriver || !_isEmployeeOfInsured)
                        _field(_driverCapacity, 'Qualité / lien avec l’assuré'),
                    ],
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Véhicule, trajet et expertise'),
                    children: [
                      _field(_usualGarage, 'Garage habituel'),
                      const SizedBox(height: 12),
                      _field(_tripPurpose, 'Objet / motif du déplacement'),
                      const SizedBox(height: 12),
                      _field(_expertiseGarage, 'Lieu / garage d’expertise'),
                      const SizedBox(height: 12),
                      _dateField(
                        _expertiseAvailableAt,
                        'Véhicule visible à partir du',
                      ),
                      const SizedBox(height: 12),
                      _field(
                        _expertisePhone,
                        'Téléphone pour expertise',
                        phone: true,
                      ),
                    ],
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Lieu, date et signature de l’assuré'),
                    children: [
                      _field(_declarationPlace, 'Fait à', required: true),
                      const SizedBox(height: 12),
                      _dateField(_declarationDate, 'Le', required: true),
                      const SizedBox(height: 12),
                      FormDrawingPad(
                        points: _insuredSignature,
                        height: 150,
                        onChanged: (value) => _insuredSignature = value,
                      ),
                      if (_insuredSignature.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text('Signature de l’assuré requise'),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppButton(
                    label: LocalBackendConfig.enabled
                        ? 'Enregistrer le brouillon'
                        : 'Enregistrer et continuer',
                    icon: Icons.arrow_forward,
                    onPressed: _saveAndContinue,
                  ),
                  const SizedBox(height: 12),
                  AppButton(
                    label: 'Retour',
                    icon: Icons.arrow_back,
                    variant: AppButtonVariant.secondary,
                    onPressed: () async {
                      await _persistCurrentForm();
                      if (context.mounted) context.pop();
                    },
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

class WitnessEditorDialog extends StatefulWidget {
  const WitnessEditorDialog({this.initial, super.key});

  final Witness? initial;

  @override
  State<WitnessEditorDialog> createState() => _WitnessDialogState();
}

class _WitnessDialogState extends State<WitnessEditorDialog> {
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _phone;
  late String _passengerOf;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initial?.name ?? '');
    _address = TextEditingController(text: widget.initial?.address ?? '');
    _phone = TextEditingController(text: widget.initial?.phoneNumber ?? '');
    _passengerOf = widget.initial?.passengerOf ?? 'none';
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ajouter un témoin'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nom'),
          ),
          TextField(
            controller: _address,
            decoration: const InputDecoration(labelText: 'Adresse'),
          ),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Téléphone'),
          ),
          DropdownButtonFormField<String>(
            initialValue: _passengerOf,
            decoration: const InputDecoration(labelText: 'Passager de'),
            items: const [
              DropdownMenuItem(value: 'none', child: Text('Aucun')),
              DropdownMenuItem(value: 'A', child: Text('Véhicule A')),
              DropdownMenuItem(value: 'B', child: Text('Véhicule B')),
            ],
            onChanged: (value) =>
                setState(() => _passengerOf = value ?? 'none'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          Witness(
            name: _name.text.trim(),
            address: _address.text.trim(),
            phoneNumber: _phone.text.trim(),
            passengerOf: _passengerOf,
          ),
        ),
        child: const Text('Ajouter'),
      ),
    ],
  );
}

class _PartyCard extends StatefulWidget {
  const _PartyCard({
    required this.letter,
    required this.controllers,
    required this.isRequired,
    required this.color,
  });
  final String letter;
  final _PartyControllers controllers;
  final bool isRequired;
  final Color color;

  @override
  State<_PartyCard> createState() => _PartyCardState();
}

class _PartyCardState extends State<_PartyCard> {
  @override
  Widget build(BuildContext context) {
    final c = widget.controllers;
    return SectionCard(
      title: 'Partie / Véhicule ${widget.letter}',
      subtitle: widget.isRequired
          ? 'Informations officielles de la partie déclarante'
          : 'À compléter par la partie B, maintenant ou à distance',
      child: Column(
        children: [
          ExpansionTile(
            initiallyExpanded: widget.isRequired,
            tilePadding: EdgeInsets.zero,
            title: const Text('Conducteur'),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _field(
                      c.driverFirstName,
                      'Prénom',
                      required: widget.isRequired,
                      onChanged: (_) => c.syncDriverName(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      c.driverLastName,
                      'Nom',
                      required: widget.isRequired,
                      onChanged: (_) => c.syncDriverName(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(c.driverAddress, 'Adresse', required: widget.isRequired),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      c.licenseNumber,
                      'N° permis',
                      required: widget.isRequired,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _dateField(
                      c.licenseIssueDate,
                      'Délivré le',
                      required: widget.isRequired,
                    ),
                  ),
                ],
              ),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Assuré (distinct du conducteur)'),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _field(
                      c.insuredFirstName,
                      'Prénom',
                      required: widget.isRequired,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      c.insuredLastName,
                      'Nom',
                      required: widget.isRequired,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(
                c.insuredPhone,
                'Téléphone assuré',
                required: widget.isRequired,
                phone: true,
              ),
              const SizedBox(height: 12),
              _field(c.insuredProfession, 'Profession (page 2, optionnel)'),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Véhicule et assurance'),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _field(
                      c.plate,
                      'Immatriculation',
                      required: widget.isRequired,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      c.brand,
                      'Marque',
                      required: widget.isRequired,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(c.model, 'Type / modèle', required: widget.isRequired),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _field(c.comingFrom, 'Venant de')),
                  const SizedBox(width: 12),
                  Expanded(child: _field(c.goingTo, 'Allant à')),
                ],
              ),
              const SizedBox(height: 12),
              _field(
                c.company,
                'Société d’assurances',
                required: widget.isRequired,
              ),
              const SizedBox(height: 12),
              _field(
                c.policy,
                'N° police / contrat',
                required: widget.isRequired,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _dateField(
                      c.validFrom,
                      'Valable du',
                      required: widget.isRequired,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _dateField(
                      c.validTo,
                      'Au',
                      required: widget.isRequired,
                    ),
                  ),
                ],
              ),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Circonstances (${c.circumstances.length} cochée(s))'),
            children: [
              for (final id in officialCircumstanceIds)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: c.circumstances.contains(id),
                  title: Text(
                    '${officialCircumstanceIds.indexOf(id) + 1}. ${officialCircumstanceLabels[id]}',
                  ),
                  onChanged: (checked) => setState(() {
                    if (checked ?? false) {
                      c.circumstances.add(id);
                    } else {
                      c.circumstances.remove(id);
                    }
                  }),
                ),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Choc, dégâts et observations'),
            children: [
              ImpactSelector(
                value: c.impact,
                color: widget.color,
                onChanged: (value) => setState(() => c.impact = value),
              ),
              const SizedBox(height: 12),
              _field(c.apparentDamage, 'Dégâts apparents', lines: 3),
              const SizedBox(height: 12),
              _field(c.observations, 'Observations', lines: 3),
            ],
          ),
        ],
      ),
    );
  }
}

class _PartyControllers {
  _PartyControllers(
    this.driverFirstName,
    this.driverLastName,
    this.driverFullName,
    this.driverAddress,
    this.licenseNumber,
    this.licenseIssueDate,
    this.insuredFirstName,
    this.insuredLastName,
    this.insuredAddress,
    this.insuredPhone,
    this.insuredProfession,
    this.plate,
    this.brand,
    this.model,
    this.comingFrom,
    this.goingTo,
    this.company,
    this.policy,
    this.agency,
    this.validFrom,
    this.validTo,
    this.apparentDamage,
    this.observations,
    this.circumstances,
    this.impact,
    this.signature,
    this.owner,
  );
  final TextEditingController driverFirstName, driverLastName, driverFullName;
  final TextEditingController driverAddress, licenseNumber, licenseIssueDate;
  final TextEditingController insuredFirstName, insuredLastName, insuredAddress;
  final TextEditingController insuredPhone,
      insuredProfession,
      plate,
      brand,
      model;
  final TextEditingController comingFrom, goingTo, company, policy, agency;
  final TextEditingController validFrom, validTo, apparentDamage, observations;
  final Set<String> circumstances;
  FormPoint? impact;
  final List<FormPoint> signature;
  final Map<String, dynamic> owner;

  factory _PartyControllers.from(
    OfficialPartyForm value, {
    Map<String, dynamic>? driver,
    Map<String, dynamic>? vehicle,
    Map<String, dynamic>? insurance,
    String? insuredPhoneNumber,
  }) {
    String text(String official, Map<String, dynamic>? legacy, String key) =>
        official.isNotEmpty ? official : legacy?[key]?.toString() ?? '';
    String iso(DateTime? value, Object? legacy) =>
        value?.toIso8601String().split('T').first ??
        legacy?.toString().split('T').first ??
        '';
    final hydrated = value.mergeConfirmedSources(
      driver: driver,
      vehicle: vehicle,
      insurance: insurance,
      confirmedInsuredPhoneNumber: insuredPhoneNumber,
    );
    final legacyFullName = text(hydrated.driverFullName, driver, 'fullName');
    return _PartyControllers(
      TextEditingController(text: hydrated.driverFirstName),
      TextEditingController(text: hydrated.driverLastName),
      TextEditingController(text: legacyFullName),
      TextEditingController(
        text: text(hydrated.driverAddress, driver, 'address'),
      ),
      TextEditingController(
        text: text(hydrated.licenseNumber, driver, 'licenseNumber'),
      ),
      TextEditingController(
        text: iso(hydrated.licenseIssueDate, driver?['licenseIssueDate']),
      ),
      TextEditingController(text: hydrated.insuredFirstName),
      TextEditingController(text: hydrated.insuredLastName),
      TextEditingController(
        text: text(hydrated.insuredAddress, insurance, 'insuredAddress'),
      ),
      TextEditingController(text: hydrated.insuredPhoneNumber),
      TextEditingController(text: hydrated.insuredProfession),
      TextEditingController(
        text: text(hydrated.plateNumber, vehicle, 'plateNumber'),
      ),
      TextEditingController(text: text(hydrated.brand, vehicle, 'brand')),
      TextEditingController(
        text: text(hydrated.vehicleTypeOrModel, vehicle, 'model'),
      ),
      TextEditingController(text: hydrated.comingFrom),
      TextEditingController(text: hydrated.goingTo),
      TextEditingController(
        text: text(hydrated.companyName, insurance, 'companyName'),
      ),
      TextEditingController(
        text: hydrated.insuranceNumber.isNotEmpty
            ? hydrated.insuranceNumber
            : insurance?['insuranceNumber']?.toString() ??
                  insurance?['contractNumber']?.toString() ??
                  '',
      ),
      TextEditingController(text: text(hydrated.agency, insurance, 'agency')),
      TextEditingController(
        text: iso(hydrated.insuranceValidFrom, insurance?['startDate']),
      ),
      TextEditingController(
        text: iso(hydrated.insuranceValidTo, insurance?['endDate']),
      ),
      TextEditingController(text: hydrated.apparentDamage),
      TextEditingController(text: hydrated.observations),
      Set.of(hydrated.circumstanceIds),
      hydrated.initialImpact,
      List.of(hydrated.signature),
      Map.of(hydrated.owner),
    );
  }

  void syncDriverName() {
    driverFullName.text = [
      driverFirstName.text.trim(),
      driverLastName.text.trim(),
    ].where((part) => part.isNotEmpty).join(' ');
  }

  OfficialPartyForm get value => OfficialPartyForm(
    driverFirstName: driverFirstName.text.trim(),
    driverLastName: driverLastName.text.trim(),
    driverFullName: driverFullName.text.trim(),
    driverAddress: driverAddress.text.trim(),
    licenseNumber: licenseNumber.text.trim(),
    licenseIssueDate: DateTime.tryParse(licenseIssueDate.text.trim()),
    insuredFirstName: insuredFirstName.text.trim(),
    insuredLastName: insuredLastName.text.trim(),
    insuredAddress: insuredAddress.text.trim(),
    insuredPhoneNumber: insuredPhone.text.trim(),
    insuredProfession: insuredProfession.text.trim(),
    plateNumber: plate.text.trim(),
    brand: brand.text.trim(),
    vehicleTypeOrModel: model.text.trim(),
    comingFrom: comingFrom.text.trim(),
    goingTo: goingTo.text.trim(),
    companyName: company.text.trim(),
    insuranceNumber: policy.text.trim(),
    agency: agency.text.trim(),
    insuranceValidFrom: DateTime.tryParse(validFrom.text.trim()),
    insuranceValidTo: DateTime.tryParse(validTo.text.trim()),
    circumstanceIds: List.unmodifiable(circumstances),
    initialImpact: impact,
    apparentDamage: apparentDamage.text.trim(),
    observations: observations.text.trim(),
    signature: signature,
    owner: owner,
  );
  void dispose() {
    for (final c in [
      driverFirstName,
      driverLastName,
      driverFullName,
      driverAddress,
      licenseNumber,
      licenseIssueDate,
      insuredFirstName,
      insuredLastName,
      insuredAddress,
      insuredPhone,
      insuredProfession,
      plate,
      brand,
      model,
      comingFrom,
      goingTo,
      company,
      policy,
      agency,
      validFrom,
      validTo,
      apparentDamage,
      observations,
    ]) {
      c.dispose();
    }
  }
}

Widget _field(
  TextEditingController controller,
  String label, {
  int lines = 1,
  bool required = false,
  bool phone = false,
  ValueChanged<String>? onChanged,
}) => TextFormField(
  controller: controller,
  onChanged: onChanged,
  maxLines: lines,
  keyboardType: phone ? TextInputType.phone : TextInputType.text,
  decoration: InputDecoration(
    labelText: label,
    border: const OutlineInputBorder(),
  ),
  validator: required
      ? (value) {
          final text = value?.trim() ?? '';
          if (text.isEmpty) return '$label requis';
          if (phone && text.length < 6) return '$label invalide';
          return null;
        }
      : null,
);

Widget _dateField(
  TextEditingController controller,
  String label, {
  bool required = false,
}) => TextFormField(
  controller: controller,
  decoration: InputDecoration(
    labelText: '$label (AAAA-MM-JJ)',
    border: const OutlineInputBorder(),
  ),
  validator: (value) {
    if ((value == null || value.trim().isEmpty) && required) {
      return '$label requis';
    }
    if (value != null &&
        value.trim().isNotEmpty &&
        DateTime.tryParse(value.trim()) == null) {
      return 'Date invalide';
    }
    return null;
  },
);

String _dateText(DateTime? value) =>
    value?.toIso8601String().split('T').first ?? '';
