import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/widgets/axiora_image_picker.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/document_scan.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/services/local_backend.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/app_text_input.dart';
import '../../../../core/widgets/auth_aware_image.dart';
import '../../../../core/widgets/axiora_reveal.dart';
import '../../../../core/widgets/axiora_scan_activity.dart';
import '../../../../core/widgets/constat_evidence_image.dart';
import '../../../../core/widgets/section_card.dart';
import '../../data/models/damage_prediction.dart';
import '../../data/services/damage_prediction_service.dart';
import '../widgets/repair_estimate_values.dart';

// screen mte3 photos and damage
// user ya5ou photos, damage API t7allelhom, w result yetzed lel constat draft
class PhotosDamageScreen extends ConsumerStatefulWidget {
  const PhotosDamageScreen({super.key});

  @override
  ConsumerState<PhotosDamageScreen> createState() => _PhotosDamageScreenState();
}

class _PhotosDamageScreenState extends ConsumerState<PhotosDamageScreen> {
  // controller mte3 evidence note
  late final TextEditingController _evidenceNoteController;
  bool _saving = false;
  var _selectedSlot = _DamagePhotoSlot.frontVehicle;

  // image picker bech na5dhou image men camera wala gallery
  final _imagePicker = AxioraImagePicker();

  // state mte3 kol photo slot
  final Map<_DamagePhotoSlot, _DamagePhotoState> _photoStates = {
    _DamagePhotoSlot.frontVehicle: const _DamagePhotoState(),
    _DamagePhotoSlot.damageCloseUp: const _DamagePhotoState(),
  };

  @override
  void initState() {
    super.initState();

    // njibou active draft
    final session = ref.read(appSessionProvider);
    final draft = session.activeConstat;
    final scans = {
      for (final scan in session.scans) scan.id: scan,
      for (final raw in draft?.photoScansSnapshot ?? const [])
        if (DocumentScan.tryFromJson(raw) case final DocumentScan scan)
          scan.id: scan,
    };
    for (final id in draft?.photoScanIds ?? const <String>[]) {
      final scan = scans[id];
      if (scan == null) continue;
      final path = scan.localFilePath;
      final prediction = _readSavedPrediction(scan);
      for (final slot in _DamagePhotoSlot.values) {
        if (scan.extractedData?['label'] == slot.label) {
          _photoStates[slot] = _DamagePhotoState(
            localFile: path == null ? null : File(path),
            original: scan,
            prediction: prediction,
          );
        }
      }
    }

    if (_photoStates[_DamagePhotoSlot.frontVehicle]?.original == null &&
        _photoStates[_DamagePhotoSlot.damageCloseUp]?.original != null) {
      _selectedSlot = _DamagePhotoSlot.damageCloseUp;
    }

    // njibou old notes ken mawjoudin
    final existingNote = draft?.notes ?? '';

    // n3abbiw evidence note mel old notes
    _evidenceNoteController = TextEditingController(
      text: _extractEvidenceNote(existingNote),
    );
  }

  DamagePrediction? _readSavedPrediction(DocumentScan scan) {
    final data = scan.extractedData;
    if (data == null) return null;
    final endpoint = Uri.parse(LocalBackendConfig.baseUrl);
    if (data['prediction'] case final Map legacy) {
      return DamagePrediction.fromJson(
        Map<String, dynamic>.from(legacy),
        endpoint: endpoint,
      );
    }
    if (data['results'] case final List results) {
      return DamagePrediction.fromJson({
        'conf': data['confidence'],
        'damage_detected': data['damageDetected'],
        'total_detections': data['totalDetections'],
        'cost_estimation': data['costEstimation'],
        'results': [
          for (final result in results.whereType<Map>())
            {
              'damage_detected': result['damageDetected'],
              'detections_count': result['detectionsCount'],
              'annotated_image_url':
                  result['annotatedImageUrl'] ?? data['annotatedImageUrl'],
              'status': result['status'],
              'severity': result['severity'],
              'detections': [
                if (result['detections'] case final List detections)
                  for (final item in detections.whereType<Map>())
                    {
                      'class_id': item['classId'],
                      'class_name': item['className'],
                      'confidence': item['confidence'],
                      'confidence_percent': item['confidencePercent'],
                      'panel': item['panel'],
                      'severity': item['severity'],
                      'review_required': item['reviewRequired'],
                      if (item['costMin'] != null && item['costMax'] != null)
                        'cost_information': {
                          'min': item['costMin'],
                          'max': item['costMax'],
                          'complete': item['costComplete'],
                        },
                    },
              ],
            },
        ],
      }, endpoint: endpoint);
    }
    return null;
  }

  @override
  void dispose() {
    // nfas5ou controller bech ma ysirch memory leak
    _evidenceNoteController.dispose();
    super.dispose();
  }

  Future<void> _continueToReconstruction() async {
    final draft = ref.read(appSessionProvider).activeConstat;
    if (draft == null || _saving) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(appSessionProvider.notifier)
          .saveDamageDraft(evidenceNote: _evidenceNoteController.text.trim());
      if (mounted) context.push(RouteNames.accidentReconstructionPath);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Impossible d’enregistrer le brouillon. Réessayez.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ta5tar image w tba3thha lel damage API
  Future<void> _pickAndAnalyze(
    _DamagePhotoSlot slot,
    ImageSource source,
  ) async {
    // state actuel mte3 slot
    final currentState = _photoStates[slot] ?? const _DamagePhotoState();

    // ken deja fama upload/analyse, nوقفou
    if (_photoStates.values.any((state) => state.isUploading)) return;
    final captureSession = ref.read(appSessionProvider);

    try {
      // na5dhou image men camera wala gallery
      final pickedFile = await _imagePicker.pickImage(
        context,
        source: source,
        imageQuality: 90,
      );

      // ken user cancel, ma na3mlou chay
      if (pickedFile == null || !mounted) return;

      // n7awlou picked file l File
      final image = File(pickedFile.path);

      // source label: camera wala gallery
      final sourceLabel = source == ImageSource.camera ? 'camera' : 'gallery';

      // nupdatew local UI state: image selected + loading
      setState(() {
        _photoStates[slot] = currentState.copyWith(
          localFile: image,
          source: sourceLabel,
          isUploading: true,
          clearPrediction: true,
          clearError: true,
        );
      });

      // njibou vehicle + constat info bech nba3thom lel API
      final session = ref.read(appSessionProvider);
      final vehicle = session.mainVehicleProfile;
      final draft = session.activeConstat;

      final snapshot =
          draft != null &&
              draft.userId == session.currentUser.id &&
              session.correctionSessionConstat == null
          ? draft.vehicleSnapshot
          : null;

      String? snapshotText(String key) {
        final value = snapshot?[key];
        return value is String && value.trim().isNotEmpty ? value.trim() : null;
      }

      final location = session.activeConstat?.accidentLocation;
      final region = location != null && location.isNotEmpty
          ? location.split(' -').first.trim()
          : null;

      const unavailableMessage =
          'Photo conservée. Le service d’analyse des dommages est indisponible.';
      final linkAnalysis =
          LocalBackendConfig.enabled &&
          LocalBackendConfig.aiEnabled &&
          session.correctionSessionConstat == null;
      // Secure the original and linked scan before analysis can fail or the
      // application can close. YOLO remains optional enrichment.
      final original = await ref
          .read(appSessionProvider.notifier)
          .recordDamagePhotoEvidence(
            label: slot.label,
            source: sourceLabel,
            localFilePath: image.path,
            annotatedImageUrl: null,
            damageDetected: false,
            extractedData:
                LocalBackendConfig.enabled && !LocalBackendConfig.aiEnabled
                ? const {'analysisStatus': 'unavailable'}
                : const {'analysisStatus': 'pending'},
            scanNote:
                LocalBackendConfig.enabled && !LocalBackendConfig.aiEnabled
                ? unavailableMessage
                : '',
            evidenceNote: _evidenceNoteController.text.trim(),
            expectedOwnerUid: captureSession.currentUser.id,
            expectedConstatId: captureSession.activeConstat?.id,
            publishOriginal: linkAnalysis,
          );
      if (!mounted) return;

      if (LocalBackendConfig.enabled && !LocalBackendConfig.aiEnabled) {
        setState(() {
          _photoStates[slot] = (_photoStates[slot] ?? currentState).copyWith(
            localFile: File(original.localFilePath!),
            isUploading: false,
            error: unavailableMessage,
          );
        });
        return;
      }

      // nبعثou image lel damage prediction service m3a vehicle metadata
      setState(() {
        _photoStates[slot] = (_photoStates[slot] ?? currentState).copyWith(
          isAnalyzing: true,
        );
      });
      final prediction = await ref
          .read(damagePredictionServiceProvider)
          .predict(
            File(original.localFilePath!),
            vehicleMake: snapshot != null
                ? snapshotText('brand')
                : vehicle?.brand,
            vehicleModel: snapshot != null
                ? snapshotText('model')
                : vehicle?.model,
            vehicleVin: snapshotText('vin'),
            region: region,
            constatId: linkAnalysis ? original.evidence!.constatId : null,
            scanId: linkAnalysis ? original.id : null,
            label: slot.label,
          );
      if (!mounted) return;

      // n7adhrou note line mel prediction result
      final noteLine = _noteLineFor(slot, prediction);

      // nzidou wala nupdatew generated note fi evidence note
      _upsertGeneratedNote(slot, noteLine);

      // nsajlou damage photo evidence fi app session
      // hethi tzid scan, upload local photo, w torbtou bel constat
      await ref
          .read(appSessionProvider.notifier)
          .recordDamagePhotoEvidence(
            label: slot.label,
            source: sourceLabel,
            localFilePath: original.localFilePath!,
            annotatedImageUrl: prediction.annotatedImageUrl,
            damageDetected: prediction.damageDetected,
            extractedData: prediction.toScanData(),
            scanNote: noteLine,
            evidenceNote: _evidenceNoteController.text.trim(),
            confidenceScore: prediction.bestConfidence,
            scanId: original.id,
            expectedOwnerUid: original.userId,
            expectedConstatId: captureSession.activeConstat?.id,
          );

      if (!mounted) return;

      // nupdatew UI b prediction result
      setState(() {
        _photoStates[slot] = (_photoStates[slot] ?? currentState).copyWith(
          prediction: prediction,
          original: original,
          isUploading: false,
          clearError: true,
        );
      });
    } catch (error) {
      if (!mounted) return;

      // ken API wala picker tfشل, nwarriw error
      setState(() {
        _photoStates[slot] = (_photoStates[slot] ?? currentState).copyWith(
          isUploading: false,
          error: _friendlyError(error),
        );
      });
    }
  }

  // tzid note generated wala tbadlou ken deja mawjoud l nafs slot
  void _upsertGeneratedNote(_DamagePhotoSlot slot, String noteLine) {
    final prefix = '${slot.label}:';

    // n7adhrou lines w na7iw old line mte3 nafs slot
    final lines = _evidenceNoteController.text
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.startsWith(prefix))
        .toList();

    // nzidou note jdida
    lines.add(noteLine);

    // nupdatew text controller
    final text = lines.join('\n');
    _evidenceNoteController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  // ta3mel note line mel slot w prediction summary
  String _noteLineFor(_DamagePhotoSlot slot, DamagePrediction prediction) {
    return '${slot.label}: ${prediction.summary}';
  }

  // tnadhaf error message
  String _friendlyError(Object error) {
    return error
        .toString()
        .replaceFirst('Exception: ', '')
        .replaceFirst('DamagePredictionException: ', '');
  }

  @override
  Widget build(BuildContext context) {
    // session mte3 app
    final session = ref.watch(appSessionProvider);

    // active constat draft
    final draft = session.activeConstat;

    // nombre mte3 scans/photos linked bel constat
    final linkedCount = {
      ...?draft?.photoScanIds,
      ...?draft?.supportingDocumentScanIds,
    }.length;

    // true ken fama photo currently analyzing/uploading
    final isUploading = _photoStates.values.any((state) => state.isUploading);

    return AppPageScaffold(
      title: 'Photos & dégâts',
      subtitle: LocalBackendConfig.enabled
          ? 'Preuves photographiques'
          : 'Analyse IA des dommages',
      currentStep: 6,
      totalSteps: 9,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Prenez une vue du véhicule et un gros plan. '
            'L’analyse démarre après la sélection de chaque photo.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            children: [
              for (final slot in _DamagePhotoSlot.values)
                ChoiceChip(
                  avatar: _EvidenceThumbnail(
                    slot: slot,
                    state: _photoStates[slot]!,
                  ),
                  label: Text(switch (slot) {
                    _DamagePhotoSlot.frontVehicle => 'Vue d’ensemble',
                    _DamagePhotoSlot.damageCloseUp => 'Gros plan',
                  }),
                  selected: slot == _selectedSlot,
                  onSelected: (_) => setState(() => _selectedSlot = slot),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Stack(
            fit: StackFit.passthrough,
            children: [
              for (final slot in _DamagePhotoSlot.values)
                Offstage(
                  key: ValueKey(slot),
                  offstage: slot != _selectedSlot,
                  child: TickerMode(
                    enabled: slot == _selectedSlot,
                    child: _DamageEvidenceCard(
                      slot: slot,
                      state: _photoStates[slot]!,
                      busy: isUploading,
                      onCamera: () => _pickAndAnalyze(slot, ImageSource.camera),
                      onGallery: () =>
                          _pickAndAnalyze(slot, ImageSource.gallery),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '$linkedCount photo(s) / scan(s) lié(s) au constat',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.lg),

          // section mte3 damage note
          SectionCard(
            title: 'Note de dégâts',
            subtitle:
                'Pré-remplie par l\'IA, modifiable avant la vérification.',
            icon: Icons.edit_note_outlined,
            iconColor: AppColors.primary,
            child: AppTextInput(
              label: 'Note d\'observation',
              controller: _evidenceNoteController,
              maxLines: 4,
              hint:
                  'Décrivez l\'impact visible, l\'angle, ou tout élément utile',
            ),
          ),
          const SizedBox(height: 16),

          SectionCard(
            title: 'Actions',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppButton(
                  label: 'Continuer vers la reconstitution',
                  icon: Icons.arrow_forward_rounded,
                  onPressed: isUploading || _saving
                      ? null
                      : _continueToReconstruction,
                ),

                if (isUploading) ...[
                  const SizedBox(height: 10),
                  Text(
                    LocalBackendConfig.enabled
                        ? 'Enregistrement de la photo en cours…'
                        : 'Analyse IA en cours, veuillez patienter...',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 12),

                AppButton(
                  label: 'Retour aux informations assurance',
                  icon: Icons.arrow_back_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => context.canPop()
                      ? context.pop()
                      : context.go(RouteNames.insuranceInfoPath),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// slots mte3 damage photos
enum _DamagePhotoSlot { frontVehicle, damageCloseUp }

// extension t3tina label/hint/icon lel kol slot
extension _DamagePhotoSlotDetails on _DamagePhotoSlot {
  // label mte3 slot
  String get label {
    return switch (this) {
      _DamagePhotoSlot.frontVehicle => 'Vue du véhicule',
      _DamagePhotoSlot.damageCloseUp => 'Gros plan dégâts',
    };
  }

  // hint mte3 slot
  String get hint {
    return switch (this) {
      _DamagePhotoSlot.frontVehicle => 'Photo large du véhicule accidenté',
      _DamagePhotoSlot.damageCloseUp => 'Photo rapprochée de la zone impactée',
    };
  }

  // icon mte3 slot
  IconData get icon {
    return switch (this) {
      _DamagePhotoSlot.frontVehicle => Icons.directions_car_filled_outlined,
      _DamagePhotoSlot.damageCloseUp => Icons.center_focus_strong_outlined,
    };
  }
}

// local UI state mte3 photo slot
class _DamagePhotoState {
  const _DamagePhotoState({
    this.localFile,
    this.original,
    this.source,
    this.prediction,
    this.isUploading = false,
    this.isAnalyzing = false,
    this.error,
  });

  // local image file selected
  final File? localFile;
  final DocumentScan? original;

  // source: camera wala gallery
  final String? source;

  // prediction result men damage API
  final DamagePrediction? prediction;

  // true waqt analyzing/uploading
  final bool isUploading;
  final bool isAnalyzing;

  // error message ken fama problem
  final String? error;

  // copyWith ta3mel state jdida m3a update mou3ayen
  _DamagePhotoState copyWith({
    File? localFile,
    DocumentScan? original,
    String? source,
    DamagePrediction? prediction,
    bool? isUploading,
    bool? isAnalyzing,
    String? error,
    bool clearPrediction = false,
    bool clearError = false,
  }) {
    return _DamagePhotoState(
      localFile: localFile ?? this.localFile,
      original: original ?? this.original,
      source: source ?? this.source,
      prediction: clearPrediction ? null : prediction ?? this.prediction,
      isUploading: isUploading ?? this.isUploading,
      isAnalyzing: isUploading == false
          ? false
          : isAnalyzing ?? this.isAnalyzing,
      error: clearError ? null : error ?? this.error,
    );
  }
}

class _EvidenceThumbnail extends StatelessWidget {
  const _EvidenceThumbnail({required this.slot, required this.state});

  final _DamagePhotoSlot slot;
  final _DamagePhotoState state;

  @override
  Widget build(BuildContext context) {
    final file = state.localFile;
    if (file == null) {
      return Icon(
        state.original == null ? slot.icon : Icons.photo_outlined,
        size: 20,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppSpacing.xxs),
      child: Image.file(
        file,
        cacheWidth: 64,
        width: 24,
        height: 24,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => Icon(slot.icon, size: 20),
      ),
    );
  }
}

// card mte3 photo damage wa7da
class _DamageEvidenceCard extends StatelessWidget {
  const _DamageEvidenceCard({
    required this.slot,
    required this.state,
    required this.busy,
    required this.onCamera,
    required this.onGallery,
  });

  // slot type
  final _DamagePhotoSlot slot;

  // state mte3 slot
  final _DamagePhotoState state;
  final bool busy;

  // action camera
  final VoidCallback onCamera;

  // action gallery
  final VoidCallback onGallery;

  @override
  Widget build(BuildContext context) {
    final prediction = state.prediction;

    // text yوضح source/hint
    final source = state.source == null
        ? slot.hint
        : '${slot.hint} - ${state.source == 'camera' ? 'Caméra' : 'Galerie'}';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.05),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // card header: icon, label, source w status
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // icon box
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Icon(slot.icon, size: 22, color: AppColors.trustBlue),
              ),
              const SizedBox(width: 12),

              // title w source
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      slot.label,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      source,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _DamageStatusPill(state: state),
          ),
          const SizedBox(height: AppSpacing.xs),
          _DamageImagePreview(key: ValueKey(slot), state: state, slot: slot),
          const SizedBox(height: 12),

          // camera/upload buttons
          _DamagePhotoActions(
            isUploading: busy,
            onCamera: onCamera,
            onGallery: onGallery,
          ),

          // prediction summary ken mawjoud
          if (prediction != null) ...[
            const SizedBox(height: 12),
            AxioraReveal(child: _DamageResultSummary(prediction: prediction)),
            if (prediction.costEstimation?.hasEstimation == true) ...[
              const SizedBox(height: 8),
              _CostEstimationCard(estimation: prediction.costEstimation!),
            ],
          ],

          // error ken mawjoud
          if (state.error != null) ...[
            const SizedBox(height: 12),
            _DamageError(message: state.error!),
          ],
        ],
      ),
    );
  }
}

// buttons camera w upload, responsive حسب width
class _DamagePhotoActions extends StatelessWidget {
  const _DamagePhotoActions({
    required this.isUploading,
    required this.onCamera,
    required this.onGallery,
  });

  // ken width sghir, buttons ywaliw stacked
  static const double _stackedBreakpoint = 360;

  // true waqt upload/analyse
  final bool isUploading;

  // action camera
  final VoidCallback onCamera;

  // action gallery
  final VoidCallback onGallery;

  @override
  Widget build(BuildContext context) {
    // camera button
    final cameraButton = AppButton(
      label: 'Prendre une photo',
      icon: Icons.photo_camera_outlined,
      onPressed: isUploading ? null : onCamera,
    );

    final uploadButton = AppButton(
      label: 'Importer',
      icon: Icons.photo_library_outlined,
      variant: AppButtonVariant.secondary,
      onPressed: isUploading ? null : onGallery,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // ken espace sghir, nwarriw buttons vertical
        if (constraints.maxWidth < _stackedBreakpoint) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [cameraButton, const SizedBox(height: 10), uploadButton],
          );
        }

        // sinon nwarriw buttons horizontal
        return Row(
          children: [
            Expanded(child: cameraButton),
            const SizedBox(width: 10),
            Expanded(child: uploadButton),
          ],
        );
      },
    );
  }
}

// preview mte3 selected image wala annotated image
class _DamageImagePreview extends StatefulWidget {
  const _DamageImagePreview({
    super.key,
    required this.state,
    required this.slot,
  });

  // state mte3 photo
  final _DamagePhotoState state;

  // slot mte3 photo
  final _DamagePhotoSlot slot;

  @override
  State<_DamageImagePreview> createState() => _DamageImagePreviewState();
}

class _DamageImagePreviewState extends State<_DamageImagePreview> {
  bool _annotated = true;
  _DamagePhotoState get photoState => widget.state;

  Widget _photo() {
    final annotation = photoState.prediction?.annotatedImageUrl;
    final local = photoState.localFile;
    final original = photoState.original;
    if (_annotated && annotation != null) {
      return AuthAwareImage(
        url: annotation,
        fit: BoxFit.contain,
        loadingBuilder: (context, child) =>
            _ImageLoadingPlaceholder(localFile: local),
        errorBuilder: (context, error, stackTrace) => _ImageFallback(
          localFile: local,
          message: 'Résultat annoté indisponible',
        ),
      );
    }
    if (local != null) return Image.file(local, fit: BoxFit.contain);
    if (original != null) {
      return ConstatEvidenceImage(scan: original, fit: BoxFit.contain);
    }
    return _EmptyDamagePhoto(slot: widget.slot);
  }

  void _expand(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: AppColors.deepNavy,
          appBar: AppBar(
            title: Text(widget.slot.label),
            foregroundColor: AppColors.darkTextPrimary,
            backgroundColor: AppColors.deepNavy,
          ),
          body: SafeArea(
            child: InteractiveViewer(
              maxScale: 4,
              child: SizedBox.expand(child: _photo()),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasOriginal =
        photoState.localFile != null || photoState.original != null;
    final hasAnnotations = photoState.prediction?.annotatedImageUrl != null;
    final canExpand = hasOriginal || hasAnnotations;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: ColoredBox(
        color: AppColors.deepNavy,
        child: SizedBox(
          height: 256,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _photo(),
              if (photoState.isAnalyzing)
                const ColoredBox(
                  color: Color(0xA6080F20),
                  child: AxioraScanActivity(
                    icon: Icons.directions_car_outlined,
                    label: 'Analyse IA en cours…',
                  ),
                )
              else if (photoState.isUploading)
                const PositionedDirectional(
                  start: AppSpacing.sm,
                  bottom: AppSpacing.sm,
                  child: AppBadge(
                    label: 'Enregistrement de la photo…',
                    icon: Icons.sync,
                  ),
                )
              else if (canExpand)
                PositionedDirectional(
                  end: AppSpacing.xs,
                  bottom: AppSpacing.xs,
                  child: IconButton.filledTonal(
                    tooltip: 'Afficher la photo en plein écran',
                    onPressed: () => _expand(context),
                    icon: const Icon(Icons.fullscreen_rounded),
                  ),
                ),
              if (!photoState.isUploading && hasOriginal && hasAnnotations)
                PositionedDirectional(
                  end: AppSpacing.xs,
                  top: AppSpacing.xs,
                  child: IconButton.filledTonal(
                    tooltip: _annotated
                        ? 'Voir la photo originale'
                        : 'Voir la photo annotée',
                    icon: Icon(
                      _annotated ? Icons.photo_outlined : Icons.layers_outlined,
                    ),
                    onPressed: () => setState(() => _annotated = !_annotated),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// loading placeholder waqt image network loading
class _ImageLoadingPlaceholder extends StatelessWidget {
  const _ImageLoadingPlaceholder({required this.localFile});

  // local image backup
  final File? localFile;

  @override
  Widget build(BuildContext context) {
    // ken fama local image, nwarriwha m3a loading overlay
    if (localFile != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.file(localFile!, fit: BoxFit.contain),
          Container(
            color: Colors.white.withValues(alpha: 0.60),
            child: const Center(child: CircularProgressIndicator()),
          ),
        ],
      );
    }

    // sinon loading simple
    return const Center(child: CircularProgressIndicator());
  }
}

// fallback ken annotated image ma tloadich
class _ImageFallback extends StatelessWidget {
  const _ImageFallback({required this.localFile, required this.message});

  // local image backup
  final File? localFile;

  // fallback message
  final String message;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // nwarriw local image ken mawjoud
        if (localFile != null)
          Image.file(localFile!, fit: BoxFit.contain)
        else
          Container(color: AppColors.background),

        // message overlay
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: Colors.black.withValues(alpha: 0.58),
            child: Text(
              message,
              style: const TextStyle(color: Colors.white),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}

// placeholder ken ma famech image selected
class _EmptyDamagePhoto extends StatelessWidget {
  const _EmptyDamagePhoto({required this.slot});

  final _DamagePhotoSlot slot;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.gutter),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(slot.icon, size: 34, color: AppColors.aiCyan),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Aucune photo',
              textAlign: TextAlign.center,
              style: text.titleMedium?.copyWith(
                color: AppColors.darkTextPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// pill ywarri status mte3 photo slot
class _DamageStatusPill extends StatelessWidget {
  const _DamageStatusPill({required this.state});

  // state mte3 photo
  final _DamagePhotoState state;

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (state) {
      _DamagePhotoState(isUploading: true) => (
        'Analyse en cours',
        Icons.hourglass_top,
        AppColors.trustBlue,
      ),
      _DamagePhotoState(error: final String _) => (
        'Erreur',
        Icons.error_outline,
        AppColors.error,
      ),
      _DamagePhotoState(prediction: null) => (
        'Non analysé',
        Icons.photo_outlined,
        AppColors.textMuted,
      ),
      _ => ('Analyse terminée', Icons.check_circle_outline, AppColors.success),
    };
    return AppBadge(
      label: label,
      icon: icon,
      backgroundColor: color.withValues(alpha: .10),
      foregroundColor: color,
    );
  }
}

// summary mte3 damage prediction
class _DamageResultSummary extends StatelessWidget {
  const _DamageResultSummary({required this.prediction});

  // prediction jeya mel damage API
  final DamagePrediction prediction;

  @override
  Widget build(BuildContext context) {
    // detections mte3 primary result
    final detections = prediction.primaryResult?.detections ?? const [];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  prediction.damageDetected
                      ? Icons.auto_awesome_outlined
                      : Icons.verified_outlined,
                  size: 18,
                  color: prediction.damageDetected
                      ? AppColors.trustBlue
                      : AppColors.success,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Analyse IA des dégâts',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      prediction.damageDetected
                          ? '${prediction.totalDetections} dégât(s) détecté(s)'
                          : 'Aucun dégât visible détecté',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            prediction.summary,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
              height: 1.45,
            ),
          ),

          if (prediction.bestConfidencePercent != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _SoftChip(
                  label:
                      'Confiance ${prediction.bestConfidencePercent!.toStringAsFixed(1)}%',
                  color: AppColors.trustBlue,
                ),
                _SoftChip(
                  label: 'Sévérité ${_severityLabel(prediction)}',
                  color: _severityColor(prediction),
                ),
              ],
            ),
          ],

          if (detections.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Dégâts détectés',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: detections
                  .map((detection) => _DetectionChip(detection: detection))
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }
}

class _SoftChip extends StatelessWidget {
  const _SoftChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

String _severityLabel(DamagePrediction prediction) {
  if (prediction.severity != null) return prediction.severity!;
  return switch (prediction.costEstimation?.recommendedLevel) {
    'haut' => 'élevée',
    'moyenne' => 'moyenne',
    'bas' => 'faible',
    _ => 'non déterminée',
  };
}

Color _severityColor(DamagePrediction prediction) {
  return switch (_severityLabel(prediction)) {
    'élevée' => AppColors.error,
    'moyenne' => AppColors.warning,
    _ => AppColors.success,
  };
}

// chip ywarri detection class w confidence
class _DetectionChip extends StatelessWidget {
  const _DetectionChip({required this.detection});

  // detection wa7da
  final DamageDetection detection;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.warningLight,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.26)),
      ),
      child: Text(
        '${detection.panel != null ? '${detection.panelDisplayName} — ' : ''}'
        '${detection.displayName} · ${detection.confidencePercent.toStringAsFixed(1)}%'
        '${detection.severity != null ? ' — ${detection.severity}' : ''}'
        '${detection.costMin != null && detection.costMax != null ? '\nPanneau : ${detection.costMin!.toStringAsFixed(0)}–${detection.costMax!.toStringAsFixed(0)} TND (indicatif${detection.costComplete ? '' : ', incomplet'})' : ''}'
        '${detection.reviewRequired ? '\nÀ vérifier' : ''}',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: AppColors.primary,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

// error UI mte3 damage API
class _DamageError extends StatelessWidget {
  const _DamageError({required this.message});

  // error message
  final String message;

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: errorColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: errorColor.withValues(alpha: 0.24)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // error icon
          Icon(Icons.error_outline_rounded, color: errorColor, size: 18),
          const SizedBox(width: 8),

          // error text
          Expanded(
            child: Text(
              message,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: errorColor),
            ),
          ),
        ],
      ),
    );
  }
}

// testخرج evidence note men notes existing
String _extractEvidenceNote(String notes) {
  const marker = 'Evidence note:';
  final index = notes.indexOf(marker);
  if (index == -1) return '';

  return notes.substring(index + marker.length).trim();
}

// card twarri cost estimation jeya mel backend
class _CostEstimationCard extends StatelessWidget {
  const _CostEstimationCard({required this.estimation});

  final CostEstimation estimation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // header
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.successLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.payments_outlined,
                  size: 18,
                  color: AppColors.success,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Estimation des réparations',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),

          if (repairEstimateValues(estimation).isNotEmpty) ...[
            const SizedBox(height: 12),
            RepairEstimateValues(
              estimation: estimation,
              backgroundColor: AppColors.background,
              borderColor: AppColors.border,
              labelColor: AppColors.textSecondary,
              valueColor: AppColors.primary,
              borderRadius: 10,
            ),
          ],

          const SizedBox(height: 12),
          Text(
            'Estimation indicative à confirmer par un expert.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),

          // data source
          if (estimation.dataSource != null) ...[
            const SizedBox(height: 6),
            Text(
              'Source: ${estimation.dataSource}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],

          // vehicle make / model / year
          if (estimation.vehicleMake != null ||
              estimation.vehicleModel != null ||
              estimation.vehicleYear != null) ...[
            const SizedBox(height: 4),
            Text(
              [
                estimation.vehicleMake,
                estimation.vehicleModel,
                estimation.vehicleYear?.toString(),
              ].whereType<String>().join(' '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],

          // warnings
          if (estimation.warnings.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...estimation.warnings.map(
              (w) => Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.info_outline,
                      size: 14,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        w,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
