import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/models/insurance_scan_origin.dart';
import '../../../../core/models/insurance_profile.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/insurance_summary_mapper.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/utils/ocr_date_parser.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

// screen mte3 insurance information
// fih Party A assurance w Party B assurance, w ينجم يعمل OCR scan lel assurance
class InsuranceInfoScreen extends ConsumerStatefulWidget {
  const InsuranceInfoScreen({super.key});

  @override
  ConsumerState<InsuranceInfoScreen> createState() =>
      _InsuranceInfoScreenState();
}

class _InsuranceInfoScreenState extends ConsumerState<InsuranceInfoScreen> {
  // key mte3 form bech nvalidiw inputs
  final _formKey = GlobalKey<FormState>();

  // Party A — my own insurance
  // controllers mte3 assurance mte3 current user
  late final TextEditingController _insuranceNumberController;
  late final TextEditingController _companyNameController;
  late final TextEditingController _policyHolderNameController;
  late final TextEditingController _insuredAddressController;
  late final TextEditingController _insuredPhoneController;
  late final TextEditingController _startDateController;
  late final TextEditingController _endDateController;
  late final TextEditingController _policyTypeController;

  bool _autoFilledFromProfile = false;

  // Party B target — other party insurance
  // controllers mte3 assurance mte3 other party
  late final TextEditingController _partyBInsuranceNumberController;
  late final TextEditingController _partyBCompanyNameController;
  late final TextEditingController _partyBPolicyHolderNameController;
  late final TextEditingController _partyBInsuredAddressController;
  late final TextEditingController _partyBStartDateController;
  late final TextEditingController _partyBEndDateController;
  late final TextEditingController _partyBPolicyTypeController;

  @override
  void initState() {
    super.initState();

    // njibou session data
    final session = ref.read(appSessionProvider);

    // assurance profile mte3 current user
    final profile = session.mainInsuranceProfile;

    // active constat
    final constat = session.activeConstat;

    // Party A: prefer partyAInsuranceSnapshot, fallback insuranceSnapshot, fallback profile
    // n3abbiw fields mte3 Party A mel draft, sinon mel profile
    final partyASnap =
        constat?.partyAInsuranceSnapshot ?? constat?.insuranceSnapshot;

    // Track whether we auto-filled from the saved profile (no existing draft snap)
    if (partyASnap == null && profile != null) {
      _autoFilledFromProfile = true;
    }
    _insuranceNumberController = TextEditingController(
      text: InsuranceSummaryMapper.contractNumber(
        partyASnap,
        fallback: profile,
      ),
    );
    _companyNameController = TextEditingController(
      text: InsuranceSummaryMapper.companyName(partyASnap, fallback: profile),
    );
    _policyHolderNameController = TextEditingController(
      text: InsuranceSummaryMapper.insuredFullName(
        partyASnap,
        fallback: profile,
      ),
    );
    final storedAddressA = constat?.officialForm.partyA.insuredAddress ?? '';
    final storedAddressB = constat?.officialForm.partyB.insuredAddress ?? '';
    _insuredAddressController = TextEditingController(
      text: storedAddressA.trim().isNotEmpty
          ? storedAddressA
          : InsuranceSummaryMapper.insuredAddress(
              partyASnap,
              fallback: profile,
            ),
    );
    _startDateController = TextEditingController(
      text: InsuranceSummaryMapper.startDate(partyASnap, fallback: profile),
    );
    _endDateController = TextEditingController(
      text: InsuranceSummaryMapper.endDate(partyASnap, fallback: profile),
    );
    _policyTypeController = TextEditingController(
      text: InsuranceSummaryMapper.contractType(partyASnap, fallback: profile),
    );

    // Party B: from partyBTargetInsuranceSnapshot if already filled
    // n3abbiw fields mte3 Party B ken deja mawjoudin fil draft
    final partyA = constat?.officialForm.partyA;
    _insuredPhoneController = TextEditingController(
      text: partyA?.insuredPhoneNumber ?? session.currentUser.phoneNumber,
    );
    final partyB = constat?.officialForm.partyB;
    final partyBSnap =
        constat?.partyBTargetInsuranceSnapshot ??
        (partyB == null
            ? null
            : {
                'contractNumber': partyB.insuranceNumber,
                'companyName': partyB.companyName,
                'insuredFullName':
                    '${partyB.insuredFirstName} ${partyB.insuredLastName}'
                        .trim(),
                'insuredAddress': partyB.insuredAddress,
                'startDate': partyB.insuranceValidFrom?.toIso8601String(),
                'endDate': partyB.insuranceValidTo?.toIso8601String(),
              });
    _partyBInsuranceNumberController = TextEditingController(
      text: InsuranceSummaryMapper.contractNumber(partyBSnap),
    );
    _partyBCompanyNameController = TextEditingController(
      text: InsuranceSummaryMapper.companyName(partyBSnap),
    );
    _partyBPolicyHolderNameController = TextEditingController(
      text: InsuranceSummaryMapper.insuredFullName(partyBSnap),
    );
    _partyBInsuredAddressController = TextEditingController(
      text: storedAddressB.trim().isNotEmpty
          ? storedAddressB
          : InsuranceSummaryMapper.insuredAddress(partyBSnap),
    );
    _partyBStartDateController = TextEditingController(
      text: InsuranceSummaryMapper.startDate(partyBSnap),
    );
    _partyBEndDateController = TextEditingController(
      text: InsuranceSummaryMapper.endDate(partyBSnap),
    );
    _partyBPolicyTypeController = TextEditingController(
      text: InsuranceSummaryMapper.contractType(partyBSnap),
    );
  }

  @override
  void dispose() {
    // nfas5ou controllers bech ma ysirch memory leak
    _insuranceNumberController.dispose();
    _companyNameController.dispose();
    _policyHolderNameController.dispose();
    _insuredAddressController.dispose();
    _insuredPhoneController.dispose();
    _startDateController.dispose();
    _endDateController.dispose();
    _policyTypeController.dispose();
    _partyBInsuranceNumberController.dispose();
    _partyBCompanyNameController.dispose();
    _partyBPolicyHolderNameController.dispose();
    _partyBInsuredAddressController.dispose();
    _partyBStartDateController.dispose();
    _partyBEndDateController.dispose();
    _partyBPolicyTypeController.dispose();
    super.dispose();
  }

  // tsajel assurance info w temchi lel photos/damage step
  Future<void> _continueToPhotos() async {
    // nvalidiw form
    if (!_formKey.currentState!.validate()) return;

    // nsajlou Party A w Party B assurance data fi active constat
    await ref
        .read(appSessionProvider.notifier)
        .saveConstatInsuranceDraft(
          insuranceNumber: _insuranceNumberController.text.trim(),
          companyName: _companyNameController.text.trim(),
          policyHolderName: _policyHolderNameController.text.trim(),
          insuredAddress: _insuredAddressController.text.trim(),
          insuredPhoneNumber: _insuredPhoneController.text.trim(),
          startDate: _startDateController.text.trim(),
          endDate: _endDateController.text.trim(),
          policyType: _policyTypeController.text.trim(),
          partyBInsuranceNumber: _partyBInsuranceNumberController.text.trim(),
          partyBCompanyName: _partyBCompanyNameController.text.trim(),
          partyBPolicyHolderName: _partyBPolicyHolderNameController.text.trim(),
          partyBInsuredAddress: _partyBInsuredAddressController.text.trim(),
          partyBStartDate: _partyBStartDateController.text.trim(),
          partyBEndDate: _partyBEndDateController.text.trim(),
          partyBPolicyType: _partyBPolicyTypeController.text.trim(),
        );

    if (!mounted) return;

    // nemchiw lel photos and damage screen
    context.push(RouteNames.photosDamagePath);
  }

  Future<void> _openInsuranceScanner(InsuranceScanOrigin origin) async {
    FocusScope.of(context).unfocus();
    final partyA = origin == InsuranceScanOrigin.constatPartyA;
    final existingFields = <String, String>{
      'contractNumber':
          (partyA
                  ? _insuranceNumberController
                  : _partyBInsuranceNumberController)
              .text
              .trim(),
      'companyName':
          (partyA ? _companyNameController : _partyBCompanyNameController).text
              .trim(),
      'insuredFullName':
          (partyA
                  ? _policyHolderNameController
                  : _partyBPolicyHolderNameController)
              .text
              .trim(),
      'insuredAddress':
          (partyA ? _insuredAddressController : _partyBInsuredAddressController)
              .text
              .trim(),
      'startDate': (partyA ? _startDateController : _partyBStartDateController)
          .text
          .trim(),
      'endDate': (partyA ? _endDateController : _partyBEndDateController).text
          .trim(),
      'contractType':
          (partyA ? _policyTypeController : _partyBPolicyTypeController).text
              .trim(),
    };
    ref.read(appSessionProvider.notifier).clearTemporaryInsuranceScan();
    final confirmed = await context.push<InsuranceProfile>(
      RouteNames.scanAssurancePath,
      extra: (origin: origin.name, existingFields: existingFields),
    );
    if (confirmed == null || !mounted) return;
    setState(() {
      final contractNumber = confirmed.contractNumber;
      final companyName = confirmed.companyName;
      final insuredName = confirmed.insuredFullName ?? '';
      final insuredAddress = confirmed.insuredAddress ?? '';
      final startDate =
          confirmed.startDate?.toIso8601String().split('T').first ?? '';
      final endDate =
          confirmed.endDate?.toIso8601String().split('T').first ?? '';
      final contractType = confirmed.contractType ?? '';
      if (origin == InsuranceScanOrigin.constatPartyA) {
        _insuranceNumberController.text = contractNumber;
        _companyNameController.text = companyName;
        _policyHolderNameController.text = insuredName;
        _insuredAddressController.text = insuredAddress;
        _startDateController.text = startDate;
        _endDateController.text = endDate;
        _policyTypeController.text = contractType;
      } else if (origin == InsuranceScanOrigin.constatPartyB) {
        _partyBInsuranceNumberController.text = contractNumber;
        _partyBCompanyNameController.text = companyName;
        _partyBPolicyHolderNameController.text = insuredName;
        _partyBInsuredAddressController.text = insuredAddress;
        _partyBStartDateController.text = startDate;
        _partyBEndDateController.text = endDate;
        _partyBPolicyTypeController.text = contractType;
      }
    });
  }
  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Reactive: re-evaluated every time the session updates (e.g. after the
    // user saves a new endDate in the insurance profile screen and comes back).
    final session = ref.watch(appSessionProvider);
    final profile = session.mainInsuranceProfile;
    final isExpiredFromProfile =
        _autoFilledFromProfile &&
        profile != null &&
        profile.endDate != null &&
        profile.endDate!.isBefore(DateTime.now());

    return AppPageScaffold(
      title: 'Assurance',
      subtitle: 'Informations assurance',
      currentStep: 5,
      totalSteps: 9,
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_autoFilledFromProfile && !isExpiredFromProfile) ...[
              _InfoBanner(
                message:
                    'Ces informations proviennent de votre profil assurance. Vous pouvez les modifier pour ce constat.',
              ),
              const SizedBox(height: 12),
            ],
            if (isExpiredFromProfile) ...[
              _ExpiredBlockingBanner(
                onUpdate: () => context.push(RouteNames.insuranceProfilePath),
              ),
              const SizedBox(height: 12),
            ],
            // ── Section 1: My insurance ──────────────────────────────────
            // section mte3 assurance Party A
            _InsuranceSectionCard(
              icon: Icons.shield_outlined,
              title: 'Mon assurance',
              party: 'A',
              subtitle: 'Scannez ou saisissez vos informations d\'assurance.',
              accentColor: AppColors.vehicleA,
              isDark: isDark,
              theme: theme,
              isScanning: false,
              hasDetails:
                  _insuranceNumberController.text.trim().isNotEmpty ||
                  _companyNameController.text.trim().isNotEmpty,
              scanLabel: 'Scanner mon attestation',
              onScan: () =>
                  _openInsuranceScanner(InsuranceScanOrigin.constatPartyA),
              child: Column(
                children: [
                  AppTextInput(
                    label: 'Numéro de contrat d’assurance A',
                    controller: _insuranceNumberController,
                    validator: (v) => Validators.requiredField(
                      v,
                      label: 'Numéro d\'assurance',
                    ),
                  ),
                  const SizedBox(height: 14),

                  AppTextInput(
                    label: 'Compagnie d\'assurance',
                    controller: _companyNameController,
                    validator: (v) => Validators.requiredField(
                      v,
                      label: 'Compagnie d\'assurance',
                    ),
                  ),
                  const SizedBox(height: 14),

                  AppTextInput(
                    label: 'Nom complet de l’assuré',
                    controller: _policyHolderNameController,
                    validator: (value) =>
                        (value ?? '').trim().split(RegExp(r'\s+')).length < 2
                        ? 'Saisissez le prénom et le nom de l’assuré.'
                        : null,
                  ),
                  const SizedBox(height: 14),
                  AppTextInput(
                    label: 'Téléphone de l’assuré',
                    controller: _insuredPhoneController,
                    keyboardType: TextInputType.phone,
                    hint: 'Optionnel',
                    validator: (value) {
                      final phone = (value ?? '').trim();
                      if (phone.isEmpty) return null;
                      return phone.length < 6
                          ? 'Numero de telephone invalide.'
                          : null;
                    },
                  ),
                  const SizedBox(height: 14),
                  AppTextInput(
                    label: 'Début de validité',
                    controller: _startDateController,
                    hint: 'JJ/MM/AAAA',
                    validator: (value) => OcrDateParser.tryParse(value) == null
                        ? 'Saisissez une date de début valide.'
                        : null,
                  ),
                  const SizedBox(height: 14),
                  AppTextInput(
                    label: 'Fin de validité',
                    controller: _endDateController,
                    hint: 'JJ/MM/AAAA',
                    validator: (value) {
                      final end = OcrDateParser.tryParse(value);
                      final start = OcrDateParser.tryParse(
                        _startDateController.text,
                      );
                      if (end == null) {
                        return 'Saisissez une date de fin valide.';
                      }
                      if (start != null && end.isBefore(start)) {
                        return 'La date de fin précède la date de début.';
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            _InsuranceSectionCard(
              icon: Icons.person_search_outlined,
              party: 'B',
              title: 'Assurance de l\'autre partie',
              subtitle:
                  'Permet d\'identifier la seconde partie et d\'envoyer une demande d\'approbation.',
              accentColor: AppColors.vehicleB,
              isDark: isDark,
              theme: theme,
              isScanning: false,
              hasDetails:
                  _partyBInsuranceNumberController.text.trim().isNotEmpty ||
                  _partyBCompanyNameController.text.trim().isNotEmpty,
              scanLabel: 'Scanner l\'attestation adverse',
              onScan: () =>
                  _openInsuranceScanner(InsuranceScanOrigin.constatPartyB),
              infoNote: LocalBackendConfig.enabled
                  ? 'Utilisez le numéro de contrat, distinct du numéro d’attestation. La partie B sera avertie lorsque son lien avec le contrat aura été vérifié.'
                  : 'Laissez vide si l’autre partie est inconnue.',
              child: Column(
                children: [
                  AppTextInput(
                    label: 'Numéro de contrat d’assurance B',
                    controller: _partyBInsuranceNumberController,
                    validator: LocalBackendConfig.enabled
                        ? (value) => Validators.requiredField(
                            value,
                            label: 'Numéro de contrat d’assurance B',
                          )
                        : null,
                  ),
                  const SizedBox(height: 14),

                  AppTextInput(
                    label: 'Compagnie d\'assurance',
                    controller: _partyBCompanyNameController,
                    hint: 'Optionnel',
                  ),
                  const SizedBox(height: 14),

                  AppTextInput(
                    label: 'Nom complet de l’assuré',
                    controller: _partyBPolicyHolderNameController,
                    hint: 'Optionnel',
                  ),
                  const SizedBox(height: 14),
                  AppTextInput(
                    label: 'Début de validité',
                    controller: _partyBStartDateController,
                    hint: 'JJ/MM/AAAA — optionnel',
                  ),
                  const SizedBox(height: 14),
                  AppTextInput(
                    label: 'Fin de validité',
                    controller: _partyBEndDateController,
                    hint: 'JJ/MM/AAAA — optionnel',
                  ),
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
                    label: 'Continuer vers les photos et dégâts',
                    icon: Icons.arrow_forward_rounded,
                    onPressed: isExpiredFromProfile ? null : _continueToPhotos,
                  ),
                  const SizedBox(height: 12),

                  AppButton(
                    label: 'Retour aux informations véhicule',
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

// ---------------------------------------------------------------------------
// Reusable insurance section card
// ---------------------------------------------------------------------------

// widget reusable ywarri section assurance b header, scan button w inputs
class _InsuranceSectionCard extends StatelessWidget {
  const _InsuranceSectionCard({
    required this.icon,
    required this.title,
    required this.party,
    required this.subtitle,
    required this.accentColor,
    required this.isDark,
    required this.theme,
    required this.isScanning,
    required this.hasDetails,
    required this.scanLabel,
    required this.onScan,
    required this.child,
    this.infoNote,
  });

  // icon mte3 section
  final IconData icon;

  // title mte3 section
  final String title;
  final String party;

  // subtitle mte3 section
  final String subtitle;

  // couleur principale mte3 section
  final Color accentColor;

  // true ken dark mode
  final bool isDark;

  // theme mte3 app
  final ThemeData theme;

  // true waqt OCR scan yekhdem
  final bool isScanning;

  final bool hasDetails;

  // label mte3 scan button
  final String scanLabel;

  // action mte3 scan button
  final VoidCallback onScan;

  // content mte3 section
  final Widget child;

  // note optionnelle
  final String? infoNote;

  @override
  Widget build(BuildContext context) {
    return Container(
      // decoration mte3 card
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            // header fih icon, title w subtitle
            Row(
              children: [
                // icon container
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: accentColor, size: 22),
                ),
                const SizedBox(width: 14),

                // title w subtitle
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // title
                      Text(
                        '$party · $title',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),

                      // subtitle
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      AppBadge(
                        label: hasDetails
                            ? 'Informations renseignées'
                            : 'À renseigner',
                        icon: Icons.edit_note_rounded,
                        foregroundColor: AppColors.trustBlue,
                        backgroundColor: AppColors.infoLight,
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
                    : IconButton(
                        tooltip: scanLabel,
                        onPressed: isScanning ? null : onScan,
                        icon: const Icon(Icons.document_scanner_outlined),
                        color: AppColors.primary,
                      ),
              ],
            ),
            const SizedBox(height: 14),

            // Scan button
            // button ybda OCR scan
            AppButton(
              label: isScanning ? 'Scan en cours...' : scanLabel,
              icon: Icons.document_scanner_outlined,
              variant: AppButtonVariant.secondary,
              onPressed: isScanning ? null : onScan,
            ),

            // loading indicator waqt scan
            if (isScanning) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                color: accentColor,
                backgroundColor: accentColor.withValues(
                  alpha: isDark ? 0.2 : 0.1,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Traitement de l\'attestation...',
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 14),

            // inputs/content mte3 section
            child,

            // info note ken mawjoud
            if (infoNote != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: isDark ? 0.1 : 0.05),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: accentColor.withValues(alpha: 0.15),
                  ),
                ),
                child: Row(
                  children: [
                    // info icon
                    Icon(
                      Icons.info_outline,
                      size: 14,
                      color: accentColor.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 8),

                    // info text
                    Expanded(
                      child: Text(
                        infoNote!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.65,
                          ),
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
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.infoLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, size: 16, color: AppColors.info),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.info),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpiredBlockingBanner extends StatelessWidget {
  const _ExpiredBlockingBanner({required this.onUpdate});
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.errorLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: AppColors.error,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Votre assurance semble expirée. Veuillez mettre à jour '
                  'votre attestation d\'assurance avant de continuer.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onUpdate,
            icon: const Icon(Icons.edit_outlined, size: 15),
            label: const Text('Mettre à jour mon assurance'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.error,
              side: BorderSide(color: AppColors.error.withValues(alpha: 0.5)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ],
      ),
    );
  }
}
