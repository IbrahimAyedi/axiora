import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/automotive_artwork.dart';
import '../../../../core/widgets/axiora_reveal.dart';

double authImageSpace(double width, {required bool registration}) =>
    registration
    ? (width * .29).clamp(88.0, 130.0)
    : (width * .68 - 114).clamp(102.0, 180.0);

class AuthBackdrop extends StatelessWidget {
  const AuthBackdrop({required this.imageSpace, super.key});

  final double imageSpace;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final artworkHeight = imageSpace + 178;
    const maxGlowWidth = AppSpacing.readingWidth + 120;
    final glowWidth = width.clamp(0.0, maxGlowWidth);

    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: artworkHeight,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppSpacing.readingWidth,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const AutomotiveArtwork(
                      kind: AutomotiveArtworkKind.auth,
                      alignment: Alignment.centerRight,
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: AppGradients.authArtwork,
                      ),
                    ),
                    if (width > AppSpacing.readingWidth)
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: AppGradients.artworkEdges,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: artworkHeight - 304,
            left: 0,
            right: 0,
            height: 780,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: maxGlowWidth),
                child: SizedBox.expand(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(.2, 0),
                        radius: (300 / glowWidth).clamp(.35, .76),
                        colors: const [
                          Color(0xBC3987AC),
                          Color(0x70254E7A),
                          Color(0x0013264D),
                        ],
                        stops: const [0, .4, 1],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AuthMasthead extends StatelessWidget {
  const AuthMasthead({
    required this.title,
    required this.description,
    required this.gutter,
    required this.imageSpace,
    this.onBack,
    super.key,
  });

  final String title;
  final String description;
  final double gutter;
  final double imageSpace;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final registration = onBack != null;
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          gutter,
          AppSpacing.sm,
          gutter,
          AppSpacing.lg,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.input),
                        child: Image.asset(
                          'assets/images/logo.png',
                          width: 40,
                          height: 40,
                          cacheWidth: 144,
                          excludeFromSemantics: true,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(
                          'AXIORA',
                          style: text.titleLarge?.copyWith(
                            color: AppColors.darkTextPrimary,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 3,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (onBack != null)
                    OutlinedButton.icon(
                      onPressed: onBack,
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                      label: const Text('Retour'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.darkTextPrimary,
                        backgroundColor: AppColors.deepNavy.withValues(
                          alpha: .86,
                        ),
                        side: const BorderSide(color: Color(0xFF778BAA)),
                        minimumSize: const Size(0, AppSpacing.touchTarget),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: imageSpace),
              AxioraReveal(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 3,
                      decoration: const BoxDecoration(
                        gradient: AppGradients.brandAccent,
                        borderRadius: BorderRadius.all(
                          Radius.circular(AppRadius.pill),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: text.displaySmall?.copyWith(
                          color: AppColors.darkTextPrimary,
                          fontSize: registration ? 33 : 38,
                          letterSpacing: -1,
                          height: 1.12,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      description,
                      style: text.bodyMedium?.copyWith(
                        color: const Color(0xFFD0DEF0),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
