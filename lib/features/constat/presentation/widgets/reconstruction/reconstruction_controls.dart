import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../app/theme/app_colors.dart';
import '../../../../../app/theme/app_tokens.dart';
import '../../../domain/models/reconstruction_scene.dart';
import 'reconstruction_controller.dart';

class ReconstructionToolbar extends StatelessWidget {
  const ReconstructionToolbar({
    required this.controller,
    required this.onReset,
    required this.onRename,
    super.key,
  });

  final ReconstructionController controller;
  final VoidCallback onReset;
  final VoidCallback onRename;

  @override
  Widget build(BuildContext context) {
    final selected = controller.selected;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              children: [
                IconButton(
                  tooltip: 'Annuler la dernière action',
                  onPressed: controller.canUndo ? controller.undo : null,
                  icon: const Icon(Icons.undo),
                ),
                IconButton(
                  tooltip: 'Rétablir la dernière action',
                  onPressed: controller.canRedo ? controller.redo : null,
                  icon: const Icon(Icons.redo),
                ),
                IconButton(
                  tooltip: 'Réinitialiser la scène',
                  onPressed: controller.scene.elements.isEmpty ? null : onReset,
                  color: AppColors.error,
                  icon: const Icon(Icons.restart_alt),
                ),
              ],
            ),
            if (selected != null) ...[
              Text(
                selected.kind == ReconstructionKind.annotation
                    ? selected.text
                    : selected.kind.label,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Wrap(
                children: [
                  IconButton(
                    tooltip: 'Pivoter à gauche',
                    onPressed: () => controller.rotate(-math.pi / 12),
                    icon: const Icon(Icons.rotate_left),
                  ),
                  IconButton(
                    tooltip: 'Pivoter à droite',
                    onPressed: () => controller.rotate(math.pi / 12),
                    icon: const Icon(Icons.rotate_right),
                  ),
                  IconButton(
                    tooltip: 'Réduire',
                    onPressed: () => controller.resize(1 / 1.15),
                    icon: const Icon(Icons.remove),
                  ),
                  IconButton(
                    tooltip: 'Agrandir',
                    onPressed: () => controller.resize(1.15),
                    icon: const Icon(Icons.add),
                  ),
                  if (selected.kind == ReconstructionKind.annotation)
                    IconButton(
                      tooltip: 'Modifier le texte',
                      onPressed: onRename,
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  IconButton(
                    tooltip: 'Supprimer cet élément',
                    onPressed: controller.delete,
                    icon: const Icon(Icons.delete_outline),
                  ),
                  IconButton(
                    tooltip: 'Désélectionner',
                    onPressed: controller.deselect,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<ReconstructionKind?> showReconstructionPalette(BuildContext context) =>
    showModalBottomSheet<ReconstructionKind>(
      context: context,
      sheetAnimationStyle: AppMotion.overlay(context),
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .72,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(
              'Ajouter un élément',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            _paletteGroup(context, 'Véhicules', [
              ReconstructionKind.vehicleA,
              ReconstructionKind.vehicleB,
            ]),
            _paletteGroup(context, 'Voirie', [
              ReconstructionKind.road,
              ReconstructionKind.intersection,
              ReconstructionKind.solidLine,
              ReconstructionKind.dashedLine,
              ReconstructionKind.laneDivider,
              ReconstructionKind.crosswalk,
            ]),
            _paletteGroup(context, 'Signalisation et obstacles', [
              ReconstructionKind.stop,
              ReconstructionKind.yieldSign,
              ReconstructionKind.trafficLight,
              ReconstructionKind.obstacle,
            ]),
            _paletteGroup(context, 'Circonstances', [
              ReconstructionKind.arrow,
              ReconstructionKind.collision,
              ReconstructionKind.annotation,
            ]),
          ],
        ),
      ),
    );

Widget _paletteGroup(
  BuildContext context,
  String label,
  List<ReconstructionKind> kinds,
) => Padding(
  padding: const EdgeInsets.only(top: 16),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final kind in kinds)
            ActionChip(
              label: Text(kind.label),
              onPressed: () => Navigator.of(context).pop(kind),
            ),
        ],
      ),
    ],
  ),
);
