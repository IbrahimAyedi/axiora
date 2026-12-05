import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';

class AxioraScanActivity extends StatefulWidget {
  const AxioraScanActivity({
    required this.icon,
    required this.label,
    this.detail,
    this.iconKey,
    this.progressKey,
    super.key,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final Key? iconKey;
  final Key? progressKey;

  @override
  State<AxioraScanActivity> createState() => _AxioraScanActivityState();
}

class _AxioraScanActivityState extends State<AxioraScanActivity>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.scan,
  );
  late final _position = _controller.drive(
    AlignmentTween(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    ).chain(CurveTween(curve: Curves.easeInOut)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _controller.stop();
      _controller.value = .5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RepaintBoundary(
                child: Container(
                  width: 76,
                  height: 64,
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: AppColors.darkSurface,
                    border: Border.all(color: AppColors.aiCyan),
                    borderRadius: BorderRadius.circular(AppRadius.input),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(
                        widget.icon,
                        key: widget.iconKey,
                        color: AppColors.darkTextPrimary,
                        size: 28,
                      ),
                      Positioned.fill(
                        child: AlignTransition(
                          key: widget.progressKey,
                          alignment: _position,
                          child: const SizedBox(
                            height: 2,
                            width: double.infinity,
                            child: ColoredBox(color: AppColors.aiCyan),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                widget.label,
                textAlign: TextAlign.center,
                style: text.titleMedium?.copyWith(
                  color: AppColors.darkTextPrimary,
                ),
              ),
              if (widget.detail != null)
                Text(
                  widget.detail!,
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
