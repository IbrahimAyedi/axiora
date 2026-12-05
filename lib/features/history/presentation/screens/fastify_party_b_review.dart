part of 'party_b_info_screen.dart';

class PartyBReview {
  PartyBReview._(this.values, this.official);

  final Map<String, String> values;
  final OfficialPartyForm official;

  static PartyBReview? forSession(Constat constat, AppSessionState session) {
    final uid = session.currentUser.id;
    if (uid.isEmpty ||
        uid == constat.userId ||
        constat.approvalRequestedToUid != uid ||
        constat.approvalStatus != 'pending') {
      return null;
    }

    Map<String, dynamic> confirmed(
      String? owner,
      ProfileVerificationStatus? status,
      Map<String, dynamic>? data,
    ) => owner == uid && status == ProfileVerificationStatus.confirmed
        ? data ?? const {}
        : const {};

    final d = session.mainDriverProfile;
    final v = session.mainVehicleProfile;
    final i = session.mainInsuranceProfile;
    final driver = confirmed(d?.userId, d?.verificationStatus, d?.toJson());
    final vehicle = confirmed(v?.userId, v?.verificationStatus, v?.toJson());
    final insurance = confirmed(i?.userId, i?.verificationStatus, i?.toJson());
    final official = constat.officialForm.partyB;
    final savedDriver = constat.partyBDriverSnapshot ?? const {};
    final savedVehicle = constat.partyBVehicleSnapshot ?? const {};
    final savedInsurance = constat.partyBInsuranceSnapshot ?? const {};

    String text(Object? value) => value is String ? value.trim() : '';
    String first(Object? preferred, Object? fallback) =>
        text(preferred).isEmpty ? text(fallback) : text(preferred);
    String date(Object? value) {
      final parsed = value is DateTime ? value : DateTime.tryParse(text(value));
      return parsed?.toIso8601String().split('T').first ?? '';
    }

    final firstName = first(savedDriver['firstName'], driver['firstName']);
    final lastName = first(savedDriver['lastName'], driver['lastName']);
    return PartyBReview._({
      'driver_full_name': first(
        savedDriver['fullName'],
        first(driver['fullName'], '$firstName $lastName'),
      ),
      'driver_first_name': firstName,
      'driver_last_name': lastName,
      'driver_address': first(savedDriver['address'], driver['address']),
      'license_number': first(
        savedDriver['licenseNumber'],
        driver['licenseNumber'],
      ),
      'license_issue_date': date(
        savedDriver['licenseIssueDate'] ?? driver['licenseIssueDate'],
      ),
      'nationalId': first(savedDriver['nationalId'], driver['nationalId']),
      'driverPhone': first(savedDriver['phoneNumber'], driver['phoneNumber']),
      'plate_number': first(
        savedVehicle['plateNumber'],
        vehicle['plateNumber'],
      ),
      'brand': first(savedVehicle['brand'], vehicle['brand']),
      'vehicle_type_or_model': first(savedVehicle['model'], vehicle['model']),
      'vin': first(savedVehicle['vin'], vehicle['vin']),
      'ownerName': first(savedVehicle['ownerName'], vehicle['ownerName']),
      'company_name': first(
        savedInsurance['companyName'],
        insurance['companyName'],
      ),
      'insurance_number': first(
        savedInsurance['insuranceNumber'],
        insurance['contractNumber'],
      ),
      'policyHolderName': first(
        savedInsurance['policyHolderName'],
        insurance['insuredFullName'],
      ),
      'policyType': first(
        savedInsurance['policyType'],
        insurance['contractType'],
      ),
      'agency': first(savedInsurance['agency'], insurance['agency']),
      'insured_address': first(
        savedInsurance['insuredAddress'],
        insurance['insuredAddress'],
      ),
      'insurance_valid_from': date(
        savedInsurance['startDate'] ?? insurance['startDate'],
      ),
      'insurance_valid_to': date(
        savedInsurance['endDate'] ?? insurance['endDate'],
      ),
      'coming_from': official.comingFrom,
      'going_to': official.goingTo,
      'apparent_damage': official.apparentDamage,
      'observations': official.observations,
    }, official);
  }
}

class FastifyPartyBReviewScreen extends ConsumerStatefulWidget {
  const FastifyPartyBReviewScreen({
    required this.constatId,
    required this.ownerUid,
    super.key,
  });

  final String constatId;
  final String? ownerUid;

  @override
  ConsumerState<FastifyPartyBReviewScreen> createState() =>
      _FastifyPartyBReviewState();
}

class _FastifyPartyBReviewState
    extends ConsumerState<FastifyPartyBReviewScreen> {
  static const _driverFields = {
    'driver_full_name': 'Nom complet du conducteur',
    'license_number': 'Numéro de permis',
    'driver_first_name': 'Prénom du conducteur',
    'driver_last_name': 'Nom du conducteur',
    'driver_address': 'Adresse du conducteur',
    'license_issue_date': 'Date de délivrance du permis',
    'nationalId': 'CIN / Carte nationale',
    'driverPhone': 'Téléphone du conducteur',
  };
  static const _vehicleFields = {
    'plate_number': 'Immatriculation',
    'brand': 'Marque',
    'vehicle_type_or_model': 'Modèle',
    'vin': 'VIN',
    'ownerName': 'Nom du propriétaire',
  };
  static const _insuranceFields = {
    'insurance_number': 'Numéro de contrat',
    'company_name': 'Compagnie d’assurance',
    'policyHolderName': 'Titulaire du contrat',
    'insurance_valid_from': 'Valide du',
    'insurance_valid_to': 'Valide au',
    'agency': 'Agence',
    'insured_address': 'Adresse de l’assuré',
    'policyType': 'Type de contrat',
  };
  static const _accidentFields = {
    'coming_from': 'Provenance',
    'going_to': 'Destination',
    'apparent_damage': 'Dégâts apparents',
    'observations': 'Observations',
  };
  static const _requiredFields = {
    'driver_full_name',
    'license_number',
    'plate_number',
    'brand',
    'insurance_number',
    'company_name',
  };
  static const _dateFields = {
    'license_issue_date',
    'insurance_valid_from',
    'insurance_valid_to',
  };
  static const _snapshotFields = {
    'nationalId',
    'driverPhone',
    'vin',
    'ownerName',
    'policyHolderName',
    'policyType',
  };

  final _formKey = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{};
  PartyBReview? _review;
  Json? _baseline;
  String? _actor;
  String? _owner;
  String? _message;
  bool _loading = true;
  bool _sending = false;
  bool _outdated = false;
  late Set<String> _circumstances;
  FormPoint? _impact;
  List<FormPoint> _signature = const [];
  Json? _pendingConfirmation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _message = null;
      _outdated = false;
    });
    final backend = ref.read(localBackendProvider);
    final notifier = ref.read(appSessionProvider.notifier);
    final actor = ref.read(appSessionProvider).currentUser.id;
    final owner = widget.ownerUid;
    try {
      if (owner == null ||
          owner == actor ||
          actor.isEmpty ||
          backend.owner != actor) {
        throw const LocalBackendException('Session Partie B requise.');
      }
      final results = await Future.wait<Object?>([
        backend.partyView(owner, widget.constatId),
        notifier.refreshLocalProfiles().then((_) => null),
      ]);
      if (!mounted) return;
      final baseline = results.first as Json;
      final session = ref.read(appSessionProvider);
      final review = PartyBReview.forSession(
        decodeDraft(baseline, owner),
        session,
      );
      if (session.currentUser.id != actor ||
          backend.owner != actor ||
          review == null) {
        throw const LocalBackendException(
          'Ce constat n’attend plus votre confirmation.',
        );
      }
      for (final entry in review.values.entries) {
        _controllers.putIfAbsent(entry.key, TextEditingController.new).text =
            entry.value;
      }
      final pending = backend.pendingPartyBConfirmation(
        owner,
        widget.constatId,
      );
      final pendingForm = pending == null
          ? null
          : requireLocalJson(pending['form']);
      if (pendingForm != null) {
        for (final entry in _controllers.entries) {
          final source = _snapshotFields.contains(entry.key)
              ? pending!
              : pendingForm;
          entry.value.text = source[entry.key] as String? ?? '';
        }
      }
      setState(() {
        _review = review;
        _baseline = baseline;
        _actor = actor;
        _owner = owner;
        _pendingConfirmation = pending;
        _circumstances =
            (pendingForm?['circumstance_ids'] as List?)
                ?.cast<String>()
                .toSet() ??
            review.official.circumstanceIds.toSet();
        _impact = pendingForm?['initial_impact_x'] is num
            ? FormPoint(
                x: (pendingForm!['initial_impact_x'] as num).toDouble(),
                y: (pendingForm['initial_impact_y'] as num).toDouble(),
              )
            : review.official.initialImpact;
        _signature =
            (pendingForm?['signature'] as List?)
                ?.map((point) => FormPoint.fromJson(requireLocalJson(point)))
                .toList() ??
            review.official.signature;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _review = null;
          _message =
              'Impossible de charger le constat et vos profils principaux.';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _alreadySigned => _review?.official.signature.isNotEmpty ?? false;
  bool get _impactRequired => _baseline?['party_b_impact_required'] == true;

  Future<void> _signAndConfirm() async {
    if (_sending || _outdated) return;
    final values = {
      for (final e in _controllers.entries) e.key: e.value.text.trim(),
    };
    if (!_alreadySigned && _pendingConfirmation == null) {
      if (!_formKey.currentState!.validate()) return;
      if (_impactRequired && _impact == null) {
        setState(() => _message = 'Indiquez le point de choc initial B.');
        return;
      }
      final from = values['insurance_valid_from']!;
      final to = values['insurance_valid_to']!;
      if (from.isNotEmpty && to.isNotEmpty && from.compareTo(to) > 0) {
        setState(() => _message = 'Les dates de validité sont inversées.');
        return;
      }
    }
    final backend = ref.read(localBackendProvider);
    setState(() {
      _sending = true;
      _message = null;
    });
    try {
      FocusScope.of(context).unfocus();
      if (_signature.isEmpty) {
        final points = await Navigator.of(context).push<List<FormPoint>>(
          MaterialPageRoute(
            builder: (_) => const SignatureCaptureScreen(
              initialPoints: [],
              validateLabel: 'Signer et confirmer',
            ),
          ),
        );
        if (!mounted || points == null) return;
        _signature = points;
      }
      if (ref.read(appSessionProvider).currentUser.id != _actor ||
          backend.owner != _actor) {
        throw const LocalBackendException('La session a changé.');
      }
      final response = await backend.respondToConstat(
        ownerUid: _owner!,
        constatId: widget.constatId,
        decision: 'accepted',
        confirmation:
            _pendingConfirmation ??
            (_alreadySigned
                ? null
                : {
                    'revision': _baseline!['current_revision'],
                    'version': _baseline!['version'],
                    for (final key in _snapshotFields) key: values[key],
                    'form': {
                      for (final e in values.entries)
                        if (!_snapshotFields.contains(e.key))
                          e.key: _dateFields.contains(e.key) && e.value.isEmpty
                              ? null
                              : e.value,
                      'circumstance_ids': [
                        for (final id in officialCircumstanceIds)
                          if (_circumstances.contains(id)) id,
                      ],
                      if (_impact case final impact?) ...{
                        'initial_impact_x': impact.x,
                        'initial_impact_y': impact.y,
                      },
                      'signature': _signature.map((p) => p.toJson()).toList(),
                    },
                  }),
      );
      if (!mounted) return;
      if (response['approval_status'] != 'accepted') {
        throw const LocalBackendException('La confirmation est indisponible.');
      }
      context.pop(true);
    } on LocalBackendException catch (error) {
      if (!mounted) return;
      setState(() {
        _outdated = error.status == 412;
        if (const {400, 403, 404, 409, 412}.contains(error.status)) {
          _pendingConfirmation = null;
          _signature = _review!.official.signature;
        }
        _message = switch (error.status) {
          412 => 'Le constat a changé. Actualisez-le avant de signer.',
          409 =>
            'La confirmation est bloquée. Vérifiez le contrat et le point de choc B.',
          _ => 'Confirmation indisponible. Réessayez.',
        };
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _fields(Map<String, String> fields) => Column(
    children: [
      for (final e in fields.entries) ...[
        AppTextInput(
          label: e.value,
          hint: _dateFields.contains(e.key) ? 'AAAA-MM-JJ' : null,
          controller: _controllers[e.key],
          readOnly: _alreadySigned || _sending || _signature.isNotEmpty,
          validator: (value) {
            final text = value?.trim() ?? '';
            if (_requiredFields.contains(e.key) && text.isEmpty) {
              return 'Champ requis';
            }
            if (!_dateFields.contains(e.key) || text.isEmpty) return null;
            final parsed = DateTime.tryParse(text);
            return parsed?.toIso8601String().split('T').first == text
                ? null
                : 'Date invalide';
          },
        ),
        const SizedBox(height: 12),
      ],
    ],
  );

  Widget _profileSection(String title, Map<String, String> fields) {
    final missing = <String, String>{};
    final editable = <String, String>{};
    for (final entry in fields.entries) {
      if (_requiredFields.contains(entry.key) &&
          _review!.values[entry.key]!.isEmpty &&
          !_alreadySigned) {
        missing[entry.key] = entry.value;
      } else {
        editable[entry.key] = entry.value;
      }
    }
    return SectionCard(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (missing.isNotEmpty) _fields(missing),
          for (final entry in editable.entries)
            ListenableBuilder(
              listenable: _controllers[entry.key]!,
              builder: (context, _) {
                final value = _controllers[entry.key]!.text.trim();
                return value.isEmpty
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text('${entry.value} · $value'),
                      );
              },
            ),
          if (!_alreadySigned)
            ExpansionTile(
              title: const Text('Modifier'),
              tilePadding: EdgeInsets.zero,
              maintainState: true,
              children: [_fields(editable)],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(appSessionProvider.select((s) => s.currentUser.id));
    return AppPageScaffold(
      title: 'Vérifier mes informations',
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _review == null || uid != _actor
          ? Column(
              children: [
                Text(_message ?? 'Session Partie B requise.'),
                AppButton(label: 'Réessayer', onPressed: _load),
              ],
            )
          : Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Vérifiez les données déjà renseignées et complétez les champs requis.',
                  ),
                  const SizedBox(height: 12),
                  _profileSection('Conducteur', _driverFields),
                  const SizedBox(height: 12),
                  _profileSection('Véhicule et propriétaire', _vehicleFields),
                  const SizedBox(height: 12),
                  _profileSection('Assurance', _insuranceFields),
                  const SizedBox(height: 12),
                  if (_impactRequired &&
                      _review!.official.initialImpact == null &&
                      !_alreadySigned)
                    SectionCard(
                      title: 'Point de choc B requis',
                      child: IgnorePointer(
                        ignoring: _sending || _signature.isNotEmpty,
                        child: _PartyBImpactSelector(
                          value: _impact,
                          onChanged: (point) => setState(() => _impact = point),
                        ),
                      ),
                    ),
                  ExpansionTile(
                    title: const Text('Circonstances et observations B'),
                    children: [
                      if (_review!.official.initialImpact != null ||
                          !_impactRequired)
                        IgnorePointer(
                          ignoring:
                              _alreadySigned ||
                              _sending ||
                              _signature.isNotEmpty,
                          child: _PartyBImpactSelector(
                            value: _impact,
                            onChanged: (point) =>
                                setState(() => _impact = point),
                          ),
                        ),
                      for (final id in officialCircumstanceIds)
                        CheckboxListTile(
                          dense: true,
                          value: _circumstances.contains(id),
                          title: Text(officialCircumstanceLabels[id]!),
                          onChanged:
                              _alreadySigned ||
                                  _sending ||
                                  _signature.isNotEmpty
                              ? null
                              : (checked) => setState(() {
                                  if (checked == true) {
                                    _circumstances.add(id);
                                  } else {
                                    _circumstances.remove(id);
                                  }
                                }),
                        ),
                      _fields(_accidentFields),
                    ],
                  ),
                  if (_message case final message?)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        message,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  AppButton(
                    label: _outdated
                        ? 'Actualiser'
                        : _sending
                        ? 'Confirmation…'
                        : _signature.isEmpty
                        ? 'Signer et confirmer'
                        : 'Confirmer le constat',
                    icon: Icons.draw_outlined,
                    onPressed: _sending
                        ? null
                        : _outdated
                        ? _load
                        : _signAndConfirm,
                  ),
                ],
              ),
            ),
    );
  }
}
