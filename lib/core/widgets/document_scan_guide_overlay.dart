import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';
import 'axiora_reveal.dart';

enum DocumentType { permis, carteGrise, assurance }

class DocumentScanGuideOverlay extends StatelessWidget {
  const DocumentScanGuideOverlay({
    super.key,
    required this.title,
    required this.subtitle,
    required this.documentType,
  });

  final String title;
  final String subtitle;
  final DocumentType documentType;

  static double aspectRatioFor(DocumentType type) => switch (type) {
    DocumentType.permis => 1.586,
    DocumentType.carteGrise => 1.4,
    DocumentType.assurance => 0.78,
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          colors: [AppColors.deepBlue, AppColors.deepNavy],
          radius: .75,
        ),
      ),
      child: AxioraReveal(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    height: 120,
                    width: 120 * aspectRatioFor(documentType),
                    child: CustomPaint(
                      painter: const _ScanFramePainter(),
                      child: const Icon(
                        Icons.description_outlined,
                        size: 34,
                        color: AppColors.aiCyan,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                title,
                textAlign: TextAlign.center,
                style: text.titleMedium?.copyWith(
                  color: AppColors.darkTextPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(
                  color: AppColors.darkTextSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanFramePainter extends CustomPainter {
  const _ScanFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = (Offset.zero & size).deflate(2);
    final rounded = RRect.fromRectAndRadius(bounds, const Radius.circular(10));
    final outline = Paint()
      ..color = AppColors.darkTextSecondary.withValues(alpha: .64)
      ..style = PaintingStyle.stroke;
    canvas.drawRRect(rounded, outline);

    final grid = Paint()
      ..color = AppColors.darkTextSecondary.withValues(alpha: .22);
    for (final fraction in [1 / 3, 2 / 3]) {
      final x = bounds.left + bounds.width * fraction;
      final y = bounds.top + bounds.height * fraction;
      canvas.drawLine(Offset(x, bounds.top), Offset(x, bounds.bottom), grid);
      canvas.drawLine(Offset(bounds.left, y), Offset(bounds.right, y), grid);
    }

    final corner = Paint()
      ..color = AppColors.aiCyan
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final (origin, dx, dy) in [
      (bounds.topLeft, 1, 1),
      (bounds.topRight, -1, 1),
      (bounds.bottomLeft, 1, -1),
      (bounds.bottomRight, -1, -1),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(origin.dx, origin.dy + 19 * dy)
          ..lineTo(origin.dx, origin.dy + 9 * dy)
          ..quadraticBezierTo(
            origin.dx,
            origin.dy,
            origin.dx + 9 * dx,
            origin.dy,
          )
          ..lineTo(origin.dx + 19 * dx, origin.dy),
        corner,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScanFramePainter oldDelegate) => false;
}
