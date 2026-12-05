import 'package:flutter/material.dart';

import '../../app/theme/app_tokens.dart';

class AxioraReveal extends StatelessWidget {
  const AxioraReveal({required this.child, this.offset = 8, super.key});

  final Widget child;
  final double offset;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return child;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.entrance,
      curve: AppMotion.easeOut,
      builder: (context, progress, child) => Opacity(
        opacity: progress,
        alwaysIncludeSemantics: true,
        child: Transform.translate(
          offset: Offset(0, offset * (1 - progress)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
