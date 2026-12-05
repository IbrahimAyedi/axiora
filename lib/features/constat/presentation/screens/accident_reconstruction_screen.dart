import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../core/models/constat.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../domain/models/reconstruction_geometry.dart';
import '../../domain/models/reconstruction_scene.dart';
import '../widgets/reconstruction/reconstruction_canvas.dart';
import '../widgets/reconstruction/reconstruction_controller.dart';
import '../widgets/reconstruction/reconstruction_controls.dart';

class AccidentReconstructionScreen extends ConsumerStatefulWidget {
  const AccidentReconstructionScreen({this.returnToReview = false, super.key});

  final bool returnToReview;

  @override
  ConsumerState<AccidentReconstructionScreen> createState() =>
      _AccidentReconstructionScreenState();
}

class _AccidentReconstructionScreenState
    extends ConsumerState<AccidentReconstructionScreen> {
  late final String _owner;
  late final String? _draftId;
  late final ReconstructionController _editor;
  bool _validating = false;
  bool _saveFailed = false;
  int _editRevision = 0;

  @override
  void initState() {
    super.initState();
    final session = ref.read(appSessionProvider);
    final draft = session.activeConstat;
    _owner = session.currentUser.id;
    _draftId = draft?.id;
    _editor = ReconstructionController(
      draft?.officialForm.reconstruction ?? ReconstructionScene(),
      onEdit: (scene) => unawaited(_saveProgress(scene)),
    );
  }

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  Future<void> _saveProgress(ReconstructionScene scene) async {
    final revision = ++_editRevision;
    try {
      await _save(scene);
      if (mounted && revision == _editRevision && _saveFailed) {
        setState(() => _saveFailed = false);
      }
    } catch (_) {
      if (mounted && revision == _editRevision) {
        setState(() => _saveFailed = true);
      }
    }
  }

  Future<void> _save(ReconstructionScene scene, {bool validate = false}) => ref
      .read(appSessionProvider.notifier)
      .saveReconstructionDraft(
        ownerUid: _owner,
        constatId: _draftId!,
        scene: scene,
        validate: validate,
      );

  void _message(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  void _review() {
    if (widget.returnToReview && context.canPop()) {
      context.pop();
    } else if (widget.returnToReview) {
      context.go(RouteNames.constatReviewPath);
    } else {
      context.push('${RouteNames.constatReviewPath}?origine=reconstitution');
    }
  }

  Future<void> _validate(bool withThirdParty) async {
    final scene = _editor.scene;
    final error = scene.validationError(withThirdParty: withThirdParty);
    if (error != null) {
      _message(error);
      return;
    }
    if (scene.validated && !_saveFailed) {
      _review();
      return;
    }
    if (officialSketch(scene).length > maxOfficialSketchPoints) {
      _message('La scène est trop détaillée. Retirez quelques éléments.');
      return;
    }
    setState(() => _validating = true);
    try {
      await _save(scene, validate: true);
      if (!mounted) return;
      final session = ref.read(appSessionProvider);
      if (session.currentUser.id != _owner ||
          session.activeConstat?.id != _draftId) {
        return;
      }
      _editor.markValidated(
        session.activeConstat!.officialForm.reconstruction!,
      );
      _saveFailed = false;
      _review();
    } catch (_) {
      if (mounted) {
        _message('Impossible d’enregistrer la reconstitution. Réessayez.');
      }
    } finally {
      if (mounted) setState(() => _validating = false);
    }
  }

  Future<bool> _confirmReplacement() async =>
      await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlay(context),
        builder: (context) => AlertDialog(
          title: const Text('Remplacer la scène ?'),
          content: const Text(
            'Les éléments actuels seront retirés. Vous pourrez annuler cette action.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remplacer'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _applyTemplate(
    ReconstructionTemplate template,
    bool withThirdParty,
  ) async {
    if (_editor.scene.elements.isNotEmpty && !await _confirmReplacement()) {
      return;
    }
    if (!mounted) return;
    _editor.replace(
      ReconstructionScene.template(template, withThirdParty: withThirdParty),
    );
  }

  Future<String?> _annotation([String initial = '']) async {
    final form = GlobalKey<FormState>();
    var value = initial;
    return showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlay(context),
      builder: (context) => AlertDialog(
        title: const Text('Annotation'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            maxLength: 24,
            decoration: const InputDecoration(labelText: 'Texte sur la scène'),
            onChanged: (text) => value = text,
            validator: (text) => reconstructionAnnotationError(text ?? ''),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, value.trim());
              }
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
  }

  Future<void> _add() async {
    final kind = await showReconstructionPalette(context);
    if (!mounted || kind == null) return;
    final text = kind == ReconstructionKind.annotation
        ? await _annotation()
        : '';
    if (!mounted || text == null) return;
    if (!_editor.add(kind, text: text)) {
      _message('La scène est limitée à 24 éléments.');
    }
  }

  Future<void> _rename() async {
    final text = await _annotation(_editor.selected!.text);
    if (mounted && text != null) _editor.rename(text);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(appSessionProvider);
    final active = session.activeConstat;
    final draft =
        active?.id == _draftId &&
            active?.userId == _owner &&
            session.currentUser.id == _owner &&
            active?.status == ConstatStatus.draft
        ? active
        : null;
    final form = draft?.officialForm;
    final withThirdParty = form?.hasThirdParty ?? false;
    final canKeepSketch =
        form != null &&
        form.reconstruction == null &&
        form.reconstructionError == null;

    return PopScope(
      canPop: !_validating,
      child: AppPageScaffold(
        title: 'Reconstitution',
        subtitle: 'Reconstitution de l’accident',
        currentStep: 7,
        totalSteps: 9,
        scrollBody: false,
        showBackButton: !_validating,
        body: form == null
            ? const Center(child: Text('Aucun brouillon actif.'))
            : ListenableBuilder(
                listenable: _editor,
                builder: (context, _) => AbsorbPointer(
                  absorbing: _validating,
                  child: LayoutBuilder(
                    builder: (context, limits) {
                      final edge = math.min(
                        limits.maxWidth - 32,
                        (limits.maxHeight * .58).clamp(50.0, 480.0),
                      );
                      return Column(
                        children: [
                          const SizedBox(height: 8),
                          SizedBox(
                            width: edge,
                            child: ReconstructionCanvas(
                              key: const ValueKey('reconstruction-board'),
                              controller: _editor,
                              onInvalidImpact: () => _message(
                                'Touchez la carrosserie du véhicule A.',
                              ),
                            ),
                          ),
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    _editor.placingImpact
                                        ? 'Touchez le véhicule A à l’endroit du choc initial.'
                                        : 'Touchez un élément pour le sélectionner, puis faites-le glisser.',
                                  ),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      ActionChip(
                                        avatar: const Icon(Icons.add),
                                        label: const Text('Ajouter'),
                                        onPressed: _add,
                                      ),
                                      PopupMenuButton<ReconstructionTemplate>(
                                        tooltip: 'Modèles de scènes',
                                        onSelected: (value) => _applyTemplate(
                                          value,
                                          withThirdParty,
                                        ),
                                        itemBuilder: (context) => [
                                          for (final template
                                              in ReconstructionTemplate.values)
                                            PopupMenuItem(
                                              value: template,
                                              child: Text(template.label),
                                            ),
                                        ],
                                        child: const Padding(
                                          padding: EdgeInsets.all(12),
                                          child: Text('Modèles'),
                                        ),
                                      ),
                                      ActionChip(
                                        avatar: const Icon(Icons.gps_fixed),
                                        label: Text(
                                          _editor.scene.impactA == null
                                              ? 'Placer le choc A'
                                              : 'Déplacer le choc A',
                                        ),
                                        onPressed:
                                            _editor.scene.vehicle(
                                                  ReconstructionKind.vehicleA,
                                                ) ==
                                                null
                                            ? null
                                            : _editor.startImpactPlacement,
                                      ),
                                    ],
                                  ),
                                  ReconstructionToolbar(
                                    controller: _editor,
                                    onReset: () => _applyTemplate(
                                      ReconstructionTemplate.blank,
                                      withThirdParty,
                                    ),
                                    onRename: _rename,
                                  ),
                                  if (_saveFailed)
                                    TextButton(
                                      onPressed: () =>
                                          _saveProgress(_editor.scene),
                                      child: const Text(
                                        'Réessayer la sauvegarde du brouillon',
                                      ),
                                    ),
                                  if (canKeepSketch) ...[
                                    const Text(
                                      'Un croquis a déjà été enregistré pour ce constat.',
                                    ),
                                    TextButton(
                                      onPressed: _review,
                                      child: const Text(
                                        'Continuer avec le croquis enregistré',
                                      ),
                                    ),
                                  ],
                                  TextButton(
                                    onPressed: () {
                                      if (context.canPop()) {
                                        context.pop();
                                      } else {
                                        context.go(
                                          widget.returnToReview
                                              ? RouteNames.constatReviewPath
                                              : RouteNames.photosDamagePath,
                                        );
                                      }
                                    },
                                    child: Text(
                                      widget.returnToReview
                                          ? 'Retour à la vérification'
                                          : 'Retour aux photos et dégâts',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                            child: AppButton(
                              label: _validating
                                  ? 'Enregistrement…'
                                  : 'Valider la reconstitution',
                              icon: Icons.check,
                              onPressed: _validating
                                  ? null
                                  : () => _validate(withThirdParty),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
      ),
    );
  }
}
