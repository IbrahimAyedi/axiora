import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/official_constat_form.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/features/constat/domain/models/reconstruction_geometry.dart';
import 'package:smart_constat/features/constat/domain/models/reconstruction_scene.dart';
import 'package:smart_constat/features/constat/presentation/widgets/reconstruction/reconstruction_canvas.dart';
import 'package:smart_constat/features/constat/presentation/widgets/reconstruction/reconstruction_controller.dart';
import 'package:smart_constat/features/constat/presentation/widgets/reconstruction/reconstruction_controls.dart';

import '../../support/local_backend_fixtures.dart';

void main() {
  test(
    'validation requires the declared parties and a deliberately placed impact',
    () {
      final editor = ReconstructionController(
        ReconstructionScene(),
        onEdit: (_) {},
      );
      addTearDown(editor.dispose);
      expect(
        editor.scene.validationError(withThirdParty: true),
        'Ajoutez le véhicule A.',
      );
      editor.add(ReconstructionKind.road);
      editor.add(ReconstructionKind.vehicleA);
      expect(
        editor.scene.validationError(withThirdParty: true),
        'Ajoutez le véhicule B.',
      );
      expect(
        editor.scene.validationError(withThirdParty: false),
        'Placez le choc initial sur le véhicule A.',
      );
      editor.add(ReconstructionKind.vehicleB);
      expect(
        editor.scene.validationError(withThirdParty: false),
        contains('Retirez le véhicule B'),
      );
      final vehicle = editor.scene.vehicle(ReconstructionKind.vehicleA)!;
      expect(editor.placeImpact(const Offset(0, 0)), isFalse);
      expect(editor.scene.impactA, isNull);
      expect(
        editor.placeImpact(vehicle.scenePoint(const Offset(.4, 0))),
        isTrue,
      );
      expect(editor.scene.validationError(withThirdParty: true), isNull);
      expect(
        officialImpactPoint(editor.scene.impactA!).x,
        closeTo(.804, .00001),
      );
      expect(officialImpactPoint(editor.scene.impactA!).y, closeTo(.5, .00001));

      editor.selectAt(vehicle.center);
      editor.rotate(math.pi / 2);
      final rotated = editor.scene.vehicle(ReconstructionKind.vehicleA)!;
      final globalImpact = impactScenePoint(rotated, editor.scene.impactA!);
      expect(globalImpact.dx, closeTo(rotated.center.dx, .00001));
      expect(globalImpact.dy, greaterThan(rotated.center.dy));
      editor.delete();
      expect(editor.scene.impactA, isNull);
      editor.undo();
      expect(editor.scene.impactA, isNotNull);
    },
  );

  test(
    'all scene templates can be edited and leave the initial impact unset',
    () {
      for (final template in ReconstructionTemplate.values) {
        final scene = ReconstructionScene.template(
          template,
          withThirdParty: true,
        );
        final editor = ReconstructionController(scene, onEdit: (_) {});
        addTearDown(editor.dispose);
        expect(scene.impactA, isNull);
        expect(scene.validated, isFalse);
        if (template == ReconstructionTemplate.blank) {
          expect(scene.elements, isEmpty);
        } else {
          expect(scene.vehicle(ReconstructionKind.vehicleA), isNotNull);
          expect(scene.vehicle(ReconstructionKind.vehicleB), isNotNull);
          expect(
            scene.elements.first.kind,
            template == ReconstructionTemplate.junction
                ? ReconstructionKind.intersection
                : ReconstructionKind.road,
          );
        }
        expect(editor.add(ReconstructionKind.crosswalk), isTrue);
        expect(editor.selected!.kind, ReconstructionKind.crosswalk);
        editor.delete();
        expect(editor.scene.elements.length, scene.elements.length);
      }
    },
  );

  test(
    'editable local scene round-trips and Fastify receives only legal strokes',
    () {
      final template = ReconstructionScene.template(
        ReconstructionTemplate.junction,
        withThirdParty: true,
      );
      final annotation = const ReconstructionElement(
        id: 9,
        kind: ReconstructionKind.annotation,
        center: Offset(.7, .2),
        angle: .3,
        scale: .85,
        text: 'Sortie école',
      ).copyWith();
      final scene = ReconstructionScene(
        elements: [...template.elements, annotation],
        impactA: const Offset(.4, -.12),
        validated: true,
      );
      final points = officialSketch(scene);
      final official = OfficialConstatForm(
        sketch: points,
        partyA: OfficialPartyForm(
          initialImpact: officialImpactPoint(scene.impactA!),
        ),
        partyB: const OfficialPartyForm(insuranceNumber: 'B-CONTRAT-TEST'),
        reconstruction: scene,
      );
      final original = decodeDraft(
        rawDraft(),
        'test-owner',
      ).copyWith(officialForm: official);
      final restored = Constat.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Json,
      );
      expect(restored.officialForm.reconstruction!.toJson(), scene.toJson());
      expect(restored.officialForm.reconstructionError, isNull);
      final payload = draftPayload(restored)['official_form'] as Json;
      expect(payload.containsKey('reconstruction'), isFalse);
      expect(
        (original.toJson(includeReconstruction: false)['officialForm'] as Json)
            .containsKey('reconstruction'),
        isFalse,
      );
      final sketch = (payload['sketch'] as List).cast<Json>();
      expect(sketch.length, inInclusiveRange(1, maxOfficialSketchPoints));
      expect(sketch.first['startsStroke'], isTrue);
      for (final point in sketch) {
        expect(point.keys, unorderedEquals(['x', 'y', 'startsStroke']));
        expect(point['x'], inInclusiveRange(0, 1));
        expect(point['y'], inInclusiveRange(0, 1));
      }
      final fromRemote = decodeDraft(
        rawDraft()..['official_form'] = payload,
        'test-owner',
      );
      expect(fromRemote.officialForm.reconstruction, isNull);
      expect(fromRemote.officialForm.reconstructionError, isNull);
      expect(
        fromRemote.officialForm.sketch.map((point) => point.toJson()),
        sketch,
      );
      expect(
        fromRemote.officialForm.partyA.initialImpact!.x,
        official.partyA.initialImpact!.x,
      );
      expect(ReconstructionScene.tryFromJson({'version': 99}), isNull);
    },
  );

  testWidgets(
    'canvas selects and drags while toolbar transforms, deletes and restores',
    (tester) async {
      var changes = 0;
      final editor = ReconstructionController(
        ReconstructionScene(),
        onEdit: (_) => changes++,
      );
      addTearDown(editor.dispose);
      editor.add(ReconstructionKind.road);
      editor.add(ReconstructionKind.vehicleA);
      editor.deselect();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: editor,
              builder: (_, _) => Column(
                children: [
                  SizedBox(
                    width: 300,
                    child: ReconstructionCanvas(
                      controller: editor,
                      onInvalidImpact: () {},
                    ),
                  ),
                  ReconstructionToolbar(
                    controller: editor,
                    onReset: () => editor.replace(ReconstructionScene()),
                    onRename: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(editor.selected, isNull);
      final canvas = tester.getRect(find.byType(ReconstructionCanvas));
      final start = editor.scene.vehicle(ReconstructionKind.vehicleA)!.center;
      final location = canvas.topLeft + start * canvas.width;
      await tester.tapAt(location);
      await tester.pumpAndSettle();
      expect(editor.selected!.kind, ReconstructionKind.vehicleA);
      final beforeDrag = changes;
      await tester.dragFrom(location, const Offset(30, -48));
      await tester.pumpAndSettle();
      expect(changes, beforeDrag + 1);
      expect(editor.selected!.center.dx, closeTo(start.dx + .1, .001));
      expect(editor.selected!.center.dy, closeTo(start.dy - .16, .001));

      Future<void> tool(String name) async {
        await tester.tap(find.byTooltip(name));
        await tester.pumpAndSettle();
      }

      await tool('Pivoter à droite');
      expect(editor.selected!.angle, closeTo(math.pi / 12, .00001));
      await tool('Agrandir');
      expect(editor.selected!.scale, 1.15);
      await tool('Supprimer cet élément');
      expect(editor.scene.vehicle(ReconstructionKind.vehicleA), isNull);
      await tool('Annuler la dernière action');
      expect(editor.scene.vehicle(ReconstructionKind.vehicleA)!.scale, 1.15);
      await tool('Rétablir la dernière action');
      expect(editor.scene.vehicle(ReconstructionKind.vehicleA), isNull);
      await tool('Réinitialiser la scène');
      expect(editor.scene.elements, isEmpty);
      await tool('Annuler la dernière action');
      expect(editor.scene.elements.single.kind, ReconstructionKind.road);
    },
  );
}
