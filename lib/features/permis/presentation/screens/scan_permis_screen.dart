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
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/document_scan_request_guard.dart';
import '../../../../core/services/document_ai_service.dart';
import '../../../../core/services/image_quality_service.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/document_scan_guide_overlay.dart';
import '../../../../core/widgets/document_scan_processing_indicator.dart';
import '../../../../core/providers/ocr_provider.dart';
import '../../../../core/widgets/section_card.dart';

/// Scan screen for the driver license (permis de conduire).
/// Mirrors the carte grise scan flow: camera/gallery → quality check →
/// Reconnaissance sur l’appareil puis vérification du résultat.
class ScanPermisScreen extends ConsumerStatefulWidget {
  const ScanPermisScreen({super.key});

  @override
  ConsumerState<ScanPermisScreen> createState() => _ScanPermisScreenState();
}

class _ScanPermisScreenState extends ConsumerState<ScanPermisScreen> {
  final _imagePicker = AxioraImagePicker();

  File? _selectedImage;
  String _selectedSource = 'camera';
  final DocumentScanRequestGuard _requestGuard = DocumentScanRequestGuard();
  bool _isValidating = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      premium: true,
      title: 'Scanner le permis de conduire',
      subtitle: 'Préremplissage par lecture du permis',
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
          ],
          const SizedBox(height: 16),

          const SectionCard(
            title: 'Champs extraits',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nom et prénom'),
                SizedBox(height: 6),
                Text('Numéro de permis'),
                SizedBox(height: 6),
                Text('CIN'),
                SizedBox(height: 6),
                Text('Date et lieu de naissance'),
                SizedBox(height: 6),
                Text('Dates de délivrance et d’expiration'),
                SizedBox(height: 6),
                Text('Catégories de permis'),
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
                  'Permis entier visible dans le cadre',
                ),
                SizedBox(height: 4),
                _TipRow(
                  Icons.flash_off_outlined,
                  'Évitez les reflets du flash',
                ),
                SizedBox(height: 4),
                _TipRow(Icons.front_hand_outlined, 'Tenez le téléphone stable'),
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
      title: 'Scanner le permis',
      subtitle: 'Placez le permis dans le cadre, bien lisible.',
      documentType: DocumentType.permis,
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
    } catch (_) {
      if (mounted) {
        setState(() {
          _isValidating = false;
          _error = 'Impossible de sélectionner la photo.';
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
      notifier.startPermisScan(source: _selectedSource);
      notifier.markActiveScanProcessing();

      final driverData = await ref
          .read(ocrServiceProvider)
          .readDriverLicense(image);
      if (!mounted) return;
      notifier.completePermisScan(driverData);
      context.push(RouteNames.permisResultPath);
    } catch (error) {
      if (!mounted) return;
      final message = localDocumentScanErrorMessage(error, 'driving_license');
      ref.read(appSessionProvider.notifier).rejectActiveDocumentScan(message);
      setState(() => _error = message);
    } finally {
      _requestGuard.finish();
      if (mounted) setState(() {});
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
