import 'package:flutter/material.dart';

import '../../app/theme/app_tokens.dart';

class AppLoader extends StatelessWidget {
  const AppLoader({this.label = 'Chargement…', this.inline = false, super.key});

  final String label;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    return Semantics(
      label: label,
      liveRegion: true,
      excludeSemantics: true,
      child: inline
          ? LinearProgressIndicator(
              value: reduced ? 0 : null,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            )
          : Center(
              child: reduced
                  ? const Icon(Icons.hourglass_top_rounded)
                  : const CircularProgressIndicator(),
            ),
    );
  }
}
