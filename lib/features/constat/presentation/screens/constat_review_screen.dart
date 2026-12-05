import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/models/document_scan.dart';
import '../../../../core/models/official_constat_form.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/insurance_summary_mapper.dart';
import '../../../../core/widgets/app_button.dart';
import '../widgets/cost_estimation_summary.dart';
import '../widgets/reconstruction/reconstruction_canvas.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/section_card.dart';

// screen mte3 review draft
// ywarri kol data eli user 3abbaha 9bal signature w submit
class ConstatReviewScreen extends ConsumerWidget {
  const ConstatReviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // nwatchiw session bech njibou active constat w profiles
    final session = ref.watch(appSessionProvider);

    // constat draft eli user yekhdem 3lih
    final constat = session.activeConstat;
    final official = constat?.officialForm ?? const OfficialConstatForm();
    final reconstructionError = official.reconstructionError;
    void editReconstruction() {
      final origin = GoRouterState.of(context).uri.queryParameters['origine'];
      if (origin == 'reconstitution' && context.canPop()) {
        context.pop();
      } else {
        context.push(
          '${RouteNames.accidentReconstructionPath}?retour=verification',
        );
      }
    }

    // profiles principaux mte3 current user
    final driver = session.mainDriverProfile;
    final vehicle = session.mainVehicleProfile;
    final insurance = session.mainInsuranceProfile;

    // nombre mte3 scans/photos linked bel constat bla duplication
    final linkedScanCount = {
      ...?constat?.photoScanIds,
      ...?constat?.supportingDocumentScanIds,
    }.length;

    // photo scans bech njibou cost estimation data
    final scans = {
      for (final raw in constat?.photoScansSnapshot ?? const [])
        if (DocumentScan.tryFromJson(raw) case final DocumentScan scan)
          scan.id: scan,
      for (final scan in session.scans) scan.id: scan,
    };
    final photoScans = [
      for (final id in constat?.photoScanIds ?? const <String>[])
        if (scans[id] case final DocumentScan scan) scan,
    ];

    final theme = Theme.of(context);

    // true ken dark mode
    final isDark = theme.brightness == Brightness.dark;

    return AppPageScaffold(
      title: 'Vérification',
      subtitle: 'Vérification du brouillon',
      currentStep: 8,
      totalSteps: 9,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: 'Vérification du brouillon',
            icon: Icons.fact_check_outlined,
            child: Text(
              'Relisez le constat et les preuves avant de passer à la signature.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          const SizedBox(height: 16),

          // section mte3 accident info
          SectionCard(
            title: 'Informations accident',
            icon: Icons.place_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewRow(
                  'Date et heure',
                  _formatDateTime(constat?.accidentDateTime),
                ),
                _ReviewRow('Lieu', constat?.accidentLocation ?? '--'),
                _ReviewLongBlock(
                  'Description',
                  constat?.accidentDescription ?? '--',
                ),

                if (constat?.extractedEntities != null &&
                    constat!.extractedEntities!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Détails détectés :',
                    style: theme.textTheme.labelMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: constat.extractedEntities!.map((entity) {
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

          SectionCard(
            title: 'Constat officiel - accident',
            icon: Icons.fact_check_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewRow('Blessés', official.hasInjuries ? 'Oui' : 'Non'),
                _ReviewRow(
                  'Autres dégâts matériels',
                  official.hasOtherMaterialDamage ? 'Oui' : 'Non',
                ),
                _ReviewRow('Témoins', official.witnesses.length.toString()),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _OfficialPartyReview(letter: 'A', party: official.partyA),
          const SizedBox(height: 16),
          _OfficialPartyReview(letter: 'B', party: official.partyB),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Reconstitution de l’accident',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (official.sketch.isNotEmpty)
                  ReconstructionPreview(form: official),
                if (reconstructionError != null) ...[
                  const SizedBox(height: 8),
                  Text(reconstructionError),
                ],
                const SizedBox(height: 8),
                AppButton(
                  label: 'Modifier la reconstitution',
                  icon: Icons.edit_outlined,
                  variant: AppButtonVariant.secondary,
                  onPressed: constat == null ? null : editReconstruction,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Éléments partagés et déclaration complémentaire',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewLongBlock(
                  'Circonstances détaillées',
                  official.complementary.detailedAccidentCircumstances.isEmpty
                      ? '--'
                      : official.complementary.detailedAccidentCircumstances,
                ),
                if (official.hasInjuries)
                  _ReviewRow(
                    'Personnes blessées',
                    official.complementary.injuredPeople.length.toString(),
                  ),
                if (official.hasOtherMaterialDamage)
                  _ReviewLongBlock(
                    'Autres dégâts',
                    official.complementary.otherMaterialDamageDetails,
                  ),
                _ReviewRow(
                  'Police / Garde',
                  official.complementary.policeIntervened ? 'Oui' : 'Non',
                ),
                if (official.complementary.policeIntervened) ...[
                  _ReviewRow(
                    'Type de rapport',
                    [
                      if (official.complementary.hasPoliceReport) 'Police',
                      if (official.complementary.hasGardeNationaleReport)
                        'Garde nationale',
                    ].join(' / '),
                  ),
                  _ReviewRow(
                    'Poste / brigade',
                    official.complementary.authorityStation,
                  ),
                  _ReviewRow(
                    'N° procès-verbal',
                    official.complementary.reportNumber,
                  ),
                ],
                _ReviewRow(
                  'Conducteur habituel',
                  official.complementary.isHabitualDriver == null
                      ? '--'
                      : official.complementary.isHabitualDriver!
                      ? 'Oui'
                      : 'Non',
                ),
                _ReviewRow(
                  'Naissance conducteur',
                  _formatDate(official.complementary.driverDateOfBirth),
                ),
                _ReviewRow(
                  'Employé de l’assuré',
                  official.complementary.isEmployeeOfInsured == null
                      ? '--'
                      : official.complementary.isEmployeeOfInsured!
                      ? 'Oui'
                      : 'Non',
                ),
                _ReviewRow(
                  'Qualité du conducteur',
                  official.complementary.driverCapacity.isEmpty
                      ? '--'
                      : official.complementary.driverCapacity,
                ),
                _ReviewRow(
                  'Garage habituel',
                  official.complementary.usualGarage.isEmpty
                      ? '--'
                      : official.complementary.usualGarage,
                ),
                _ReviewRow(
                  'Motif du trajet',
                  official.complementary.tripPurpose.isEmpty
                      ? '--'
                      : official.complementary.tripPurpose,
                ),
                _ReviewRow(
                  'Lieu d’expertise',
                  official.complementary.expertiseGarage.isEmpty
                      ? '--'
                      : official.complementary.expertiseGarage,
                ),
                _ReviewRow(
                  'Disponibilité expertise',
                  _formatDate(official.complementary.expertiseAvailableAt),
                ),
                if (official.hasOtherMaterialDamage) ...[
                  _ReviewRow(
                    'Propriétaire des biens',
                    official.complementary.otherDamageOwnerName.isEmpty
                        ? '--'
                        : official.complementary.otherDamageOwnerName,
                  ),
                  _ReviewRow(
                    'Adresse du propriétaire',
                    official.complementary.otherDamageOwnerAddress.isEmpty
                        ? '--'
                        : official.complementary.otherDamageOwnerAddress,
                  ),
                ],
                for (final person in official.complementary.injuredPeople)
                  _ReviewLongBlock(
                    'Personne blessée',
                    [
                          '${person['firstName'] ?? ''} ${person['lastName'] ?? person['description'] ?? ''}'
                              .trim(),
                          person['address'],
                          person['injuryDetails'],
                          person['careFacility'],
                        ]
                        .where((value) => value?.toString().isNotEmpty ?? false)
                        .join(' · '),
                  ),
                _ReviewRow(
                  'Déclaration',
                  '${official.complementary.declarationPlace} · ${_formatDate(official.complementary.declarationDate)}',
                ),
                _ReviewRow(
                  'Signature assuré',
                  official.complementary.insuredSignature.isEmpty
                      ? 'Non signée'
                      : 'Signée',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // section mte3 driver info
          SectionCard(
            title: 'Données documentaires conservées (support)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewRow(
                  'Nom complet',
                  (constat?.driverSnapshot?['fullName'] as String?) ??
                      driver?.fullName ??
                      '--',
                ),
                _ReviewRow(
                  'Numéro de permis',
                  (constat?.driverSnapshot?['licenseNumber'] as String?) ??
                      driver?.licenseNumber ??
                      '--',
                ),
                _ReviewRow(
                  'CIN / Carte nationale',
                  (constat?.driverSnapshot?['nationalId'] as String?) ??
                      driver?.nationalId ??
                      '--',
                ),
                _ReviewRow(
                  'Téléphone',
                  (constat?.driverSnapshot?['phoneNumber'] as String?) ??
                      driver?.phoneNumber ??
                      '--',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // section mte3 vehicle info
          SectionCard(
            title: 'Véhicule',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewRow(
                  'Immatriculation',
                  (constat?.vehicleSnapshot?['plateNumber'] as String?) ??
                      vehicle?.plateNumber ??
                      '--',
                ),
                _ReviewRow(
                  'Marque',
                  (constat?.vehicleSnapshot?['brand'] as String?) ??
                      vehicle?.brand ??
                      '--',
                ),
                _ReviewRow(
                  'Modèle',
                  (constat?.vehicleSnapshot?['model'] as String?) ??
                      vehicle?.model ??
                      '--',
                ),
                _ReviewRow(
                  'VIN',
                  (constat?.vehicleSnapshot?['vin'] as String?) ??
                      vehicle?.vin ??
                      '--',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // section mte3 insurance Party A
          SectionCard(
            title: 'Mon assurance (Partie A)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewRow(
                  'Numéro d\'assurance',
                  InsuranceSummaryMapper.contractNumber(
                    constat?.partyAInsuranceSnapshot ??
                        constat?.insuranceSnapshot,
                    fallback: insurance,
                  ),
                ),
                _ReviewRow(
                  'Compagnie',
                  InsuranceSummaryMapper.companyName(
                    constat?.partyAInsuranceSnapshot ??
                        constat?.insuranceSnapshot,
                    fallback: insurance,
                  ),
                ),
                _ReviewRow(
                  'Souscripteur',
                  InsuranceSummaryMapper.insuredFullName(
                    constat?.partyAInsuranceSnapshot ??
                        constat?.insuranceSnapshot,
                    fallback: insurance,
                  ),
                ),
                _ReviewRow(
                  'Type de contrat',
                  InsuranceSummaryMapper.contractType(
                    constat?.partyAInsuranceSnapshot ??
                        constat?.insuranceSnapshot,
                    fallback: insurance,
                  ),
                ),

                // warning ken insurance number mte3 Party A mawjoudch
                if (InsuranceSummaryMapper.contractNumber(
                  constat?.partyAInsuranceSnapshot ??
                      constat?.insuranceSnapshot,
                  fallback: insurance,
                ).isEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.red.shade200),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.red.shade700,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Votre numéro d\'assurance est requis avant la soumission',
                            style: TextStyle(
                              color: Colors.red.shade900,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // section mte3 target insurance Party B ken mawjoud
          if (constat?.partyBTargetInsuranceSnapshot != null) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Assurance autre partie',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ReviewRow(
                    'Numéro d\'assurance',
                    InsuranceSummaryMapper.contractNumber(
                      constat?.partyBTargetInsuranceSnapshot,
                    ),
                  ),
                  _ReviewRow(
                    'Compagnie',
                    InsuranceSummaryMapper.companyName(
                      constat?.partyBTargetInsuranceSnapshot,
                    ),
                  ),
                  _ReviewRow(
                    'Souscripteur',
                    InsuranceSummaryMapper.insuredFullName(
                      constat?.partyBTargetInsuranceSnapshot,
                    ),
                  ),
                  _ReviewRow(
                    'Type de contrat',
                    InsuranceSummaryMapper.contractType(
                      constat?.partyBTargetInsuranceSnapshot,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // section mte3 draft status
          SectionCard(
            title: 'Statut du brouillon',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewRow(
                  'Statut',
                  _statusLabel(constat?.status ?? ConstatStatus.draft),
                ),
                _ReviewRow('Photos / scans liés', linkedScanCount.toString()),
                _ReviewRow(
                  'Dernier scan',
                  session.activeScan?.scanType.value ?? '--',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // cost estimation section — shown only when damage scans carry AI data
          if (CostEstimationSummary.hasData(photoScans)) ...[
            SectionCard(
              title: 'Estimation des dégâts',
              child: CostEstimationSummary(photoScans: photoScans),
            ),
            const SizedBox(height: 16),
          ],

          // section mte3 next action
          SectionCard(
            title: 'Actions',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppButton(
                  label: 'Continuer vers la signature',
                  icon: Icons.arrow_forward_rounded,
                  onPressed: reconstructionError == null
                      ? () => context.push(RouteNames.constatSignaturePath)
                      : null,
                ),
                const SizedBox(height: 12),

                AppButton(
                  label: 'Retour à la reconstitution',
                  icon: Icons.arrow_back_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: constat == null ? null : editReconstruction,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// full-width block for long text fields in review: label on top, value below
class _OfficialPartyReview extends StatelessWidget {
  const _OfficialPartyReview({required this.letter, required this.party});

  final String letter;
  final OfficialPartyForm party;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'Partie / Véhicule $letter',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ReviewRow(
          'Conducteur',
          party.displayDriverName.isEmpty ? '--' : party.displayDriverName,
        ),
        _ReviewRow(
          'Permis',
          party.licenseNumber.isEmpty ? '--' : party.licenseNumber,
        ),
        _ReviewRow(
          'Adresse conducteur',
          party.driverAddress.isEmpty ? '--' : party.driverAddress,
        ),
        _ReviewRow('Permis délivré le', _formatDate(party.licenseIssueDate)),
        _ReviewRow(
          'Assuré',
          '${party.insuredFirstName} ${party.insuredLastName}'.trim().isEmpty
              ? '--'
              : '${party.insuredFirstName} ${party.insuredLastName}'.trim(),
        ),
        _ReviewRow(
          'Téléphone assuré',
          party.insuredPhoneNumber.isEmpty ? '--' : party.insuredPhoneNumber,
        ),
        _ReviewRow(
          'Adresse assuré',
          party.insuredAddress.isEmpty ? '--' : party.insuredAddress,
        ),
        _ReviewRow(
          'Profession assuré',
          party.insuredProfession.isEmpty ? '--' : party.insuredProfession,
        ),
        _ReviewRow(
          'Véhicule',
          '${party.brand} ${party.vehicleTypeOrModel}'.trim().isEmpty
              ? '--'
              : '${party.brand} ${party.vehicleTypeOrModel}'.trim(),
        ),
        _ReviewRow(
          'Immatriculation',
          party.plateNumber.isEmpty ? '--' : party.plateNumber,
        ),
        _ReviewRow(
          'Assurance',
          party.companyName.isEmpty
              ? '--'
              : '${party.companyName} · ${party.insuranceNumber}',
        ),
        _ReviewRow('Trajet', '${party.comingFrom} → ${party.goingTo}'.trim()),
        _ReviewRow(
          'Validité assurance',
          '${_formatDate(party.insuranceValidFrom)} → ${_formatDate(party.insuranceValidTo)}',
        ),
        _ReviewRow(
          'Circonstances cochées',
          party.circumstanceIds.length.toString(),
        ),
        _ReviewRow(
          'Point de choc',
          party.initialImpact == null ? 'Non renseigné' : 'Enregistré',
        ),
        _ReviewLongBlock(
          'Dégâts apparents',
          party.apparentDamage.isEmpty ? '--' : party.apparentDamage,
        ),
        _ReviewLongBlock(
          'Observations',
          party.observations.isEmpty ? '--' : party.observations,
        ),
        _ReviewRow(
          'Signature',
          party.signature.isEmpty ? 'Non signée' : 'Signée',
        ),
      ],
    ),
  );
}

class _ReviewLongBlock extends StatelessWidget {
  const _ReviewLongBlock(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: 4),
          Text(value, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

// row reusable taffichi label w value fi review
class _ReviewRow extends StatelessWidget {
  const _ReviewRow(this.label, this.value);

  // label mte3 field
  final String label;

  // value mte3 field
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // label
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
          const SizedBox(width: 16),

          // value
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

// tformat DateTime l string readable
String _formatDateTime(DateTime? value) {
  if (value == null) return '--';
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  final hour = value.hour.toString().padLeft(2, '0');
  final minute = value.minute.toString().padLeft(2, '0');
  return '${value.year}-$month-$day $hour:$minute';
}

String _formatDate(DateTime? value) {
  if (value == null) return '--';
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year}-$month-$day';
}

// t7awel constat status l label readable
String _statusLabel(ConstatStatus status) {
  return switch (status) {
    ConstatStatus.draft => 'Brouillon',
    ConstatStatus.submitted => 'Soumis',
  };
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
