import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';

class DocumentFieldOrigin extends StatelessWidget {
  const DocumentFieldOrigin({
    super.key,
    required this.extracted,
    required this.controller,
    required this.initialValue,
    this.retained = false,
    this.uncertain = false,
  });

  final String? extracted;
  final TextEditingController controller;
  final String initialValue;
  final bool retained;
  final bool uncertain;

  @override
  Widget build(BuildContext context) {
    final read = extracted?.trim();
    final missing = read == null || read.isEmpty;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xxs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              missing || uncertain
                  ? Icons.info_outline
                  : Icons.document_scanner_outlined,
              size: 16,
              color: missing || uncertain
                  ? AppColors.warning
                  : AppColors.trustBlue,
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: DefaultTextStyle(
                style: Theme.of(context).textTheme.bodySmall!,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (controller.text != initialValue)
                      const Text('Valeur modifiée manuellement.')
                    else if (retained)
                      const Text('Valeur existante conservée.'),
                    Text(
                      missing
                          ? 'Champ manquant dans la lecture.'
                          : 'Lu sur cette image : $read',
                    ),
                    if (uncertain && !missing)
                      const Text('Lecture à vérifier.'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
