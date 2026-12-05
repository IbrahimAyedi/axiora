import 'package:flutter/material.dart';

import '../../../../core/models/official_constat_form.dart';

class ImpactSelector extends StatelessWidget {
  const ImpactSelector({
    super.key,
    required this.value,
    required this.color,
    required this.onChanged,
  });
  final FormPoint? value;
  final Color color;
  final ValueChanged<FormPoint> onChanged;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Point de choc initial - touchez la silhouette'),
      const SizedBox(height: 8),
      AspectRatio(
        aspectRatio: 2.8,
        child: LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            onTapUp: (details) => onChanged(
              FormPoint(
                x: details.localPosition.dx / constraints.maxWidth,
                y: details.localPosition.dy / constraints.maxHeight,
              ),
            ),
            child: CustomPaint(
              painter: _VehiclePainter(value: value, color: color),
            ),
          ),
        ),
      ),
    ],
  );
}

class _VehiclePainter extends CustomPainter {
  const _VehiclePainter({required this.value, required this.color});
  final FormPoint? value;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        size.width * .12,
        size.height * .18,
        size.width * .76,
        size.height * .64,
      ),
      const Radius.circular(24),
    );
    canvas.drawRRect(body, Paint()..color = color.withValues(alpha: .12));
    canvas.drawRRect(
      body,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      Offset(size.width * .5, size.height * .18),
      Offset(size.width * .5, size.height * .82),
      Paint()..color = color.withValues(alpha: .5),
    );
    final point = value;
    if (point != null) {
      canvas.drawCircle(
        Offset(point.x * size.width, point.y * size.height),
        8,
        Paint()..color = Colors.red,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VehiclePainter oldDelegate) =>
      oldDelegate.value != value || oldDelegate.color != color;
}
