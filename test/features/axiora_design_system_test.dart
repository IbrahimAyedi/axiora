import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/theme/app_colors.dart';
import 'package:smart_constat/app/theme/app_text_styles.dart';
import 'package:smart_constat/app/theme/app_theme.dart';
import 'package:smart_constat/core/widgets/app_badge.dart';
import 'package:smart_constat/core/widgets/axiora_reveal.dart';

double _contrast(Color first, Color second) {
  final a = first.computeLuminance() + .05;
  final b = second.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

void main() {
  test('component text styles use the bundled font in both themes', () {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      final styles = [
        theme.filledButtonTheme.style!.textStyle!.resolve({}),
        theme.listTileTheme.titleTextStyle,
        theme.chipTheme.labelStyle,
        theme.dialogTheme.titleTextStyle,
      ];
      for (final style in styles) {
        expect(style?.fontFamily, AppTextStyles.fontFamily);
        expect(style?.fontFamilyFallback, AppTextStyles.fontFallback);
      }
    }
  });

  test(
    'primary text, labels, buttons and dark surfaces support AA contrast',
    () {
      expect(
        _contrast(AppColors.textPrimary, AppColors.background),
        greaterThan(4.5),
      );
      expect(
        _contrast(AppColors.textMuted, AppColors.background),
        greaterThan(4.5),
      );
      expect(_contrast(AppColors.primary, Colors.white), greaterThan(4.5));
      expect(
        _contrast(AppColors.darkTextSecondary, AppColors.darkSurface),
        greaterThan(4.5),
      );
      expect(_contrast(AppColors.inputBorder, Colors.white), greaterThan(3));
    },
  );

  testWidgets('reduced motion renders status text immediately', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: AxioraReveal(
              child: AppBadge(
                label: 'En attente',
                icon: Icons.schedule_outlined,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('En attente'), findsOneWidget);
    expect(find.byIcon(Icons.schedule_outlined), findsOneWidget);
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
  });
}
