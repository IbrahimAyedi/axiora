import 'package:flutter/material.dart';

import 'app_colors.dart';

abstract final class AppSpacing {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const gutter = 20.0;
  static const lg = 24.0;
  static const xl = 32.0;
  static const xxl = 40.0;
  static const touchTarget = 48.0;
  static const readingWidth = 720.0;
}

abstract final class AppRadius {
  static const small = 8.0;
  static const input = 12.0;
  static const button = 14.0;
  static const card = 16.0;
  static const panel = 20.0;
  static const hero = 24.0;
  static const pill = 999.0;
}

abstract final class AppShadows {
  static const surface = [
    BoxShadow(color: Color(0x102563EB), blurRadius: 20, offset: Offset(0, 4)),
  ];

  static const hero = [
    BoxShadow(color: Color(0x290B1226), blurRadius: 20, offset: Offset(0, 8)),
  ];
}

abstract final class AppGradients {
  static const navy = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [AppColors.deepBlue, AppColors.midnightNavy],
  );

  static const brandAccent = LinearGradient(
    colors: [AppColors.electricBlue, AppColors.aiCyan],
  );

  static const splash = RadialGradient(
    center: Alignment(0, -.22),
    radius: .78,
    colors: [AppColors.deepBlue, AppColors.midnightNavy],
  );

  static const dashboardArtwork = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [AppColors.deepNavy, Color(0xAA080F20), Color(0x00080F20)],
    stops: [0, .25, .65],
  );

  static const authArtwork = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xDB080F20),
      Color(0x08080F20),
      Color(0x38080F20),
      AppColors.deepNavy,
    ],
    stops: [0, .24, .51, 1],
  );

  static const artworkEdges = LinearGradient(
    colors: [
      AppColors.deepNavy,
      Color(0x00080F20),
      Color(0x00080F20),
      AppColors.deepNavy,
    ],
    stops: [0, .14, .86, 1],
  );
}

abstract final class AppMotion {
  static const quick = Duration(milliseconds: 150);
  static const standard = Duration(milliseconds: 240);
  static const entrance = Duration(milliseconds: 360);
  static const scan = Duration(milliseconds: 1400);
  static const easeOut = Curves.easeOutCubic;

  static bool reduced(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    return (media?.disableAnimations ?? false) ||
        (media?.accessibleNavigation ?? false);
  }

  static Duration resolve(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;

  static AnimationStyle overlay(BuildContext context) => reduced(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: standard, reverseDuration: quick);
}
