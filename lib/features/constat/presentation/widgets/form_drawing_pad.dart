import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../../core/models/official_constat_form.dart';

class FormDrawingPad extends StatefulWidget {
  const FormDrawingPad({
    required this.points,
    required this.onChanged,
    this.height = 180,
    this.emptyLabel = 'Dessinez ici',
    this.maxPoints,
    super.key,
  });

  final List<FormPoint> points;
  final ValueChanged<List<FormPoint>> onChanged;
  final double height;
  final String emptyLabel;
  final int? maxPoints;

  @override
  State<FormDrawingPad> createState() => _FormDrawingPadState();
}

class _FormDrawingPadState extends State<FormDrawingPad> {
  late List<FormPoint> _points;
  bool _newStroke = true;

  @override
  void initState() {
    super.initState();
    _points = List.of(widget.points);
  }

  @override
  void didUpdateWidget(covariant FormDrawingPad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.points, widget.points) && _points.isEmpty) {
      _points = List.of(widget.points);
    }
  }

  void _add(Offset local, Size size) {
    if (size.width <= 0 ||
        size.height <= 0 ||
        (widget.maxPoints != null && _points.length >= widget.maxPoints!)) {
      return;
    }
    setState(() {
      _points.add(
        FormPoint(
          x: (local.dx / size.width).clamp(0, 1),
          y: (local.dy / size.height).clamp(0, 1),
          startsStroke: _newStroke,
        ),
      );
      _newStroke = false;
    });
    widget.onChanged(List.unmodifiable(_points));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onPanCancel: () => _newStroke = true,
                onPanStart: (details) {
                  _newStroke = true;
                  _add(details.localPosition, size);
                },
                onPanUpdate: (details) => _add(details.localPosition, size),
                onPanEnd: (_) => _newStroke = true,
                child: CustomPaint(
                  painter: _StrokePainter(List.unmodifiable(_points)),
                  child: _points.isEmpty
                      ? Center(
                          child: Text(
                            widget.emptyLabel,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        )
                      : null,
                ),
              );
            },
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _points.isEmpty
                ? null
                : () {
                    setState(() => _points.clear());
                    widget.onChanged(const []);
                  },
            icon: const Icon(Icons.delete_outline),
            label: const Text('Effacer'),
          ),
        ),
      ],
    );
  }
}

class _StrokePainter extends CustomPainter {
  const _StrokePainter(this.points);
  final List<FormPoint> points;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = const Color(0xFFB0BEC5)
        ..style = PaintingStyle.stroke,
    );
    final line = Paint()
      ..color = const Color(0xFF172B4D)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    FormPoint? previous;
    for (final point in points) {
      if (previous != null && !point.startsStroke) {
        canvas.drawLine(
          Offset(previous.x * size.width, previous.y * size.height),
          Offset(point.x * size.width, point.y * size.height),
          line,
        );
      }
      previous = point;
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePainter oldDelegate) =>
      oldDelegate.points != points;
}
