import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_theme.dart';
import '../../../../app/theme/app_tokens.dart';
import 'auth_glass_surface.dart';
import 'auth_icon.dart';
import 'auth_masthead.dart';

class AuthPage extends StatelessWidget {
  const AuthPage({
    required this.title,
    required this.description,
    required this.formKey,
    required this.fields,
    required this.alternatePrompt,
    required this.alternateLabel,
    required this.onAlternate,
    this.onBack,
    super.key,
  });

  final String title;
  final String description;
  final GlobalKey<FormState> formKey;
  final List<Widget> fields;
  final String alternatePrompt;
  final String alternateLabel;
  final VoidCallback onAlternate;
  final VoidCallback? onBack;

  static final theme = AppTheme.lightTheme.copyWith(
    textButtonTheme: TextButtonThemeData(
      style: AppTheme.lightTheme.textButtonTheme.style?.copyWith(
        foregroundColor: const WidgetStatePropertyAll(Color(0xFF174AA2)),
      ),
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      filled: true,
      fillColor: _fieldFill,
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      hintStyle: TextStyle(color: AppColors.textMuted),
      floatingLabelStyle: TextStyle(color: Color(0xFF174AA2)),
      prefixIconColor: _fieldIconColor,
      suffixIconColor: _fieldIconColor,
      prefixIconConstraints: BoxConstraints(minWidth: 44, minHeight: 48),
      suffixIconConstraints: BoxConstraints(minWidth: 48, minHeight: 48),
      errorStyle: TextStyle(color: Color(0xFFA82438)),
      errorMaxLines: 4,
      border: _inputBorder,
      enabledBorder: _inputBorder,
      focusedBorder: _focusedInputBorder,
      errorBorder: _errorInputBorder,
      focusedErrorBorder: _focusedErrorInputBorder,
    ),
  );

  static const _fieldFill = WidgetStateColor.fromMap({
    WidgetState.focused: Color(0xDDFBFDFF),
    WidgetState.any: Color(0x8DF7FCFF),
  });
  static const _fieldIconColor = WidgetStateColor.fromMap({
    WidgetState.focused: Color(0xFF1A55C1),
    WidgetState.any: Color(0xFF42617F),
  });
  static const _inputRadius = BorderRadius.all(Radius.circular(14));
  static const _inputBorder = OutlineInputBorder(
    borderRadius: _inputRadius,
    borderSide: BorderSide(color: Color(0xB5486486)),
  );
  static const _focusedInputBorder = OutlineInputBorder(
    borderRadius: _inputRadius,
    borderSide: BorderSide(color: Color(0xFF1E62DF), width: 1.8),
  );
  static const _errorInputBorder = OutlineInputBorder(
    borderRadius: _inputRadius,
    borderSide: BorderSide(color: Color(0xFFA82438)),
  );
  static const _focusedErrorInputBorder = OutlineInputBorder(
    borderRadius: _inputRadius,
    borderSide: BorderSide(color: Color(0xFFA82438), width: 2),
  );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = width < 360 ? AppSpacing.md : AppSpacing.gutter;
    final imageSpace = authImageSpace(width, registration: onBack != null);

    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: AppColors.deepNavy,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: Scaffold(
          backgroundColor: AppColors.deepNavy,
          body: Stack(
            fit: StackFit.expand,
            children: [
              AuthBackdrop(imageSpace: imageSpace),
              SafeArea(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AuthMasthead(
                        title: title,
                        description: description,
                        gutter: gutter,
                        imageSpace: imageSpace,
                        onBack: onBack,
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          gutter,
                          0,
                          gutter,
                          AppSpacing.md,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AuthGlassSurface(
                                  child: Padding(
                                    padding: EdgeInsets.all(gutter),
                                    child: Form(
                                      key: formKey,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: fields,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: AppSpacing.xxs,
                                  children: [
                                    Text(
                                      alternatePrompt,
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: const Color(0xFFC0CFE3),
                                          ),
                                    ),
                                    TextButton(
                                      onPressed: onAlternate,
                                      style: TextButton.styleFrom(
                                        foregroundColor: const Color(
                                          0xFFC1D9FF,
                                        ),
                                        minimumSize: const Size(
                                          AppSpacing.touchTarget,
                                          AppSpacing.touchTarget,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: AppSpacing.xs,
                                        ),
                                      ),
                                      child: Text(alternateLabel),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AuthField extends StatelessWidget {
  const AuthField({
    required this.label,
    required this.controller,
    required this.validator,
    this.hint,
    this.icon,
    this.keyboardType,
    this.obscureText = false,
    this.visibilityTooltip,
    this.onToggleVisibility,
    super.key,
  });

  final String label;
  final TextEditingController controller;
  final FormFieldValidator<String> validator;
  final String? hint;
  final AuthGlyph? icon;
  final TextInputType? keyboardType;
  final bool obscureText;
  final String? visibilityTooltip;
  final VoidCallback? onToggleVisibility;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(label, style: Theme.of(context).textTheme.labelLarge),
      ),
      const SizedBox(height: AppSpacing.xxs),
      Semantics(
        label: label,
        child: TextFormField(
          controller: controller,
          validator: validator,
          keyboardType: keyboardType,
          obscureText: obscureText,
          autocorrect:
              onToggleVisibility == null &&
              keyboardType != TextInputType.emailAddress,
          enableSuggestions: onToggleVisibility == null,
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: icon == null ? null : AuthIcon(icon!),
            suffixIcon: onToggleVisibility == null
                ? null
                : IconButton(
                    tooltip: visibilityTooltip,
                    icon: AuthIcon(
                      obscureText ? AuthGlyph.eye : AuthGlyph.eyeOff,
                    ),
                    onPressed: onToggleVisibility,
                  ),
          ),
        ),
      ),
    ],
  );
}

class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({
    required this.label,
    required this.progressLabel,
    required this.submitting,
    required this.onPressed,
    super.key,
  });

  final String label;
  final String progressLabel;
  final bool submitting;
  final VoidCallback onPressed;

  static const _buttonRadius = BorderRadius.all(Radius.circular(15));
  static const _blueGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF216AD8), Color(0xFF164BBB), Color(0xFF143689)],
    stops: [0, .48, 1],
  );
  static const _pressedGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1655B8), Color(0xFF133D9A), Color(0xFF112D73)],
  );
  static const _loadingGradient = LinearGradient(
    colors: [Color(0xFF2F5D95), Color(0xFF294677)],
  );

  @override
  Widget build(BuildContext context) {
    final reducedMotion = AppMotion.reduced(context);
    final duration = AppMotion.resolve(context, AppMotion.quick);

    return FilledButton(
      onPressed: submitting
          ? null
          : () {
              HapticFeedback.lightImpact();
              onPressed();
            },
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 56)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: _buttonRadius),
        ),
        foregroundColor: const WidgetStatePropertyAll(Colors.white),
        backgroundColor: const WidgetStatePropertyAll(Color(0xFF164BBB)),
        shadowColor: const WidgetStatePropertyAll(Color(0x76244F95)),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStateProperty.fromMap({
          WidgetState.pressed: 0,
          WidgetState.disabled: 0,
          WidgetState.any: 3,
        }),
        animationDuration: duration,
        splashFactory: reducedMotion ? NoSplash.splashFactory : null,
        textStyle: WidgetStatePropertyAll(
          Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        backgroundBuilder: (context, states, child) => Ink(
          decoration: BoxDecoration(
            borderRadius: _buttonRadius,
            border: Border.all(
              color: states.contains(WidgetState.focused)
                  ? const Color(0xFFD2EDFF)
                  : const Color(0x618FCBFF),
              width: states.contains(WidgetState.focused) ? 2 : 1,
            ),
            gradient: states.contains(WidgetState.disabled)
                ? _loadingGradient
                : states.contains(WidgetState.pressed)
                ? _pressedGradient
                : _blueGradient,
          ),
          child: child,
        ),
        foregroundBuilder: (context, states, child) => AnimatedSlide(
          duration: duration,
          curve: AppMotion.easeOut,
          offset: !reducedMotion && states.contains(WidgetState.pressed)
              ? const Offset(0, .05)
              : Offset.zero,
          child: child,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: submitting,
              child: Text(submitting ? progressLabel : label),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          if (submitting)
            SizedBox.square(
              dimension: 18,
              child: reducedMotion
                  ? const Icon(Icons.hourglass_top_rounded, size: 18)
                  : const CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
            )
          else
            const AuthIcon(AuthGlyph.arrow, size: 22),
        ],
      ),
    );
  }
}
