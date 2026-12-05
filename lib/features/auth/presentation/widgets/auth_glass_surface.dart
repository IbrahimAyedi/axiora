import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

class AuthGlassSurface extends StatelessWidget {
  const AuthGlassSurface({required this.child, super.key});

  static const blurEnabled = bool.fromEnvironment(
    'AXIORA_AUTH_BLUR',
    defaultValue: true,
  );
  static const _radius = BorderRadius.all(Radius.circular(26));
  static final _blur = ImageFilter.blur(sigmaX: 9, sigmaY: 9);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Keep a single live backdrop when the reset dialog covers Login.
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;

    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: _radius,
        boxShadow: [
          BoxShadow(
            color: Color(0x50040E24),
            blurRadius: 36,
            offset: Offset(0, 14),
          ),
          BoxShadow(
            color: Color(0x174B9BE4),
            blurRadius: 24,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: _radius,
        child: BackdropFilter(
          enabled: blurEnabled && isCurrent,
          filter: _blur,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: blurEnabled
                    ? [Color(0xEAF8FCFF), Color(0xD1E9F5FF), Color(0xD6CFE6FC)]
                    : [Color(0xFFF0F8FF), Color(0xFFD5E7F7), Color(0xFFC3D9EF)],
                stops: [0, .52, 1],
              ),
            ),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(-.58, -1),
                  radius: .92,
                  colors: [Color(0xA8FFFFFF), Color(0x00FFFFFF)],
                ),
              ),
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: const BoxDecoration(
                  borderRadius: _radius,
                  border: Border.fromBorderSide(
                    BorderSide(color: Color(0xB8EFFAFF)),
                  ),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
