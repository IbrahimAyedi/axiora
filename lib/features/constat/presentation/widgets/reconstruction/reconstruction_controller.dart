import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../domain/models/reconstruction_geometry.dart';
import '../../../domain/models/reconstruction_scene.dart';

class ReconstructionController extends ChangeNotifier {
  ReconstructionController(this.scene, {required this.onEdit});

  final ValueChanged<ReconstructionScene> onEdit;
  ReconstructionScene scene;
  final _undo = <ReconstructionScene>[];
  final _redo = <ReconstructionScene>[];
  int? selectedId;
  bool placingImpact = false;
  ReconstructionScene? _beforeDrag;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  ReconstructionElement? get selected =>
      scene.elements.where((element) => element.id == selectedId).firstOrNull;

  bool add(ReconstructionKind kind, {String text = ''}) {
    final existing = kind.isVehicle ? scene.vehicle(kind) : null;
    if (existing != null) {
      selectedId = existing.id;
      placingImpact = false;
      notifyListeners();
      return true;
    }
    if (scene.elements.length >= ReconstructionScene.maxElements) return false;
    final id =
        scene.elements.fold(
          0,
          (maxId, element) => math.max(maxId, element.id),
        ) +
        1;
    final element = ReconstructionElement(
      id: id,
      kind: kind,
      center: const Offset(.5, .5) + Offset(0, (id % 5 - 2) * .085),
      text: text,
    ).copyWith();
    selectedId = id;
    _commit(
      ReconstructionScene(
        elements: [...scene.elements, element],
        impactA: scene.impactA,
      ),
    );
    return true;
  }

  void selectAt(Offset point) {
    selectedId = scene.paintOrder.reversed
        .where((item) => item.contains(point))
        .firstOrNull
        ?.id;
    notifyListeners();
  }

  void startImpactPlacement() {
    placingImpact = true;
    selectedId = scene.vehicle(ReconstructionKind.vehicleA)?.id;
    notifyListeners();
  }

  bool placeImpact(Offset point) {
    final vehicle = scene.vehicle(ReconstructionKind.vehicleA);
    if (vehicle == null) return false;
    final local = vehicle.localPoint(point);
    if (!isOnVehicleBody(local)) return false;
    placingImpact = false;
    _commit(
      ReconstructionScene(
        elements: scene.elements,
        impactA: vehicleImpactPoint(local),
      ),
    );
    return true;
  }

  void deselect() {
    placingImpact = false;
    selectedId = null;
    notifyListeners();
  }

  bool beginDrag(Offset point) {
    if (placingImpact) return false;
    selectAt(point);
    if (selected == null) return false;
    _beforeDrag = scene;
    return true;
  }

  void drag(Offset delta) {
    final element = selected;
    if (_beforeDrag == null || element == null) return;
    final next = element.copyWith(center: element.center + delta);
    if (next.center == element.center) return;
    scene = _withElement(next);
    notifyListeners();
  }

  void endDrag({bool cancel = false}) {
    final before = _beforeDrag;
    if (before == null) return;
    _beforeDrag = null;
    final moved =
        selected?.center !=
        before.elements
            .where((item) => item.id == selectedId)
            .firstOrNull
            ?.center;
    if (cancel || !moved) {
      scene = before;
      notifyListeners();
      return;
    }
    _record(before);
  }

  void rotate(double radians) => _editSelected(
    (element) => element.copyWith(angle: element.angle + radians),
  );
  void resize(double factor) => _editSelected(
    (element) => element.copyWith(scale: element.scale * factor),
  );
  void rename(String text) =>
      _editSelected((element) => element.copyWith(text: text));

  void delete() {
    final element = selected;
    if (element == null) return;
    _commit(
      ReconstructionScene(
        elements: scene.elements.where((item) => item.id != element.id),
        impactA: element.kind == ReconstructionKind.vehicleA
            ? null
            : scene.impactA,
      ),
    );
  }

  void replace(ReconstructionScene replacement) {
    selectedId = null;
    _commit(replacement);
  }

  void undo() {
    if (!canUndo) return;
    _redo.add(scene);
    scene = _asDraft(_undo.removeLast());
    _changed();
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(scene);
    scene = _asDraft(_redo.removeLast());
    _changed();
  }

  ReconstructionScene _asDraft(ReconstructionScene snapshot) =>
      ReconstructionScene(
        elements: snapshot.elements,
        impactA: snapshot.impactA,
      );

  void markValidated(ReconstructionScene validated) {
    scene = validated;
    notifyListeners();
  }

  ReconstructionScene _withElement(ReconstructionElement replacement) =>
      ReconstructionScene(
        elements: scene.elements.map(
          (item) => item.id == replacement.id ? replacement : item,
        ),
        impactA: scene.impactA,
      );

  void _editSelected(
    ReconstructionElement Function(ReconstructionElement) edit,
  ) {
    final element = selected;
    if (element == null) return;
    final next = edit(element);
    if (next.center == element.center &&
        next.angle == element.angle &&
        next.scale == element.scale &&
        next.text == element.text) {
      return;
    }
    _commit(_withElement(next));
  }

  void _commit(ReconstructionScene next) {
    final before = scene;
    scene = next;
    _record(before);
  }

  void _record(ReconstructionScene before) {
    _undo.add(before);
    if (_undo.length > 50) _undo.removeAt(0);
    _redo.clear();
    _changed();
  }

  void _changed() {
    if (selected == null) selectedId = null;
    placingImpact = false;
    onEdit(scene);
    notifyListeners();
  }
}
