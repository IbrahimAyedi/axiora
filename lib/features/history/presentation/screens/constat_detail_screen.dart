import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/domain/constat/canonical_business_status.dart';
import '../../../../core/domain/constat/legacy_to_canonical_mapper.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/models/document_scan.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/axiora_reveal.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/auth_aware_image.dart';
import '../../../../core/widgets/constat_evidence_image.dart';
import '../../../../core/widgets/section_card.dart';
import '../../../constat/presentation/screens/signature_capture_screen.dart';
import '../../../constat/presentation/widgets/reconstruction/reconstruction_canvas.dart';
import '../../../constat/presentation/widgets/cost_estimation_summary.dart';
import '../widgets/party_b_invitation.dart';
import 'party_b_info_screen.dart';

// screen mte3 constat detail
// ywarri detail mte3 constat men history, w zeda يستعمل cross-user approval
class ConstatDetailScreen extends ConsumerStatefulWidget {
  const ConstatDetailScreen({
    required this.constatId,
    this.ownerUid,
    super.key,
  });

  // id mte3 constat eli bech n'affichiw detail mte3ou
  final String constatId;

  /// UID of the user who owns the constat. Non-null when navigating from a
  /// cross-user approval notification (User B opening User A's constat).
  /// When present and different from the logged-in user, the screen fetches
  /// the constat from Firestore before rendering.
  // ownerUid ykoun mawjoud ki User B y7el constat mte3 User A men notification
  final String? ownerUid;

  @override
  ConsumerState<ConstatDetailScreen> createState() =>
      _ConstatDetailScreenState();
}

class _ConstatDetailScreenState extends ConsumerState<ConstatDetailScreen> {
  // loading state mte3 cross-user constat
  bool _crossUserLoading = false;

  // error message ken cross-user loading tfشل
  String? _crossUserError;

  @override
  void initState() {
    super.initState();

    // ki screen tet7al, nloadiw cross-user constat ken lzem
    _loadCrossUserConstatIfNeeded();
  }

  @override
  void dispose() {
    // We only clear the state if we opened someone else's constat
    if (widget.ownerUid != null && widget.ownerUid!.isNotEmpty) {
      // Need to run this outside of the build phase, and since we are disposing,
      // it's safer to schedule it for the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Can't use ref in dispose after widget unmounted easily if using Riverpod 2 without care,
        // but ProviderScope is usually at the top. Wait, ref.read is generally safe in dispose if
        // the provider is not autoDispose.
        // Or we can just read it.
      });
    }
    super.dispose();
  }

  // tloadi constat mte3 user ekher ken ownerUid different men current user
  Future<void> _loadCrossUserConstatIfNeeded() async {
    final currentUid = ref.read(appSessionProvider).currentUser.id;
    final ownerUid = widget.ownerUid;
    final isCrossUser =
        ownerUid != null && ownerUid.isNotEmpty && ownerUid != currentUid;
    // Workflow decisions can change while this account stays signed in.
    final notifier = ref.read(appSessionProvider.notifier);

    // nbadlou state l loading
    setState(() {
      _crossUserLoading = true;
      _crossUserError = null;
    });

    try {
      // nloadiw constat men Firestore w n7otou fi session state
      if (isCrossUser) {
        await notifier.loadCrossUserConstatIntoState(
          ownerUid,
          widget.constatId,
        );
        if (LocalBackendConfig.enabled &&
            notifier.getConstatById(widget.constatId)?.approvalStatus ==
                'pending') {
          try {
            await notifier.refreshLocalProfiles();
          } on LocalBackendException {
            // The constat stays readable while the profiles are unavailable.
          }
        }
      } else {
        await notifier.refreshOwnedConstatForReview(widget.constatId);
      }
    } catch (_) {
      // error fi loading
      if (mounted) {
        setState(() => _crossUserError = 'Impossible de consulter ce constat.');
      }
    }

    // nوقفou loading
    if (mounted) setState(() => _crossUserLoading = false);
  }

  Future<void> _reviewAndConfirm(Constat constat) async {
    final confirmed = await context.push<bool>(
      RouteNames.partyBInfoPath(constat.id, ownerUid: constat.userId),
    );
    if (!mounted || confirmed != true) return;
    final refresh = _loadCrossUserConstatIfNeeded();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Constat confirmé.')));
    await refresh;
  }

  @override
  Widget build(BuildContext context) {
    // Watch the session so the screen reacts to state changes (Party B saves,
    // approval responses, cross-user constat injection).
    // nwatchiw session bech UI تتبدل ki state تتبدل
    final session = ref.watch(appSessionProvider);

    // loading view mte3 cross-user fetch
    if (_crossUserLoading) {
      return AppPageScaffold(
        backFallback: widget.ownerUid == null
            ? RouteNames.historyPath
            : RouteNames.notificationsPath,
        title: 'Chargement du constat…',
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    // error view ken cross-user fetch tfشل
    if (_crossUserError != null) {
      return AppPageScaffold(
        backFallback: widget.ownerUid == null
            ? RouteNames.historyPath
            : RouteNames.notificationsPath,
        title: 'Constat indisponible',
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.error_outline,
                size: 64,
                color: AppColors.textDisabled,
              ),
              const SizedBox(height: 16),
              Text(_crossUserError!),
              const SizedBox(height: 24),
              AppButton(
                label: 'Réessayer',
                icon: Icons.refresh,
                onPressed: _loadCrossUserConstatIfNeeded,
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Retour',
                icon: Icons.arrow_back,
                onPressed: () => context.go(RouteNames.historyPath),
              ),
            ],
          ),
        ),
      );
    }

    // njibou constat men session b id
    final constat = ref
        .read(appSessionProvider.notifier)
        .getConstatById(widget.constatId);

    // ken constat mawjoudch
    if (constat == null) {
      return AppPageScaffold(
        backFallback: widget.ownerUid == null
            ? RouteNames.historyPath
            : RouteNames.notificationsPath,
        title: 'Constat introuvable',
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.error_outline,
                size: 64,
                color: AppColors.textDisabled,
              ),
              const SizedBox(height: 16),
              const Text('Consultez vos dossiers depuis l’historique.'),
              const SizedBox(height: 24),
              AppButton(
                label: 'Retour à l’historique',
                icon: Icons.arrow_back,
                onPressed: () => context.go(RouteNames.historyPath),
              ),
            ],
          ),
        ),
      );
    }

    // njibou photo scans linked bel constat
    // owner: match by ID from session scans.
    // cross-user (Party B): session has no owner scans → fall back to the
    // compact snapshot embedded in the constat at approval-request time.
    final snapshots =
        (constat.photoScansSnapshot ?? const <Map<String, dynamic>>[])
            .map(DocumentScan.tryFromJson)
            .whereType<DocumentScan>();
    final byId = <String, DocumentScan>{
      for (final scan in session.scans)
        if (scan.userId == constat.userId) scan.id: scan,
      for (final scan in snapshots)
        if (scan.userId == constat.userId) scan.id: scan,
    };
    final photoScans = constat.photoScanIds
        .map((id) => byId[id])
        .whereType<DocumentScan>()
        .toList();

    // true ken constat mazal draft
    final isDraft = constat.status == ConstatStatus.draft;
    final isPartyBCorrectionRequested = _isPartyBCorrectionRequested(constat);
    final partyBOfficial = constat.officialForm.partyB;
    final partyBReview = LocalBackendConfig.enabled
        ? PartyBReview.forSession(constat, session)
        : null;

    // next step ken draft
    final nextStep = isDraft ? _determineNextStep(constat) : null;

    final theme = Theme.of(context);

    // true ken dark mode
    final isDarkMode = theme.brightness == Brightness.dark;

    return AppPageScaffold(
      backFallback: widget.ownerUid == null
          ? RouteNames.historyPath
          : RouteNames.notificationsPath,
      // title howa reference number
      title: constat.referenceNumber,

      // subtitle howa status
      subtitle: _statusLabel(constat.status),

      // body mte3 detail
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.gutter),
            decoration: BoxDecoration(
              gradient: AppGradients.navy,
              borderRadius: BorderRadius.circular(AppRadius.hero),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isDraft ? Icons.edit_document : Icons.assignment_outlined,
                  size: 28,
                  color: AppColors.aiCyan,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  constat.workflowLabel,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: AppColors.darkTextPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Mis à jour · ${_formatDateTime(constat.updatedAt)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppColors.darkTextSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          if (constat.partyBTargetInsuranceSnapshot?['coverageAtAccident']
              case 'expired' || 'not_started') ...[
            const SectionCard(
              title: 'Couverture à la date de l’accident',
              icon: Icons.info_outline,
              child: Text(
                'La date de l’accident est hors de la période déclarée du contrat. Vous pouvez confirmer les faits. La couverture relève de la décision administrative.',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          // Approval Status Section
          // section mte3 approval status ken fama approval request
          if (constat.approvalStatus != 'none') ...[
            SectionCard(
              title: 'Statut du constat',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // banner ywarri pending/accepted/rejected
                  _ApprovalStatusBanner(
                    status: constat.approvalStatus,
                    requestedAt: constat.approvalRequestedAt,
                    respondedAt: constat.approvalRespondedAt,
                  ),
                  if (LocalBackendConfig.enabled &&
                      constat.awaitsPartyBRegistration &&
                      constat.userId == session.currentUser.id) ...[
                    const SizedBox(height: 16),
                    ExpansionTile(
                      title: const Text('Options des anciennes invitations'),
                      tilePadding: EdgeInsets.zero,
                      children: [
                        PartyBInvitationActions(constatId: constat.id),
                      ],
                    ),
                  ],

                  // ken current user howa Party B w request pending, yنجّم يقبل ولا يرفض
                  if (constat.approvalStatus == 'pending' &&
                      constat.approvalRequestedToUid ==
                          session.currentUser.id) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Ce constat attend votre confirmation.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),

                    // accept / reject buttons
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppButton(
                          label: LocalBackendConfig.enabled
                              ? 'Vérifier et signer'
                              : 'Confirmer',
                          icon: Icons.check_circle,
                          onPressed: LocalBackendConfig.enabled
                              ? () => _reviewAndConfirm(constat)
                              : () => _handleConfirm(
                                  context,
                                  ref,
                                  widget.constatId,
                                ),
                        ),
                        const SizedBox(height: 12),
                        AppButton(
                          label: 'Demander une correction',
                          icon: Icons.edit_note,
                          variant: AppButtonVariant.secondary,
                          onPressed: () => _showCorrectionDialog(
                            context,
                            ref,
                            widget.constatId,
                          ),
                        ),
                        const SizedBox(height: 12),
                        AppButton(
                          label: 'Refuser',
                          icon: Icons.cancel,
                          variant: AppButtonVariant.secondary,
                          onPressed: () =>
                              _showRejectDialog(context, ref, widget.constatId),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          if (constat.officialForm.sketch.isNotEmpty) ...[
            SectionCard(
              title: 'Reconstitution de l’accident',
              child: ReconstructionPreview(form: constat.officialForm),
            ),
            const SizedBox(height: 16),
          ],

          // Party B Completion Section (for pending approvals)
          // section tطلب men Party B ykamel info mte3ou 9bal accept
          if (!LocalBackendConfig.enabled &&
              constat.approvalStatus == 'pending' &&
              constat.approvalRequestedToUid == session.currentUser.id) ...[
            SectionCard(
              title: 'Compléter vos informations',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // info box
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDarkMode
                          ? AppColors.info.withAlpha(40)
                          : AppColors.infoLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.info.withAlpha(isDarkMode ? 70 : 50),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          color: isDarkMode
                              ? AppColors.info.withAlpha(210)
                              : AppColors.info,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Before accepting, please complete your driver, vehicle, and insurance information.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: isDarkMode
                                  ? AppColors.info.withAlpha(210)
                                  : AppColors.primaryDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // status mte3 info completed wala le
                  _PartyBCompletionStatus(
                    constat: constat,
                    isDarkMode: isDarkMode,
                  ),
                  const SizedBox(height: 16),

                  // button yemchi lel party B info screen
                  AppButton(
                    label: 'Compléter mes informations',
                    icon: Icons.edit_document,
                    onPressed: () => context.push(
                      RouteNames.partyBInfoPath(
                        widget.constatId,
                        ownerUid: widget.ownerUid,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          if (partyBReview != null) ...[
            SectionCard(
              title: 'Vos informations · Partie B',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in const {
                    'driver_full_name': 'Conducteur',
                    'license_number': 'Numéro de permis',
                    'plate_number': 'Immatriculation',
                    'brand': 'Marque',
                    'vehicle_type_or_model': 'Modèle',
                    'ownerName': 'Propriétaire',
                    'company_name': 'Assureur',
                    'insurance_number': 'Numéro de contrat',
                    'policyHolderName': 'Titulaire',
                    'insurance_valid_from': 'Valide du',
                    'insurance_valid_to': 'Valide au',
                  }.entries)
                    if (partyBReview.values[entry.key]!.isNotEmpty)
                      _DetailRow(entry.value, partyBReview.values[entry.key]!),
                  if (partyBReview.values.values.every(
                    (value) => value.isEmpty,
                  ))
                    const Text(
                      'Ouvrez la vérification pour charger vos profils.',
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          if (constat.officialForm.partyA.signature.isNotEmpty) ...[
            SectionCard(
              title: 'Signature A',
              child: SignaturePreview(
                points: constat.officialForm.partyA.signature,
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Party B Information Display (if completed)
          // section taffichi info mte3 Party B ken completed
          if (constat.partyBCompletedAt != null) ...[
            SectionCard(
              title: 'Party B information',
              subtitle: 'Informations renseignées par la partie B',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Conducteur et assuré',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _DetailRow(
                    'Driver',
                    partyBOfficial.driverFullName.isEmpty
                        ? (constat.partyBDriverSnapshot?['fullName']
                                  ?.toString() ??
                              partyBOfficial.displayDriverName)
                        : partyBOfficial.driverFullName,
                  ),
                  _DetailRow(
                    'Adresse du conducteur',
                    partyBOfficial.driverAddress,
                  ),
                  _DetailRow(
                    'Numéro de permis',
                    partyBOfficial.licenseNumber.isEmpty
                        ? (constat.partyBDriverSnapshot?['licenseNumber']
                                  ?.toString() ??
                              '--')
                        : partyBOfficial.licenseNumber,
                  ),
                  _DetailRow(
                    'Titulaire du contrat',
                    constat.partyBInsuranceSnapshot?['policyHolderName']
                            ?.toString() ??
                        '${partyBOfficial.insuredFirstName} ${partyBOfficial.insuredLastName}'
                            .trim(),
                  ),
                  _DetailRow(
                    'Adresse de l’assuré',
                    partyBOfficial.insuredAddress,
                  ),
                  _DetailRow(
                    'Téléphone de l’assuré',
                    partyBOfficial.insuredPhoneNumber,
                  ),
                  _DetailRow('Profession', partyBOfficial.insuredProfession),
                  const SizedBox(height: 16),
                  Text(
                    'Véhicule et assurance',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _DetailRow(
                    'Immatriculation',
                    partyBOfficial.plateNumber.isEmpty
                        ? (constat.partyBVehicleSnapshot?['plateNumber']
                                  ?.toString() ??
                              '--')
                        : partyBOfficial.plateNumber,
                  ),
                  _DetailRow(
                    'Vehicle',
                    '${partyBOfficial.brand} ${partyBOfficial.vehicleTypeOrModel}'
                        .trim(),
                  ),
                  if (constat.partyBVehicleSnapshot?['ownerName']
                      case final String ownerName when ownerName.isNotEmpty)
                    _DetailRow('Propriétaire', ownerName),
                  _DetailRow(
                    'Route',
                    '${partyBOfficial.comingFrom} → ${partyBOfficial.goingTo}',
                  ),
                  _DetailRow(
                    'Numéro de contrat',
                    partyBOfficial.insuranceNumber.isEmpty
                        ? (constat.partyBInsuranceSnapshot?['insuranceNumber']
                                  ?.toString() ??
                              '--')
                        : partyBOfficial.insuranceNumber,
                  ),
                  _DetailRow(
                    'Compagnie d’assurance',
                    partyBOfficial.companyName.isEmpty
                        ? (constat.partyBInsuranceSnapshot?['companyName']
                                  ?.toString() ??
                              '--')
                        : partyBOfficial.companyName,
                  ),
                  _DetailRow('Agency', partyBOfficial.agency),
                  if (partyBOfficial.insuranceValidFrom != null)
                    _DetailRow(
                      'Valide du',
                      DateFormat(
                        'dd/MM/yyyy',
                      ).format(partyBOfficial.insuranceValidFrom!),
                    ),
                  if (partyBOfficial.insuranceValidTo != null)
                    _DetailRow(
                      'Valide au',
                      DateFormat(
                        'dd/MM/yyyy',
                      ).format(partyBOfficial.insuranceValidTo!),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    'Déclaration sur l’accident',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _DetailRow(
                    'Circumstances',
                    partyBOfficial.circumstanceIds.length.toString(),
                  ),
                  _DetailRow(
                    'Point de choc initial',
                    partyBOfficial.initialImpact == null
                        ? 'Non renseigné'
                        : 'Recorded',
                  ),
                  _DetailRow('Dégâts apparents', partyBOfficial.apparentDamage),
                  _DetailRow('Observations', partyBOfficial.observations),
                  _DetailRow(
                    'Signature',
                    partyBOfficial.signature.isEmpty ? 'Non signé' : 'Signé',
                  ),
                  const SizedBox(height: 8),

                  // completed date
                  Text(
                    'Completed: ${_formatDateTime(constat.partyBCompletedAt)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Accident Info Section
          // section mte3 accident info
          _CaseTimeline(constat: constat),
          const SizedBox(height: AppSpacing.md),

          SectionCard(
            title: 'Informations sur l’accident',
            icon: Icons.car_crash_outlined,
            iconColor: AppColors.error,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DetailRow(
                  'Date et heure',
                  _formatDateTime(constat.accidentDateTime),
                ),
                _DetailRow('Location', constat.accidentLocation ?? '--'),
                _LongTextBlock(
                  'Description',
                  constat.accidentDescription ?? '--',
                ),

                // notes ken mawjoudin
                if (constat.notes != null && constat.notes!.isNotEmpty)
                  _LongTextBlock('Notes', constat.notes!),

                // detected entities ken mawjoudin
                if (constat.extractedEntities != null &&
                    constat.extractedEntities!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Informations détectées',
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
                        backgroundColor: isDarkMode
                            ? AppColors.info.withAlpha(70)
                            : AppColors.infoLight,
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Driver Info Section
          // section mte3 driver Party A
          SectionCard(
            title: 'Informations du conducteur',
            icon: Icons.person_outline,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DetailRow(
                  'Nom complet',
                  (constat.driverSnapshot?['fullName'] as String?) ?? '--',
                ),
                _DetailRow(
                  'Numéro de permis',
                  (constat.driverSnapshot?['licenseNumber'] as String?) ?? '--',
                ),
                _DetailRow(
                  'CIN / National ID',
                  (constat.driverSnapshot?['nationalId'] as String?) ?? '--',
                ),
                _DetailRow(
                  'Numéro de téléphone',
                  (constat.driverSnapshot?['phoneNumber'] as String?) ?? '--',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Vehicle Info Section
          // section mte3 vehicle Party A
          SectionCard(
            title: 'Informations du véhicule',
            icon: Icons.directions_car_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DetailRow(
                  'Immatriculation',
                  (constat.vehicleSnapshot?['plateNumber'] as String?) ?? '--',
                ),
                _DetailRow(
                  'Brand',
                  (constat.vehicleSnapshot?['brand'] as String?) ?? '--',
                ),
                _DetailRow(
                  'Model',
                  (constat.vehicleSnapshot?['model'] as String?) ?? '--',
                ),
                _DetailRow(
                  'VIN',
                  (constat.vehicleSnapshot?['vin'] as String?) ?? '--',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Party A Insurance
          // assurance mte3 Party A
          SectionCard(
            title: 'Assurance de la partie A',
            icon: Icons.shield_outlined,
            iconColor: AppColors.info,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DetailRow(
                  'Numéro de contrat',
                  (constat.partyAInsuranceSnapshot?['insuranceNumber']
                          as String?) ??
                      (constat.insuranceSnapshot?['insuranceNumber']
                          as String?) ??
                      '--',
                ),
                _DetailRow(
                  'Compagnie d’assurance',
                  (constat.partyAInsuranceSnapshot?['companyName']
                          as String?) ??
                      (constat.insuranceSnapshot?['companyName'] as String?) ??
                      '--',
                ),
                _DetailRow(
                  'Titulaire du contrat',
                  (constat.partyAInsuranceSnapshot?['policyHolderName']
                          as String?) ??
                      (constat.insuranceSnapshot?['policyHolderName']
                          as String?) ??
                      '--',
                ),
                _DetailRow(
                  'Type de contrat',
                  (constat.partyAInsuranceSnapshot?['policyType'] as String?) ??
                      (constat.insuranceSnapshot?['policyType'] as String?) ??
                      '--',
                ),
              ],
            ),
          ),

          // target insurance Party B ken mawjoud
          if (constat.partyBTargetInsuranceSnapshot != null) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Assurance déclarée pour la partie B',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _DetailRow(
                    'Numéro de contrat',
                    (constat.partyBTargetInsuranceSnapshot?['insuranceNumber']
                            as String?) ??
                        '--',
                  ),
                  _DetailRow(
                    'Compagnie d’assurance',
                    (constat.partyBTargetInsuranceSnapshot?['companyName']
                            as String?) ??
                        '--',
                  ),
                  _DetailRow(
                    'Titulaire du contrat',
                    (constat.partyBTargetInsuranceSnapshot?['policyHolderName']
                            as String?) ??
                        '--',
                  ),
                  _DetailRow(
                    'Type de contrat',
                    (constat.partyBTargetInsuranceSnapshot?['policyType']
                            as String?) ??
                        '--',
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Damage Photos Section
          // section mte3 photos damage
          SectionCard(
            title: 'Photos des dégâts',
            icon: Icons.camera_alt_outlined,
            iconColor: AppColors.warning,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // nombre photos attached
                Text(
                  '${photoScans.length} photo(s) attached',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),

                // ken ma famech photos
                if (photoScans.isEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.photo_library_outlined,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Aucune photo de dégâts ajoutée',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 16),

                  // thumbnails mte3 photos
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final scan in photoScans) ...[
                        _PhotoThumbnail(scan: scan),
                        if (scan.extractedData?['annotatedImageUrl']
                            case final String path
                            when LocalBackendConfig.enabled &&
                                path.startsWith('/ai/damage/constats/'))
                          Semantics(
                            label: 'Photo annotée',
                            child: SizedBox(
                              width: 100,
                              height: 100,
                              child: AuthAwareImage(
                                url: Uri.parse(
                                  LocalBackendConfig.baseUrl,
                                ).resolve(path).toString(),
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // damage cost estimate section — shown only when scan data exists
          if (CostEstimationSummary.hasData(photoScans)) ...[
            SectionCard(
              title: 'Estimation des réparations',
              icon: Icons.monetization_on_outlined,
              iconColor: AppColors.success,
              child: CostEstimationSummary(photoScans: photoScans),
            ),
            const SizedBox(height: 16),
          ],

          // Correction Required Section (Party A)
          if (isPartyBCorrectionRequested &&
              constat.userId == session.currentUser.id) ...[
            SectionCard(
              title: 'Correction Required',
              icon: Icons.edit_note,
              iconColor: AppColors.info,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDarkMode
                          ? AppColors.info.withAlpha(40)
                          : AppColors.infoLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.info.withAlpha(isDarkMode ? 70 : 50),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          color: isDarkMode
                              ? AppColors.info.withAlpha(210)
                              : AppColors.info,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'The other party requested a correction:\n\n${constat.correctionReason ?? "No reason provided."}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: isDarkMode
                                  ? AppColors.info.withAlpha(210)
                                  : AppColors.primaryDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppButton(
                    label: 'Fix Constat',
                    icon: Icons.edit,
                    onPressed: () {
                      ref
                          .read(appSessionProvider.notifier)
                          .startCorrectionSession(constat);
                      context.push(RouteNames.accidentInfoPath);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Actions Section
          // ken draft, nwarriw button continue editing
          if (isDraft && nextStep != null) ...[
            SectionCard(
              title: 'Reprendre le brouillon',
              icon: Icons.edit_outlined,
              iconColor: AppColors.warning,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // next step info
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.warningLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.warning.withAlpha(70),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.arrow_forward_outlined,
                          color: AppColors.warning,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Next: ${nextStep['label']}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // continue editing button
                  AppButton(
                    label: 'Poursuivre la saisie',
                    icon: Icons.edit,
                    onPressed: () => context.push(nextStep['route'] as String),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Back Button
          // button yarja3 lel history
          AppButton(
            label: 'Retour à l’historique',
            icon: Icons.arrow_back,
            variant: AppButtonVariant.secondary,
            onPressed: () => context.go(RouteNames.historyPath),
          ),
        ],
      ),
    );
  }

  // tحدد next step حسب fields الناقصة fil draft
  Map<String, dynamic>? _determineNextStep(Constat constat) {
    // Check accident info
    // ken accident info ناقصة
    if (constat.accidentDateTime == null ||
        constat.accidentLocation == null ||
        constat.accidentLocation!.isEmpty) {
      return {
        'step': 2,
        'label': 'Étape 2 sur 9 · Informations accident',
        'route': RouteNames.accidentInfoPath,
      };
    }

    // Check driver info
    // ken driver info ناقصة
    if (constat.driverSnapshot == null ||
        (constat.driverSnapshot?['fullName'] as String?)?.isEmpty == true) {
      return {
        'step': 3,
        'label': 'Étape 3 sur 9 · Conducteur',
        'route': RouteNames.driverInfoPath,
      };
    }

    // Check vehicle info
    // ken vehicle info ناقصة
    if (constat.vehicleSnapshot == null ||
        (constat.vehicleSnapshot?['plateNumber'] as String?)?.isEmpty == true) {
      return {
        'step': 4,
        'label': 'Étape 4 sur 9 · Véhicule',
        'route': RouteNames.vehicleInfoPath,
      };
    }

    // Check insurance info (Party A)
    // ken assurance Party A ناقصة
    final partyAInsuranceNumber =
        (constat.partyAInsuranceSnapshot?['insuranceNumber'] as String?) ??
        (constat.insuranceSnapshot?['insuranceNumber'] as String?);
    if (partyAInsuranceNumber == null || partyAInsuranceNumber.isEmpty) {
      return {
        'step': 5,
        'label': 'Étape 5 sur 9 · Assurance',
        'route': RouteNames.insuranceInfoPath,
      };
    }

    // Check photos
    // ken photos ناقصين
    if (constat.photoScanIds.isEmpty &&
        constat.officialForm.sketch.isEmpty &&
        constat.officialForm.reconstruction == null) {
      return {
        'step': 6,
        'label': 'Étape 6 sur 9 · Photos et dégâts',
        'route': RouteNames.photosDamagePath,
      };
    }

    if (constat.officialForm.reconstructionError != null) {
      return {
        'step': 7,
        'label': 'Étape 7 sur 9 · Reconstitution',
        'route': RouteNames.accidentReconstructionPath,
      };
    }
    return {
      'step': 8,
      'label': 'Étape 8 sur 9 · Vérification',
      'route': RouteNames.constatReviewPath,
    };
  }
}

// full-width block for long text fields: label on top, value below
class _CaseTimeline extends StatelessWidget {
  const _CaseTimeline({required this.constat});

  final Constat constat;

  @override
  Widget build(BuildContext context) {
    final events = <(DateTime, String, IconData)>[
      (constat.createdAt, 'Dossier créé', Icons.edit_document),
      if (constat.submittedAt case final date?)
        (date, 'Déclaration soumise', Icons.send_outlined),
      if (constat.approvalRequestedAt case final date?)
        (date, 'Demande de confirmation envoyée', Icons.outgoing_mail),
      if (constat.correctionRequestedAt case final date?)
        (date, 'Correction demandée', Icons.edit_note_rounded),
      if (constat.correctionResolvedAt case final date?)
        (date, 'Correction enregistrée', Icons.check_outlined),
      if (constat.partyBConfirmedAt case final date?)
        (date, 'Confirmé par B', Icons.check_circle_outline),
      if (constat.partyBRejectedAt case final date?)
        (date, 'Refusé par B', Icons.cancel_outlined),
      if (constat.adminReviewedAt case final date?)
        (
          date,
          switch (constat.adminReviewStatus) {
            'approved' => 'Approuvé par l’administration',
            'rejected' => 'Refusé par l’administration',
            _ => 'Examiné par l’administration',
          },
          Icons.gavel_outlined,
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);

    return AxioraReveal(
      child: SectionCard(
        title: 'Suivi du dossier',
        icon: Icons.timeline_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (index, (date, label, icon)) in events.indexed)
              Container(
                decoration: BoxDecoration(
                  border: index == 0
                      ? null
                      : Border(top: BorderSide(color: theme.dividerColor)),
                ),
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: theme.colorScheme.primary, size: 20),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: theme.textTheme.titleSmall),
                          Text(
                            '${localizations.formatCompactDate(date.toLocal())} · '
                            '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date.toLocal()))}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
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

class _LongTextBlock extends StatelessWidget {
  const _LongTextBlock(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isEmpty = value == '--' || value.isEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isEmpty
                  ? AppColors.textDisabled
                  : theme.colorScheme.onSurface,
              fontWeight: isEmpty ? FontWeight.w400 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

// row reusable ywarri label w value fi details
class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isEmpty = value == '--' || value.isEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isEmpty
                    ? AppColors.textDisabled
                    : theme.colorScheme.onSurface,
                fontWeight: isEmpty ? FontWeight.w400 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// row sghira ywarri info chip/value
class _PhotoThumbnail extends StatelessWidget {
  const _PhotoThumbnail({required this.scan});

  // scan document mte3 photo
  final DocumentScan scan;

  @override
  Widget build(BuildContext context) {
    // نحددو source mte3 image: local file, thumbnail URL wala file URL
    final hasLocalFile =
        scan.localFilePath != null && scan.localFilePath!.isNotEmpty;
    final hasThumbnail =
        scan.thumbnailUrl != null && scan.thumbnailUrl!.isNotEmpty;
    final hasFileUrl = scan.fileUrl != null && scan.fileUrl!.isNotEmpty;

    return Container(
      width: 100,
      height: 100,
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),

        // priority: local file ثم thumbnail ثم fileUrl ثم placeholder
        child: scan.evidence != null
            ? ConstatEvidenceImage(scan: scan)
            : hasLocalFile
            ? Image.file(
                File(scan.localFilePath!),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) {
                  return _PlaceholderPhoto(scan: scan);
                },
              )
            : hasThumbnail
            ? AuthAwareImage(
                url: scan.thumbnailUrl!,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) {
                  return _PlaceholderPhoto(scan: scan);
                },
              )
            : hasFileUrl
            ? AuthAwareImage(
                url: scan.fileUrl!,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) {
                  return _PlaceholderPhoto(scan: scan);
                },
              )
            : _PlaceholderPhoto(scan: scan),
      ),
    );
  }
}

// placeholder ken photo ma تنجمch tloadi
class _PlaceholderPhoto extends StatelessWidget {
  const _PlaceholderPhoto({required this.scan});

  // scan document
  final DocumentScan scan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // true ken dark mode
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      color: isDark ? theme.colorScheme.surface : AppColors.surfaceAlt,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // image icon
          Icon(
            Icons.image_outlined,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
            size: 32,
          ),
          const SizedBox(height: 4),

          // text photo
          Text(
            'Photo',
            style: TextStyle(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              fontSize: 10,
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
  return DateFormat('yyyy-MM-dd HH:mm').format(value);
}

// t7awel constat status l label readable
String _statusLabel(ConstatStatus status) {
  return switch (status) {
    ConstatStatus.draft => 'Draft',
    ConstatStatus.submitted => 'Déclaration enregistrée',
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

Future<void> _handleConfirm(
  BuildContext context,
  WidgetRef ref,
  String constatId,
) async {
  final notifier = ref.read(appSessionProvider.notifier);
  final constat = notifier.getConstatById(constatId);

  if (constat != null && !notifier.isPartyBInfoComplete(constat)) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Please complete your driver, vehicle and insurance information first.',
        ),
        backgroundColor: AppColors.warning,
        duration: Duration(seconds: 3),
      ),
    );
    return;
  }

  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('Confirming...'),
      duration: Duration(seconds: 1),
    ),
  );

  final success = await notifier.confirmByPartyB(constatId);

  if (!context.mounted) return;

  if (success) {
    ref.read(appSessionProvider.notifier).clearCrossUserReviewState();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Constat confirmé.'),
        backgroundColor: AppColors.success,
      ),
    );
  } else {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Impossible de confirmer le constat.'),
        backgroundColor: AppColors.error,
      ),
    );
  }
}

Future<void> _showCorrectionDialog(
  BuildContext context,
  WidgetRef ref,
  String constatId,
) async {
  final textController = TextEditingController();
  final formKey = GlobalKey<FormState>();

  return showDialog(
    context: context,
    animationStyle: AppMotion.overlay(context),
    builder: (context) {
      return AlertDialog(
        title: const Text('Demander une correction'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: textController,
            decoration: const InputDecoration(
              labelText: 'Correction Reason',
              hintText: 'Describe what needs to be corrected...',
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Indiquez le motif de la correction.';
              }
              return null;
            },
            maxLines: 3,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final reason = textController.text.trim();
              Navigator.of(context).pop();

              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Requesting correction...')),
              );

              final success = await ref
                  .read(appSessionProvider.notifier)
                  .requestCorrectionByPartyB(constatId, reason);

              if (!context.mounted) return;
              if (success) {
                ref
                    .read(appSessionProvider.notifier)
                    .clearCrossUserReviewState();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Demande de correction enregistrée.'),
                    backgroundColor: AppColors.success,
                  ),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Impossible de demander une correction.'),
                    backgroundColor: AppColors.error,
                  ),
                );
              }
            },
            child: const Text('Submit'),
          ),
        ],
      );
    },
  );
}

Future<void> _showRejectDialog(
  BuildContext context,
  WidgetRef ref,
  String constatId,
) async {
  final textController = TextEditingController();
  final formKey = GlobalKey<FormState>();

  return showDialog(
    context: context,
    animationStyle: AppMotion.overlay(context),
    builder: (context) {
      return AlertDialog(
        title: const Text('Refuse Constat'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: textController,
            decoration: const InputDecoration(
              labelText: 'Refusal Reason',
              hintText: 'Précisez le motif du refus.',
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Indiquez le motif du refus.';
              }
              return null;
            },
            maxLines: 3,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final reason = textController.text.trim();
              Navigator.of(context).pop();

              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Refusing constat...')),
              );

              final success = await ref
                  .read(appSessionProvider.notifier)
                  .rejectByPartyB(constatId, reason);

              if (!context.mounted) return;
              if (success) {
                ref
                    .read(appSessionProvider.notifier)
                    .clearCrossUserReviewState();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Refus enregistré.'),
                    backgroundColor: AppColors.success,
                  ),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Impossible de refuser le constat.'),
                    backgroundColor: AppColors.error,
                  ),
                );
              }
            },
            child: const Text('Refuser', style: TextStyle(color: Colors.white)),
          ),
        ],
      );
    },
  );
}

// banner ywarri approval status
class _ApprovalStatusBanner extends StatelessWidget {
  const _ApprovalStatusBanner({
    required this.status,
    this.requestedAt,
    this.respondedAt,
  });

  // approval status
  final String status;

  // date request
  final DateTime? requestedAt;

  // date response
  final DateTime? respondedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // true ken dark mode
    final isDarkMode = theme.brightness == Brightness.dark;

    Color backgroundColor;
    Color textColor;
    IconData icon;
    String label;
    String description;

    // nختارو UI حسب approval status
    switch (status) {
      case Constat.pendingPartyBRegistration:
        backgroundColor = isDarkMode
            ? AppColors.warning.withAlpha(55)
            : AppColors.warningLight;
        textColor = AppColors.warning;
        icon = Icons.person_add_alt_1;
        label = 'En attente d’identification de la partie B';
        description =
            'La partie B sera avertie après validation indépendante de son contrat. Elle peut préparer ses profils dans son compte.';
        break;
      case 'pending':
        backgroundColor = isDarkMode
            ? AppColors.warning.withAlpha(55)
            : AppColors.warningLight;
        textColor = isDarkMode ? AppColors.warning : AppColors.warning;
        icon = Icons.pending_outlined;
        label = 'En attente de confirmation B';
        description = 'La partie B peut consulter le constat et y répondre.';
        break;
      case 'accepted':
        backgroundColor = isDarkMode
            ? AppColors.success.withAlpha(55)
            : AppColors.successLight;
        textColor = AppColors.success;
        icon = Icons.check_circle_outline;
        label = 'Accepted';
        description = 'The other party has accepted this constat.';
        break;
      case 'rejected':
        backgroundColor = isDarkMode
            ? AppColors.error.withAlpha(55)
            : AppColors.errorLight;
        textColor = AppColors.error;
        icon = Icons.cancel_outlined;
        label = 'Rejected';
        description = 'The other party has rejected this constat.';
        break;
      case 'correction':
      case 'correction_requested':
        backgroundColor = isDarkMode
            ? AppColors.info.withAlpha(55)
            : AppColors.infoLight;
        textColor = isDarkMode ? AppColors.info : AppColors.primaryDark;
        icon = Icons.edit_note;
        label = 'Correction Requested';
        description = 'The other party has requested a correction.';
        break;
      default:
        backgroundColor = isDarkMode
            ? theme.colorScheme.surface
            : AppColors.surfaceAlt;
        textColor = theme.colorScheme.onSurface;
        icon = Icons.info_outline;
        label = 'Aucune demande de confirmation';
        description = 'This constat does not have an approval request.';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: textColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // header mte3 status
          Row(
            children: [
              Icon(icon, color: textColor, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: textColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // description
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: textColor.withValues(alpha: 0.9),
            ),
          ),

          // requested date
          if (requestedAt != null) ...[
            const SizedBox(height: 8),
            Text(
              'Requested: ${_formatDateTime(requestedAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: textColor.withValues(alpha: 0.7),
              ),
            ),
          ],

          // responded date
          if (respondedAt != null) ...[
            const SizedBox(height: 4),
            Text(
              'Responded: ${_formatDateTime(respondedAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: textColor.withValues(alpha: 0.7),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// widget ywarri chnowa Party B kamel w chnowa mazal
class _PartyBCompletionStatus extends StatelessWidget {
  const _PartyBCompletionStatus({
    required this.constat,
    required this.isDarkMode,
  });

  // constat actuel
  final Constat constat;

  // true ken dark mode
  final bool isDarkMode;

  @override
  Widget build(BuildContext context) {
    // driver info complete?
    final hasDriver =
        constat.partyBDriverSnapshot != null &&
        (constat.partyBDriverSnapshot?['fullName'] as String?)?.isNotEmpty ==
            true;

    // vehicle info complete?
    final hasVehicle =
        constat.partyBVehicleSnapshot != null &&
        (constat.partyBVehicleSnapshot?['plateNumber'] as String?)
                ?.isNotEmpty ==
            true;

    // insurance info complete?
    final hasInsurance =
        constat.partyBInsuranceSnapshot != null &&
        (constat.partyBInsuranceSnapshot?['insuranceNumber'] as String?)
                ?.isNotEmpty ==
            true;

    return Column(
      children: [
        _CompletionStatusRow(
          label: 'Informations du conducteur',
          isComplete: hasDriver,
          isDarkMode: isDarkMode,
        ),
        const SizedBox(height: 8),
        _CompletionStatusRow(
          label: 'Informations du véhicule',
          isComplete: hasVehicle,
          isDarkMode: isDarkMode,
        ),
        const SizedBox(height: 8),
        _CompletionStatusRow(
          label: 'Informations d’assurance',
          isComplete: hasInsurance,
          isDarkMode: isDarkMode,
        ),
      ],
    );
  }
}

// row ywarri completed wala not completed
class _CompletionStatusRow extends StatelessWidget {
  const _CompletionStatusRow({
    required this.label,
    required this.isComplete,
    required this.isDarkMode,
  });

  // label mte3 row
  final String label;

  // true ken complete
  final bool isComplete;

  // true ken dark mode
  final bool isDarkMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        // check icon wala empty circle
        Icon(
          isComplete ? Icons.check_circle : Icons.radio_button_unchecked,
          size: 20,
          color: isComplete
              ? AppColors.success
              : theme.colorScheme.onSurface.withValues(alpha: 0.3),
        ),
        const SizedBox(width: 12),

        // label
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isComplete
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurface.withValues(alpha: 0.6),
              fontWeight: isComplete ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
      ],
    );
  }
}

bool _isPartyBCorrectionRequested(Constat constat) {
  try {
    return LegacyToCanonicalMapper.mapStatus(
          legacyStatus: constat.status,
          legacyApprovalStatus: constat.approvalStatus,
          legacyAdminReviewStatus: constat.adminReviewStatus,
        ) ==
        CanonicalBusinessStatus.correctionRequestedByPartyB;
  } on LegacyMappingException {
    return false;
  }
}
