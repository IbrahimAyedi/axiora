import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/section_card.dart';

class InsuranceChangeRequestScreen extends ConsumerStatefulWidget {
  const InsuranceChangeRequestScreen({super.key});

  @override
  ConsumerState<InsuranceChangeRequestScreen> createState() =>
      _InsuranceChangeRequestScreenState();
}

class _InsuranceChangeRequestScreenState
    extends ConsumerState<InsuranceChangeRequestScreen> {
  final _formKey = GlobalKey<FormState>();
  final _newNumberController = TextEditingController();
  final _reasonController = TextEditingController();

  bool _submitting = false;
  bool _checkingPending = true;
  bool _hasPendingRequest = false;
  String? _activeContract;
  String? _requestStatus;
  String? _localError;
  String? _submissionKey;
  (String, String, String)? _submissionInput;
  final _currentNumberController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _checkPendingRequest();
  }

  @override
  void dispose() {
    _newNumberController.dispose();
    _reasonController.dispose();
    _currentNumberController.dispose();
    super.dispose();
  }

  Future<void> _checkPendingRequest() async {
    if (LocalBackendConfig.enabled) {
      await _loadLocalState();
      return;
    }
    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null) {
      setState(() => _checkingPending = false);
      return;
    }

    try {
      final snap = await FirebaseFirestore.instance
          .collection('insurance_change_requests')
          .where('userId', isEqualTo: authUser.uid)
          .where('status', isEqualTo: 'pending')
          .limit(1)
          .get();

      if (mounted) {
        setState(() {
          _hasPendingRequest = snap.docs.isNotEmpty;
          _checkingPending = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _checkingPending = false);
    }
  }

  Future<void> _loadLocalState() async {
    setState(() {
      _checkingPending = true;
      _localError = null;
    });
    try {
      final backend = ref.read(localBackendProvider);
      final state = await backend.read('/insurance-change', remember: false);
      if (!mounted) return;
      final request = state['request'];
      final active = state['activeContract'];
      final status = request == null
          ? null
          : requireLocalJson(request)['status'];
      if ((active != null && active is! String) ||
          (request != null &&
              !['pending', 'approved', 'rejected'].contains(status))) {
        throw const LocalBackendException('Réponse assurance invalide.');
      }
      if (status == 'approved') {
        await ref.read(appSessionProvider.notifier).refreshLocalProfiles();
      }
      if (!mounted) return;
      setState(() {
        _checkingPending = false;
        _activeContract = active as String?;
        _requestStatus = status as String?;
        _hasPendingRequest = status == 'pending';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checkingPending = false;
        _localError =
            'État de la demande indisponible. Actualisez pour réessayer.';
      });
    }
  }

  Future<void> _submitLocal() async {
    final expected = _activeContract;
    if (expected == null || _hasPendingRequest || _localError != null) return;
    final number = _newNumberController.text.trim();
    final reason = _reasonController.text.trim();
    final input = (expected, number, reason);
    if (_submissionInput != input) {
      final random = Random.secure();
      _submissionKey = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      _submissionInput = input;
    }
    setState(() => _submitting = true);
    try {
      final response = await ref
          .read(localBackendProvider)
          .request(
            'POST',
            '/insurance-change',
            body: {
              'expectedContract': expected,
              'requestedContract': number,
              'reason': reason,
              'idempotencyKey': _submissionKey,
            },
          );
      final request = requireLocalJson(
        requireLocalJson(response.data)['request'],
      );
      if (request['status'] != 'pending' || request['id'] is! String) {
        throw const LocalBackendException('Envoi de la demande non confirmé.');
      }
      if (!mounted) return;
      _submissionInput = null;
      _submissionKey = null;
      _newNumberController.clear();
      _reasonController.clear();
      await _loadLocalState();
    } on LocalBackendException catch (error) {
      if (!mounted) return;
      if (error.status == 409 || error.status == 412) await _loadLocalState();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(switch (error.status) {
            400 => 'Vérifiez le numéro et le motif de la demande.',
            409 =>
              'Le contrat est indisponible ou une demande est déjà en cours.',
            412 => 'Le contrat actuel a changé. Vérifiez le numéro affiché.',
            _ => error.message,
          }),
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submit() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    if (LocalBackendConfig.enabled) {
      await _submitLocal();
      return;
    }

    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null) return;

    final session = ref.read(appSessionProvider);
    final currentUser = session.currentUser;

    final oldNumber = currentUser.insuranceNumber ?? '';
    final rawNew = _newNumberController.text.trim().toUpperCase();

    if (rawNew == oldNumber.trim().toUpperCase()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Le nouveau numéro est identique au numéro actuel.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    setState(() => _submitting = true);

    try {
      // Re-check for pending request to avoid race condition
      final pendingSnap = await FirebaseFirestore.instance
          .collection('insurance_change_requests')
          .where('userId', isEqualTo: authUser.uid)
          .where('status', isEqualTo: 'pending')
          .limit(1)
          .get();

      if (pendingSnap.docs.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _submitting = false;
          _hasPendingRequest = true;
        });
        return;
      }

      final docRef = FirebaseFirestore.instance
          .collection('insurance_change_requests')
          .doc();

      await docRef.set({
        'id': docRef.id,
        'userId': authUser.uid,
        'userEmail': currentUser.email,
        'userFullName': currentUser.fullName ?? '',
        'oldInsuranceNumber': oldNumber,
        'requestedInsuranceNumber': rawNew,
        'status': 'pending',
        'reason': _reasonController.text.trim(),
        'createdAt': FieldValue.serverTimestamp(),
        'reviewedAt': null,
        'reviewedBy': null,
        'adminComment': null,
      });

      if (!mounted) return;
      setState(() {
        _submitting = false;
        _hasPendingRequest = true;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Votre demande a été envoyée à l\'administrateur.'),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Impossible d\'envoyer la demande. Veuillez réessayer.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(appSessionProvider);
    final currentInsuranceNumber =
        (LocalBackendConfig.enabled
            ? _activeContract
            : session.currentUser.insuranceNumber) ??
        '--';
    _currentNumberController.text = currentInsuranceNumber;

    return AppPageScaffold(
      title: 'Modifier le numéro d\'assurance',
      subtitle: 'Demande de modification — validation administrateur requise',
      body: _checkingPending
          ? const SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (LocalBackendConfig.enabled) ...[
                  if (_localError != null) Text(_localError!),
                  if (_requestStatus == 'approved')
                    const Text('Dernière demande approuvée.'),
                  if (_requestStatus == 'rejected')
                    const Text('Dernière demande rejetée.'),
                  if (_activeContract == null && _localError == null)
                    const Text(
                      'Enregistrez un contrat avant de demander une modification.',
                    ),
                  TextButton(
                    onPressed: _submitting ? null : _loadLocalState,
                    child: const Text('Actualiser'),
                  ),
                  const SizedBox(height: 16),
                ],
                if (_hasPendingRequest) ...[
                  _PendingRequestBanner(),
                  const SizedBox(height: 16),
                ] else ...[
                  SectionCard(
                    title: 'Demande de modification',
                    icon: Icons.swap_horiz_outlined,
                    subtitle:
                        'La modification sera appliquée après validation par un administrateur.',
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppTextInput(
                            label: 'Numéro actuel',
                            controller: _currentNumberController,
                            prefixIcon: Icons.tag_outlined,
                            readOnly: true,
                          ),
                          const SizedBox(height: 16),
                          AppTextInput(
                            label: 'Nouveau numéro d\'assurance',
                            controller: _newNumberController,
                            prefixIcon: Icons.edit_outlined,
                            hint: 'Ex: V022950279',
                            validator: (v) {
                              final trimmed = v?.trim() ?? '';
                              if (trimmed.isEmpty) {
                                return 'Le nouveau numéro est requis.';
                              }
                              if (LocalBackendConfig.enabled) {
                                if (trimmed.length > 100) {
                                  return 'Numéro trop long.';
                                }
                                return null;
                              }
                              if (!RegExp(
                                r'^[A-Za-z0-9]+$',
                              ).hasMatch(trimmed)) {
                                return 'Lettres et chiffres uniquement.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 16),
                          AppTextInput(
                            label: 'Motif / commentaire',
                            controller: _reasonController,
                            prefixIcon: Icons.notes_outlined,
                            hint: 'Expliquez la raison de la modification',
                            maxLines: 3,
                            validator: (value) =>
                                LocalBackendConfig.enabled &&
                                    (value?.trim().length ?? 0) > 1000
                                ? 'Le motif est trop long.'
                                : null,
                          ),
                          const SizedBox(height: 20),
                          AppButton(
                            label: _submitting
                                ? 'Envoi en cours...'
                                : 'Envoyer la demande',
                            icon: Icons.send_outlined,
                            onPressed:
                                _submitting ||
                                    (LocalBackendConfig.enabled &&
                                        (_activeContract == null ||
                                            _localError != null))
                                ? null
                                : _submit,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                _InfoCard(),
              ],
            ),
    );
  }
}

class _PendingRequestBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.warningLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.hourglass_top_outlined, color: AppColors.warning),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Demande en attente',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: AppColors.accentDark,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Vous avez déjà une demande en attente de validation. '
                  'Vous serez notifié dès qu\'un administrateur la traitera.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: AppColors.accentDark),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.infoLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, size: 18, color: AppColors.info),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Le numéro d\'assurance est lié à votre compte et identifie '
              'votre profil assureur. Toute modification nécessite une '
              'vérification administrative pour garantir l\'intégrité des données.',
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
