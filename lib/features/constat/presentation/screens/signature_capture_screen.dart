import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/official_constat_form.dart';
import '../../../../core/widgets/app_button.dart';
import '../widgets/form_drawing_pad.dart';

const _signatureAspectRatio = .9;
const _maxSignaturePoints = 2000;

class SignatureCaptureScreen extends StatefulWidget {
  const SignatureCaptureScreen({
    required this.initialPoints,
    this.validateLabel = 'Valider ma signature',
    super.key,
  });

  final List<FormPoint> initialPoints;
  final String validateLabel;

  @override
  State<SignatureCaptureScreen> createState() => _SignatureCaptureScreenState();
}

class _SignatureCaptureScreenState extends State<SignatureCaptureScreen> {
  late List<FormPoint> _points;

  @override
  void initState() {
    super.initState();
    _points = List.of(widget.initialPoints);
  }

  bool get _hasSignature {
    for (var i = 1; i < _points.length; i++) {
      final current = _points[i];
      final previous = _points[i - 1];
      if (!current.startsStroke &&
          (current.x != previous.x || current.y != previous.y)) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Votre signature')),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = math.max(
            1.0,
            constraints.maxWidth - AppSpacing.md * 2,
          );
          final padHeight = math.min(
            availableWidth / _signatureAspectRatio,
            math.max(160.0, constraints.maxHeight - 260),
          );
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppSpacing.readingWidth,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Tracez votre signature dans le cadre.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Center(
                      child: SizedBox(
                        width: padHeight * _signatureAspectRatio,
                        child: FormDrawingPad(
                          points: _points,
                          height: padHeight,
                          maxPoints: _maxSignaturePoints,
                          emptyLabel: 'Signez ici',
                          onChanged: (value) => setState(() => _points = value),
                        ),
                      ),
                    ),
                    if (_points.length >= _maxSignaturePoints)
                      const Text(
                        'La zone a atteint la limite de tracés. Vous pouvez valider ou effacer.',
                      ),
                    const SizedBox(height: AppSpacing.sm),
                    AppButton(
                      label: widget.validateLabel,
                      icon: Icons.check_circle_outline,
                      onPressed: _hasSignature
                          ? () => Navigator.of(
                              context,
                            ).pop(List<FormPoint>.unmodifiable(_points))
                          : null,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    AppButton(
                      label: 'Annuler',
                      variant: AppButtonVariant.secondary,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class SignaturePreview extends StatelessWidget {
  const SignaturePreview({required this.points, super.key});

  final List<FormPoint> points;

  @override
  Widget build(BuildContext context) => Container(
    height: 138,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.input),
      border: Border.all(color: Theme.of(context).dividerColor),
    ),
    child: CustomPaint(
      painter: _SignaturePreviewPainter(points),
      child: const SizedBox.expand(),
    ),
  );
}

class _SignaturePreviewPainter extends CustomPainter {
  const _SignaturePreviewPainter(this.points);

  final List<FormPoint> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final path = Path();
    for (final (index, point) in points.indexed) {
      if (index == 0 || point.startsStroke) {
        path.moveTo(point.x * _signatureAspectRatio, point.y);
      } else {
        path.lineTo(point.x * _signatureAspectRatio, point.y);
      }
    }
    final ink = path.getBounds();
    final scale = math.min(
      size.width / math.max(ink.width, .12),
      size.height / math.max(ink.height, .12),
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-ink.center.dx, -ink.center.dy);
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.deepBlue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 / scale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SignaturePreviewPainter oldDelegate) =>
      oldDelegate.points != points;
}
