import '../../../../core/widgets/document_vision_consent.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/widgets/axiora_image_picker.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/models/insurance_scan_origin.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/document_scan_request_guard.dart';
import '../../../../core/services/document_ai_service.dart';
import '../../../../core/services/image_quality_service.dart';
import '../../../../core/services/insurance_ocr_adapter.dart';
import '../../../../core/services/insurance_ocr_service.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/document_scan_guide_overlay.dart';
import '../../../../core/widgets/document_scan_processing_indicator.dart';
import '../../../../core/providers/ocr_provider.dart';
import '../../../../core/widgets/section_card.dart';

const _insuranceOcrUnavailableMessage =
    'Le service OCR d’assurance est indisponible. '
    'Vous pouvez réessayer ou saisir les informations manuellement.';

@visibleForTesting
String? insuranceScanVisibleError(Object error) {
  if (error is TerminalAuthRecoveryException) return null;
  if (error is InsuranceOcrFailure) {
    return switch (error.code) {
      'CONNECTION_ERROR' =>
        'Impossible de joindre le serveur OCR. Vérifiez que le serveur est démarré et que son adresse est correcte.',
      'TIMEOUT' =>
        'Le traitement OCR a pris trop de temps. Veuillez réessayer.',
      'AUTH_SERVICE_UNAVAILABLE' =>
        'Le serveur OCR est joignable, mais son service d’authentification est indisponible. Vérifiez la configuration du serveur.',
      'AUTH_REQUIRED' => 'Session expirée. Veuillez vous reconnecter.',
      'OCR_AUTH_REJECTED' =>
        'Le serveur OCR n’a pas pu valider votre connexion. Vous restez connecté. Réessayez dans un instant.',
      'ACCESS_DENIED' =>
        'Accès refusé. Confirmez votre adresse e-mail puis réessayez.',
      'NO_FIELDS' =>
        'Aucune information d’assurance lisible. Reprenez une photo nette du document entier.',
      'DOCUMENT_TYPE_MISMATCH' => documentTypeMismatchMessage('insurance'),
      'SYNTHETIC_DOCUMENT_REQUIRED' ||
      'SYNTHETIC_PHOTO_ALREADY_USED' ||
      'PROVIDER_RATE_LIMITED' => documentScanErrorMessage(
        DocumentAiException(error.code),
        'insurance',
      ),
      _ => _insuranceOcrUnavailableMessage,
    };
  }
  return _insuranceOcrUnavailableMessage;
}

/// Scan screen for the attestation d'assurance (insurance certificate).
/// Lecture sur l’appareil, puis vérification des champs avant confirmation.
class ScanAssuranceScreen extends ConsumerStatefulWidget {
  const ScanAssuranceScreen({super.key, this.origin, this.existingFields});

  /// Forwarded to [RouteNames.assuranceResultPath] so the result screen knows
  /// whether to save into the persistent insurance profile ('profile') or
  /// the active constat draft (null/default).
  final String? origin;
  final Map<String, String>? existingFields;

  @override
  ConsumerState<ScanAssuranceScreen> createState() =>
      _ScanAssuranceScreenState();
}

class _ScanAssuranceScreenState extends ConsumerState<ScanAssuranceScreen> {
  final _imagePicker = AxioraImagePicker();

  File? _selectedImage;
  String _selectedSource = 'camera';
  final DocumentScanRequestGuard _requestGuard = DocumentScanRequestGuard();
  bool _isValidating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    ref.read(appSessionProvider.notifier).clearTemporaryInsuranceScan();
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      premium: true,
      title: "Scan attestation d'assurance",
      subtitle: 'Préremplissage à partir de votre attestation',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Image preview / guide overlay / validating indicator
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Container(
              height: 240,
              decoration: BoxDecoration(
                color: AppColors.deepNavy,
                border: Border.all(color: AppColors.darkBorder),
                borderRadius: BorderRadius.circular(24),
              ),
              child: _buildPreviewArea(),
            ),
          ),
          const SizedBox(height: 16),

          // Camera / gallery buttons
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Caméra',
                  icon: Icons.camera_alt_outlined,
                  onPressed: _requestGuard.isProcessing || _isValidating
                      ? null
                      : () => _pickImage(true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppButton(
                  label: 'Galerie',
                  variant: AppButtonVariant.secondary,
                  icon: Icons.photo_library_outlined,
                  onPressed: _requestGuard.isProcessing || _isValidating
                      ? null
                      : () => _pickImage(false),
                ),
              ),
            ],
          ),

          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _returnToManualEntry,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Saisir les informations manuellement'),
            ),
          ],
          const SizedBox(height: 16),

          const SectionCard(
            title: 'Champs extraits',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Compagnie d\'assurance'),
                SizedBox(height: 6),
                Text('Numéro de police'),
                SizedBox(height: 6),
                Text('Nom de l\'assuré'),
                SizedBox(height: 6),
                Text('Type de couverture'),
                SizedBox(height: 6),
                Text('Dates de validité (du / au)'),
              ],
            ),
          ),

          const SizedBox(height: 12),
          const SectionCard(
            title: 'Conseils pour un bon résultat',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _TipRow(
                  Icons.wb_sunny_outlined,
                  'Bonne lumière, pas d\'ombres',
                ),
                SizedBox(height: 4),
                _TipRow(
                  Icons.crop_free_outlined,
                  'Document entier dans le cadre',
                ),
                SizedBox(height: 4),
                _TipRow(Icons.flash_off_outlined, 'Évitez les reflets'),
                SizedBox(height: 4),
                _TipRow(Icons.straighten_outlined, 'Posez le document à plat'),
              ],
            ),
          ),
          const SizedBox(height: 20),

          AppButton(
            label: 'Continuer vers l\'aperçu OCR',
            icon: Icons.auto_fix_high_outlined,
            onPressed:
                _selectedImage == null ||
                    _requestGuard.isProcessing ||
                    _isValidating
                ? null
                : _processSelectedImage,
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewArea() {
    if (_requestGuard.isProcessing) {
      return const DocumentScanProcessingIndicator();
    }
    if (_isValidating) {
      return const _ValidatingView();
    }
    if (_selectedImage != null) {
      return Image.file(
        _selectedImage!,
        fit: BoxFit.contain,
        width: double.infinity,
        height: double.infinity,
      );
    }
    return const DocumentScanGuideOverlay(
      title: 'Scanner l\'attestation',
      subtitle: 'Cadrez toute l\'attestation et évitez les reflets.',
      documentType: DocumentType.assurance,
    );
  }

  Future<void> _pickImage(bool fromCamera) async {
    if (_requestGuard.isProcessing || _isValidating) return;
    try {
      final file = await _imagePicker.pickImage(
        context,
        source: fromCamera ? ImageSource.camera : ImageSource.gallery,
      );
      if (file == null) return;

      final image = File(file.path);

      setState(() {
        _isValidating = true;
        _error = null;
      });

      final quality = await ImageQualityService.validate(image);

      if (!mounted) return;
      setState(() => _isValidating = false);

      if (!quality.isValid) {
        final shouldRetry = await _showQualityDialog(quality);
        if (!mounted || shouldRetry) return;
      }

      setState(() {
        _selectedImage = image;
        _selectedSource = fromCamera ? 'camera' : 'gallery';
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isValidating = false;
          _error = 'Unable to pick image: $e';
        });
      }
    }
  }

  /// Returns true if the user wants to retake the photo.
  Future<bool> _showQualityDialog(DocumentImageQualityResult quality) async {
    final canUseAnyway = !quality.isBlurry;
    final result = await showDialog<bool>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: AppColors.warning,
              size: 22,
            ),
            SizedBox(width: 8),
            Text('Photo non lisible', style: TextStyle(fontSize: 17)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: quality.messages
              .map(
                (msg) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 5),
                        child: Icon(
                          Icons.fiber_manual_record,
                          size: 7,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          msg,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
        actions: [
          if (canUseAnyway)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textSecondary,
              ),
              child: const Text('Utiliser quand même'),
            ),
          ElevatedButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.camera_alt_outlined, size: 16),
            label: const Text('Reprendre la photo'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
    return result ?? true;
  }

  Future<void> _processSelectedImage() async {
    final image = _selectedImage;
    if (image == null || !_requestGuard.tryStart()) return;

    final origin = InsuranceScanOrigin.fromRouteExtra(widget.origin);
    if (origin == null) {
      _requestGuard.finish();
      setState(() => _error = 'Destination du scan d’assurance invalide.');
      return;
    }

    setState(() {
      _error = null;
    });

    try {
      final accepted = await confirmConfiguredDocumentVision(
        context,
        image: image,
      );
      if (!mounted || !accepted) return;

      final notifier = ref.read(appSessionProvider.notifier);
      notifier.startAssuranceScan(source: _selectedSource);
      notifier.markActiveScanProcessing();

      final response = await ref.read(ocrServiceProvider).readInsurance(image);
      if (!mounted) return;
      final adaptedData = InsuranceOcrAdapter.adapt(response);

      ref
          .read(appSessionProvider.notifier)
          .completeAssuranceScan(
            Map<String, dynamic>.from(adaptedData.fields),
            confidence: adaptedData.metadata.overallConfidence,
            warnings: adaptedData.metadata.warnings,
            fieldConfidence: adaptedData.metadata.fieldConfidence,
            engine: adaptedData.metadata.engine,
            processingMs: adaptedData.metadata.processingMs,
            reviewOnly: true,
          );

      if (!mounted) return;
      final confirmed = await context.push<Object?>(
        RouteNames.assuranceResultPath,
        extra: (origin: origin.name, existingFields: widget.existingFields),
      );
      if (confirmed != null && mounted) {
        context.pop(confirmed);
      }
    } catch (e) {
      if (!mounted) return;
      final visibleError = localDocumentScanErrorMessage(e, 'insurance');
      ref.read(appSessionProvider.notifier).failAssuranceScan(visibleError);
      setState(() => _error = visibleError);
    } finally {
      _requestGuard.finish();
      if (mounted) setState(() {});
    }
  }

  void _returnToManualEntry() {
    ref.read(appSessionProvider.notifier).clearTemporaryInsuranceScan();
    final origin = InsuranceScanOrigin.fromRouteExtra(widget.origin);
    switch (origin) {
      case InsuranceScanOrigin.profile:
        context.go(RouteNames.insuranceProfilePath);
      case InsuranceScanOrigin.constatPartyA:
      case InsuranceScanOrigin.constatPartyB:
        context.go(RouteNames.insuranceInfoPath);
      case null:
        context.pop();
    }
  }
}

// ── Shared local widgets ─────────────────────────────────────────────────────

class _ValidatingView extends StatelessWidget {
  const _ValidatingView();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: AppColors.deepNavy,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CircularProgressIndicator(
            color: AppColors.cyanTech,
            strokeWidth: 2.5,
          ),
          SizedBox(height: 16),
          Text(
            'Vérification de la qualité...',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontFamily: 'Inter',
            ),
          ),
        ],
      ),
    );
  }
}

class _TipRow extends StatelessWidget {
  const _TipRow(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
      ],
    );
  }
}
