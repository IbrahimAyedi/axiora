import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

void popOrGo(BuildContext context, String fallback) {
  final router = GoRouter.maybeOf(context);
  if (router == null) {
    Navigator.maybePop(context);
  } else if (router.canPop()) {
    router.pop();
  } else {
    router.go(fallback);
  }
}

class AppRouteBack extends StatelessWidget {
  const AppRouteBack({super.key, required this.fallback, required this.child});

  final String fallback;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return child;
    return PopScope(
      canPop: router.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !context.canPop()) context.go(fallback);
      },
      child: child,
    );
  }
}

class AppRouteBackButton extends StatelessWidget {
  const AppRouteBackButton({super.key, required this.fallback});

  final String fallback;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.arrow_back_rounded, size: 22),
    tooltip: 'Retour',
    onPressed: () => popOrGo(context, fallback),
  );
}
