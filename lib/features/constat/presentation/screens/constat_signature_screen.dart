import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/models/official_constat_form.dart';
import '../../../../core/services/insurance_summary_mapper.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';
import 'signature_capture_screen.dart';

// screen mte3 signature step
// user ya3mel confirmation 9bal final submit mte3 constat
class ConstatSignatureScreen extends ConsumerStatefulWidget {
  const ConstatSignatureScreen({super.key});

  @override
  ConsumerState<ConstatSignatureScreen> createState() =>
      _ConstatSignatureScreenState();
}

class _ConstatSignatureScreenState
    extends ConsumerState<ConstatSignatureScreen> {
  // key mte3 form bech nvalidiw signer name
  final _formKey = GlobalKey<FormState>();

  // controller mte3 signer name
  late final TextEditingController _signerNameController;

  // true ken user confirmi eli informations s7a7
  bool _confirmed = false;
  late List<FormPoint> _signature;

  @override
  void initState() {
    super.initState();

    // njibou current user men session
    final session = ref.read(appSessionProvider);

    // n3abbiw signer name b full name mte3 current user ken mawjoud
    _signerNameController = TextEditingController(
      text:
          session.currentUser.fullName ??
          session.activeConstat?.officialForm.partyA.displayDriverName ??
          '',
    );
    _signature = List.of(
      session.activeConstat?.officialForm.partyA.signature ?? const [],
    );
  }

  @override
  void dispose() {
    // nfas5ou controller bech ma ysirch memory leak
    _signerNameController.dispose();
    super.dispose();
  }

  bool _submitting = false;
  String _submissionStep = 'Vérification des informations…';

  Future<void> _openSignature() async {
    if (_submitting) return;

    FocusScope.of(context).unfocus();

    final session = ref.read(appSessionProvider);
    final draft = session.activeConstat;
    if (draft == null ||
        session.currentUser.id.isEmpty ||
        draft.userId != session.currentUser.id) {
      return;
    }

    final result = await Navigator.of(context).push<List<FormPoint>>(
      MaterialPageRoute(
        builder: (_) =>
            SignatureCaptureScreen(initialPoints: List.of(_signature)),
      ),
    );

    if (!mounted || result == null) return;

    final current = ref.read(appSessionProvider);

    if (current.currentUser.id != session.currentUser.id ||
        current.activeConstat?.id != draft.id ||
        current.activeConstat?.userId != draft.userId ||
        current.activeConstat?.status != draft.status) {
      return;
    }

    setState(() {
      _signature = List.of(result);
      _confirmed = false;
    });
  }

  // function mte3 final submit
  Future<void> _submit() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    if (_signature.isEmpty || !_confirmed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _signature.isEmpty
                ? 'La signature du conducteur A est requise.'
                : 'Confirmez l’exactitude des informations avant de soumettre.',
          ),
        ),
      );
      return;
    }

    // Vérifier insurance number avant soumission
    final session = ref.read(appSessionProvider);
    final active = session.activeConstat;
    if (active == null) return;
    final insuranceNumber = InsuranceSummaryMapper.contractNumber(
      active.partyAInsuranceSnapshot ?? active.insuranceSnapshot,
    );

    if (insuranceNumber.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Numéro d\'assurance requis. Revenez compléter les informations d\'assurance.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final notifier = ref.read(appSessionProvider.notifier);
    final canonicalPartyA = active.officialForm.partyA.mergeConfirmedSources(
      driver: active.driverSnapshot,
      vehicle: active.vehicleSnapshot,
      insurance: active.partyAInsuranceSnapshot ?? active.insuranceSnapshot,
      confirmedInsuredPhoneNumber: session.currentUser.phoneNumber,
    );
    final signedForm = active.officialForm.copyWith(
      partyA: canonicalPartyA.copyWith(signature: _signature),
    );
    final officialErrors = signedForm.validationErrors(
      accidentDateTime: session.activeConstat?.accidentDateTime,
      location: session.activeConstat?.accidentLocation,
    );
    if (officialErrors.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Champs officiels manquants : ${officialErrors.join(', ')}',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() {
      _submitting = true;
      _submissionStep = 'Enregistrement de la signature…';
    });

    try {
      await notifier.saveOfficialForm(signedForm);
      if (!mounted) return;
      final current = ref.read(appSessionProvider);
      if (current.currentUser.id != session.currentUser.id ||
          current.activeConstat?.id != active.id) {
        return;
      }
      notifier.saveSignatureDraft(
        signerName: _signerNameController.text.trim(),
        confirmed: _confirmed,
        signature: _signature,
      );

      final appState = ref.read(appSessionProvider);
      final isCorrection = appState.correctionSessionConstat != null;

      late final ConstatSubmitResult result;
      var correctionReconfirmed = false;
      String? partyBError;
      if (isCorrection) {
        final expectedRequestId = notifier.activeCorrectionRequestId;
        if (expectedRequestId == null) {
          result = ConstatSubmitResult.invalidDraft;
        } else {
          final completion = await notifier.completeCorrectionSession(
            expectedRequestId,
          );
          result = completion.submitResult;
          correctionReconfirmed = completion.reconfirmed;
        }
      } else {
        if (mounted) {
          setState(() => _submissionStep = 'Vérification des informations…');
        }
        result = await notifier.submitConstat(
          onUploading: () {
            if (mounted) setState(() => _submissionStep = 'Envoi des preuves…');
          },
          onSubmitting: () {
            if (mounted) {
              setState(() => _submissionStep = 'Soumission du constat…');
            }
          },
          onPartyBAssociationFailure: (message) => partyBError = message,
        );
      }

      if (!mounted) return;

      if (isCorrection &&
          result == ConstatSubmitResult.success &&
          !correctionReconfirmed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'La correction a été enregistrée, mais la reconfirmation a échoué. Réessayez.',
            ),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      switch (result) {
        case ConstatSubmitResult.uploadFailed:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Échec de l\'envoi des images.'),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.missingLinkedScan:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Une photo liée au constat est introuvable. Vos données sont conservées.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.recoveryUnavailable:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Impossible de vérifier la synchronisation pour le moment. Vos données locales sont conservées.',
              ),
              backgroundColor: Colors.orange,
            ),
          );
          return;
        case ConstatSubmitResult.missingInsurance:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Impossible de soumettre le constat. Vérifiez les informations et réessayez.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.signatureRequired:
          setState(() => _confirmed = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Confirmez à nouveau le constat signé.'),
            ),
          );
          return;
        case ConstatSubmitResult.invalidDraft:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Ce constat ne peut plus être soumis comme brouillon.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.invalidOwner:
        case ConstatSubmitResult.sessionChanged:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'La session a changé. Reconnectez-vous avant de réessayer.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.localDraftSaveFailed:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Le brouillon local n\'a pas pu être sécurisé. Aucune soumission n\'a été envoyée.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.remoteSaveFailed:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Échec de la soumission. Votre brouillon est conservé ; réessayez plus tard.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.partyBAssociationFailed:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                partyBError ??
                    'Vérifiez le contrat de la partie B dans Assurance.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        case ConstatSubmitResult.successSessionChanged:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Constat enregistré, mais la session a changé. Reconnectez-vous pour le consulter.',
              ),
              backgroundColor: Colors.orange,
            ),
          );
          return;
        case ConstatSubmitResult.successLocalCleanupPending:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Constat envoyé. Le nettoyage du brouillon local sera repris ultérieurement.',
              ),
              backgroundColor: Colors.orange,
            ),
          );
          break;
        case ConstatSubmitResult.success:
          final awaitingPartyB =
              ref
                  .read(appSessionProvider)
                  .activeConstat
                  ?.awaitsPartyBRegistration ??
              false;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isCorrection
                    ? 'Correction enregistrée et renvoyée avec succès.'
                    : awaitingPartyB
                    ? 'Votre constat a été enregistré'
                    : 'Constat envoyé avec succès.',
              ),
            ),
          );
      }

      if (isCorrection) {
        context.go(RouteNames.historyPath);
      } else {
        context.push(RouteNames.constatSuccessPath);
      }
    } catch (error, stackTrace) {
      debugPrint('Unexpected constat submission error: $error');
      debugPrint('$stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Impossible de terminer la soumission. Votre brouillon est conservé.',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      title: 'Signature',
      showBackButton: !_submitting,
      subtitle: 'Confirmation et signature',
      currentStep: 9,
      totalSteps: 9,
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // section mte3 signer details
            SectionCard(
              title: 'Informations du signataire',
              subtitle:
                  'Signez puis confirmez les informations avant de transmettre le dossier.',
              icon: Icons.draw_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppTextInput(
                    label: 'Nom du signataire',
                    controller: _signerNameController,
                    validator: (value) => Validators.requiredField(
                      value,
                      label: 'Nom du signataire',
                    ),
                  ),
                  const SizedBox(height: 12),

                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Signature manuscrite - conducteur / véhicule A',
                    ),
                  ),
                  const SizedBox(height: 8),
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
                    onPressed: _submitting ? null : _openSignature,
                  ),
                  const SizedBox(height: 12),

                  CheckboxListTile(
                    value: _confirmed,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text(
                      'Je confirme que les informations fournies sont exactes',
                    ),
                    onChanged: (value) {
                      // nupdatew confirmation state
                      setState(() {
                        _confirmed = value ?? false;
                      });
                    },
                  ),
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
                    label: _submitting
                        ? _submissionStep
                        : 'Soumettre la déclaration',
                    icon: Icons.check_circle_outline_rounded,
                    busy: _submitting,
                    onPressed: _submitting ? null : _submit,
                  ),
                  const SizedBox(height: 12),

                  AppButton(
                    label: 'Retour à la vérification',
                    icon: Icons.arrow_back_rounded,
                    variant: AppButtonVariant.secondary,
                    onPressed: _submitting
                        ? null
                        : () => context.canPop()
                              ? context.pop()
                              : context.go(RouteNames.constatReviewPath),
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
