import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'app_text_styles.dart';
import 'app_tokens.dart';

abstract final class AppTheme {
  static final ThemeData lightTheme = _build(Brightness.light);
  static final ThemeData darkTheme = _build(Brightness.dark);

  static const navySystemUi = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
  );

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final background = dark ? AppColors.midnightNavy : AppColors.background;
    final surface = dark ? AppColors.darkSurface : AppColors.surface;
    final subdued = dark ? AppColors.deepNavy : AppColors.surfaceAlt;
    final border = dark ? AppColors.darkBorder : AppColors.border;
    final inputBorder = dark
        ? AppColors.darkInputBorder
        : AppColors.inputBorder;
    final text = dark ? AppColors.darkTextPrimary : AppColors.textPrimary;
    final muted = dark ? AppColors.darkTextSecondary : AppColors.textMuted;
    final primary = dark ? AppColors.darkActionBlue : AppColors.primary;
    final onPrimary = dark ? AppColors.deepNavy : AppColors.surface;
    final error = dark ? AppColors.darkError : AppColors.error;
    final textTheme = AppTextStyles.textTheme.apply(
      fontFamily: AppTextStyles.fontFamily,
      fontFamilyFallback: AppTextStyles.fontFallback,
      bodyColor: dark ? text : null,
      displayColor: dark ? text : null,
    );
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: dark ? AppColors.deepBlue : AppColors.primaryLight,
      onPrimaryContainer: dark ? AppColors.darkTextPrimary : AppColors.deepBlue,
      secondary: dark ? AppColors.aiCyan : AppColors.deepBlue,
      secondaryContainer: dark ? AppColors.deepBlue : AppColors.primaryLight,
      onSecondaryContainer: dark
          ? AppColors.darkTextPrimary
          : AppColors.deepBlue,
      surface: surface,
      surfaceContainerLow: surface,
      surfaceContainer: subdued,
      surfaceContainerHigh: subdued,
      onSurface: text,
      onSurfaceVariant: muted,
      tertiary: AppColors.aiViolet,
      error: error,
      onError: dark ? AppColors.deepNavy : AppColors.surface,
      errorContainer: dark ? AppColors.darkErrorSurface : AppColors.errorLight,
      onErrorContainer: dark ? AppColors.darkError : AppColors.error,
      outline: inputBorder,
      outlineVariant: border,
    );

    OutlineInputBorder fieldBorder(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.input),
          borderSide: BorderSide(color: color, width: width),
        );

    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.button),
    );
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(
        Size(0, AppSpacing.touchTarget),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
      ),
      textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
      shape: WidgetStatePropertyAll(buttonShape),
      animationDuration: AppMotion.quick,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: AppTextStyles.fontFamily,
      fontFamilyFallback: AppTextStyles.fontFallback,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      textTheme: textTheme,
      pageTransitionsTheme: const _AppPageTransitions(),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: AppColors.deepNavy,
        foregroundColor: AppColors.darkTextPrimary,
        toolbarHeight: 60,
        iconTheme: const IconThemeData(
          color: AppColors.darkTextPrimary,
          size: 22,
        ),
        actionsIconTheme: const IconThemeData(
          color: AppColors.darkTextPrimary,
          size: 22,
        ),
        systemOverlayStyle: navySystemUi,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontFamily: AppTextStyles.fontFamily,
          fontWeight: FontWeight.w700,
          color: AppColors.darkTextPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
          side: BorderSide(color: border),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.md,
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(color: muted),
        labelStyle: textTheme.bodyMedium?.copyWith(color: muted),
        floatingLabelStyle: textTheme.labelMedium?.copyWith(color: primary),
        prefixIconColor: muted,
        suffixIconColor: muted,
        border: fieldBorder(inputBorder),
        enabledBorder: fieldBorder(inputBorder),
        disabledBorder: fieldBorder(border),
        focusedBorder: fieldBorder(primary, 1.6),
        errorBorder: fieldBorder(error),
        focusedErrorBorder: fieldBorder(error, 1.6),
        errorStyle: textTheme.bodySmall?.copyWith(color: error),
        errorMaxLines: 3,
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(surface),
          shape: WidgetStatePropertyAll(buttonShape),
        ),
        textStyle: textTheme.bodyMedium?.copyWith(color: text),
      ),
      filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: buttonStyle.merge(
          ElevatedButton.styleFrom(
            elevation: 0,
            backgroundColor: primary,
            foregroundColor: onPrimary,
            disabledBackgroundColor: subdued,
            disabledForegroundColor: muted,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: buttonStyle.merge(
          OutlinedButton.styleFrom(
            foregroundColor: primary,
            side: BorderSide(color: inputBorder),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(style: buttonStyle),
      listTileTheme: ListTileThemeData(
        contentPadding: EdgeInsets.zero,
        minLeadingWidth: 0,
        titleTextStyle: textTheme.titleSmall?.copyWith(color: text),
        subtitleTextStyle: textTheme.bodySmall?.copyWith(color: muted),
        iconColor: primary,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: scheme.primaryContainer,
        secondarySelectedColor: scheme.primaryContainer,
        side: BorderSide(color: border),
        shape: const StadiumBorder(),
        labelStyle: textTheme.labelMedium?.copyWith(color: text),
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(
          color: scheme.onPrimaryContainer,
        ),
        checkmarkColor: scheme.onPrimaryContainer,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      ),
      dividerColor: border,
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primary,
        linearTrackColor: subdued,
        circularTrackColor: scheme.primaryContainer,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.deepNavy,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: AppColors.darkTextPrimary,
        ),
        actionTextColor: AppColors.aiCyan,
        behavior: SnackBarBehavior.floating,
        shape: buttonShape,
        insetPadding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.hero),
          side: BorderSide(color: border),
        ),
        titleTextStyle: textTheme.titleLarge?.copyWith(color: text),
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: muted),
        insetPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.lg,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: inputBorder,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.hero),
          ),
        ),
        elevation: 0,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.deepNavy,
          borderRadius: BorderRadius.circular(AppRadius.small),
        ),
        textStyle: textTheme.bodySmall?.copyWith(
          color: AppColors.darkTextPrimary,
        ),
      ),
    );
  }

  static BoxDecoration get surfaceDecoration => const BoxDecoration(
    color: AppColors.surface,
    borderRadius: BorderRadius.all(Radius.circular(AppRadius.card)),
    border: Border.fromBorderSide(BorderSide(color: AppColors.border)),
    boxShadow: AppShadows.surface,
  );

  static BoxDecoration get infoDecoration =>
      _notice(AppColors.infoLight, AppColors.info);
  static BoxDecoration get successDecoration =>
      _notice(AppColors.successLight, AppColors.success);
  static BoxDecoration get warningDecoration =>
      _notice(AppColors.warningLight, AppColors.warning);
  static BoxDecoration get errorDecoration =>
      _notice(AppColors.errorLight, AppColors.error);

  static BoxDecoration _notice(Color surface, Color accent) => BoxDecoration(
    color: surface,
    borderRadius: const BorderRadius.all(Radius.circular(AppRadius.card)),
    border: Border.all(color: accent.withAlpha(64)),
  );
}

class _AppPageTransitions extends PageTransitionsTheme {
  const _AppPageTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) return child;
    return super.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}
