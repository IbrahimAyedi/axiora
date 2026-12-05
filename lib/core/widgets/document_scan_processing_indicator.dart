import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import 'axiora_scan_activity.dart';

class DocumentScanProcessingIndicator extends StatelessWidget {
  const DocumentScanProcessingIndicator({super.key});

  static const progressKey = Key('document-scan-processing-progress');
  static const iconKey = Key('document-scan-processing-icon');

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: AppColors.deepNavy,
    child: AxioraScanActivity(
      icon: Icons.document_scanner_outlined,
      iconKey: iconKey,
      progressKey: progressKey,
      label: 'Lecture intelligente du document…',
      detail: 'Vous pourrez relire et corriger les champs extraits.',
    ),
  );
}
