import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// widget reusable mte3 text input
class AppTextInput extends StatelessWidget {
  const AppTextInput({
    super.key,
    required this.label,
    this.hint,
    this.controller,
    this.validator,
    this.keyboardType,
    this.obscureText = false,
    this.maxLines = 1,
    this.prefixIcon,
    this.readOnly = false,
    this.inputFormatters,
    this.autovalidateMode,
    this.suffix,
  });

  // label eli yban fou9/dakhel input
  final String label;

  // hint optionnel yفسر chnowa user yekteb
  final String? hint;

  // controller bech naqraw wala nbadlou text
  final TextEditingController? controller;

  // validator bech nvalidiw input
  final String? Function(String?)? validator;

  // type mte3 keyboard: email, phone, text...
  final TextInputType? keyboardType;

  // true ken input password w text yetsattar
  final bool obscureText;

  // nombre mte3 lines
  final int maxLines;

  // icon optionnel fi lowel input
  final IconData? prefixIcon;

  // true bech input yisar read-only
  final bool readOnly;

  final List<TextInputFormatter>? inputFormatters;
  final AutovalidateMode? autovalidateMode;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      validator: validator,
      keyboardType: keyboardType,
      obscureText: obscureText,
      maxLines: maxLines,
      readOnly: readOnly,
      inputFormatters: inputFormatters,
      autovalidateMode: autovalidateMode,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: prefixIcon != null ? Icon(prefixIcon) : null,
        suffixIcon: suffix,
        filled: readOnly,
        fillColor: readOnly
            ? Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4)
            : null,
      ),
    );
  }
}
