import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../../../app/theme/app_colors.dart';
import '../../../../../app/theme/app_tokens.dart';
import '../../../../../core/models/official_constat_form.dart';
import '../../../domain/models/reconstruction_geometry.dart';
import '../../../domain/models/reconstruction_scene.dart';
import 'reconstruction_controller.dart';

class ReconstructionCanvas extends StatelessWidget {
  const ReconstructionCanvas({
    required this.controller,
    required this.onInvalidImpact,
    super.key,
  });

  final ReconstructionController controller;
  final VoidCallback onInvalidImpact;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 1,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final edge = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTapUp: (details) {
            final point = details.localPosition / edge;
            if (controller.placingImpact) {
              if (!controller.placeImpact(point)) onInvalidImpact();
            } else {
              controller.selectAt(point);
            }
          },
          onPanStart: (details) =>
              controller.beginDrag(details.localPosition / edge),
          onPanUpdate: (details) => controller.drag(details.delta / edge),
          onPanEnd: (_) => controller.endDrag(),
          onPanCancel: () => controller.endDrag(cancel: true),
          child: _board(controller.scene, selectedId: controller.selectedId),
        );
      },
    ),
  );
}

class ReconstructionPreview extends StatelessWidget {
  const ReconstructionPreview({required this.form, super.key});

  final OfficialConstatForm form;

  @override
  Widget build(BuildContext context) {
    final scene = form.reconstruction;
    return AspectRatio(
      aspectRatio: scene?.validated == true || form.sketch.isNotEmpty ? 1 : 2,
      child: _board(
        scene?.validated == true ? scene : null,
        sketch: form.sketch,
      ),
    );
  }
}

Widget _board(
  ReconstructionScene? scene, {
  int? selectedId,
  List<FormPoint> sketch = const [],
}) => ClipRRect(
  borderRadius: BorderRadius.circular(AppRadius.card),
  child: CustomPaint(
    painter: _ReconstructionPainter(
      scene: scene,
      selectedId: selectedId,
      sketch: sketch,
    ),
    child: const SizedBox.expand(),
  ),
);

class _ReconstructionPainter extends CustomPainter {
  const _ReconstructionPainter({
    this.scene,
    this.selectedId,
    required this.sketch,
  });

  final ReconstructionScene? scene;
  final int? selectedId;
  final List<FormPoint> sketch;

  @override
  void paint(Canvas canvas, Size size) {
    final board = Offset.zero & size;
    canvas.drawRect(
      board,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEDF4F8), Color(0xFFD8E5ED)],
        ).createShader(board),
    );
    final edge = size.width;
    final grid = Paint()..color = const Color(0x487C99AA);
    for (var i = 1; i < 16; i++) {
      final offset = edge * i / 16;
      canvas.drawLine(Offset(offset, 0), Offset(offset, size.height), grid);
      canvas.drawLine(Offset(0, offset), Offset(edge, offset), grid);
    }
    final active = scene;
    if (active == null) {
      final path = Path();
      for (final (index, point) in sketch.indexed) {
        final x = point.x * size.width;
        final y = point.y * size.height;
        if (index == 0 || point.startsStroke) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, _stroke(const Color(0xFF203957), 1.35));
      return;
    }

    ReconstructionElement? selected;
    for (final element in active.paintOrder) {
      if (element.id == selectedId) selected = element;
      final shapes = reconstructionShapes(element);
      Offset transform(Offset point) => element.scenePoint(point) * edge;
      if (element.kind == ReconstructionKind.road ||
          element.kind == ReconstructionKind.intersection) {
        _drawRoad(canvas, shapes.single, transform);
      } else if (element.kind.isVehicle) {
        _drawVehicle(canvas, shapes, transform);
      } else {
        final stroke = switch (element.kind) {
          ReconstructionKind.solidLine ||
          ReconstructionKind.dashedLine ||
          ReconstructionKind.laneDivider => const Color(0xFFF8FCFF),
          _ => null,
        };
        _drawShapes(canvas, shapes, transform, stroke: stroke);
      }
    }
    if (selected != null) {
      final bounds = Path();
      const corners = [
        Offset(-.55, -.58),
        Offset(.55, -.58),
        Offset(.55, .58),
        Offset(-.55, .58),
      ];
      for (final (index, corner) in corners.indexed) {
        final point = selected.scenePoint(corner) * edge;
        if (index == 0) {
          bounds.moveTo(point.dx, point.dy);
        } else {
          bounds.lineTo(point.dx, point.dy);
        }
      }
      bounds.close();
      canvas.drawPath(bounds, _stroke(Colors.white, 4));
      canvas.drawPath(bounds, _stroke(AppColors.electricBlue, 2));
      for (final corner in corners) {
        final point = selected.scenePoint(corner) * edge;
        canvas.drawCircle(point, 3.5, Paint()..color = Colors.white);
        canvas.drawCircle(point, 3.5, _stroke(AppColors.electricBlue, 1.5));
      }
    }
    final vehicle = active.vehicle(ReconstructionKind.vehicleA);
    final impact = active.impactA;
    if (vehicle != null && impact != null) {
      final center = impactScenePoint(vehicle, impact);
      _drawShapes(
        canvas,
        reconstructionInitialImpactShapes,
        (point) => (center + point * reconstructionImpactSize) * edge,
      );
    }
  }

  void _drawShapes(
    Canvas canvas,
    List<ReconstructionShape> shapes,
    Offset Function(Offset) transform, {
    Color? stroke,
  }) {
    for (final shape in shapes) {
      final path = Path()
        ..addPolygon(shape.points.map(transform).toList(), false);
      if (shape.fill case final color?) {
        canvas.drawPath(path, Paint()..color = color);
      }
      canvas.drawPath(
        path,
        _stroke(stroke ?? shape.stroke ?? const Color(0xFF203957), 1.35),
      );
    }
  }

  void _drawRoad(
    Canvas canvas,
    ReconstructionShape shape,
    Offset Function(Offset) transform,
  ) {
    final road = Path()..addPolygon(shape.points.map(transform).toList(), true);
    canvas.drawShadow(road, const Color(0x88425461), 3, false);
    final bounds = road.getBounds();
    canvas.drawPath(
      road,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF596C7B), Color(0xFF394B5B)],
        ).createShader(bounds),
    );
    canvas.save();
    canvas.clipPath(road);
    final asphalt = Paint()
      ..color = const Color(0x27D8E6EE)
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    final specks = <Offset>[
      for (double y = bounds.top + 4; y < bounds.bottom; y += 8)
        for (double x = bounds.left + 5; x < bounds.right; x += 9)
          Offset(x + (y.toInt() % 7), y),
    ];
    canvas.drawPoints(PointMode.points, specks, asphalt);
    canvas.restore();
    canvas.drawPath(road, _stroke(const Color(0xFFB8C7CB), 4));
    canvas.drawPath(road, _stroke(const Color(0xFFEDF4F8), 1));
  }

  void _drawVehicle(
    Canvas canvas,
    List<ReconstructionShape> shapes,
    Offset Function(Offset) transform,
  ) {
    // The body outline is also used by the official vector croquis.
    final body = shapes[4];
    final outline = Path()
      ..addPolygon(body.points.map(transform).toList(), true);
    canvas.drawShadow(outline, const Color(0xC90D1825), 4, false);
    for (final shape in shapes) {
      final path = Path()
        ..addPolygon(shape.points.map(transform).toList(), false);
      if (shape.fill case final color?) {
        final paint = Paint()..color = color;
        if (shape == body) {
          paint.shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(color, Colors.white, .32)!,
              color,
              Color.lerp(color, Colors.black, .26)!,
            ],
          ).createShader(outline.getBounds());
        }
        canvas.drawPath(path, paint);
      }
      canvas.drawPath(
        path,
        _stroke(shape.stroke ?? const Color(0xFF203957), 1.1),
      );
    }
  }

  Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  bool shouldRepaint(covariant _ReconstructionPainter oldDelegate) =>
      oldDelegate.scene != scene ||
      oldDelegate.selectedId != selectedId ||
      oldDelegate.sketch != sketch;
}
