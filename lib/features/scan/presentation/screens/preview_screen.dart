import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';
import '../../../../core/widgets/axiora_page_header.dart';
import '../widgets/image_quality_banner.dart';
import '../widgets/ocr_result_card.dart';

class PreviewScreen extends ConsumerStatefulWidget {
  const PreviewScreen({super.key});

  @override
  ConsumerState<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends ConsumerState<PreviewScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(appSessionProvider.notifier).startVehicleScan();
    });
  }

  @override
  Widget build(BuildContext context) {
    final activeScan = ref.watch(appSessionProvider).activeScan;
    final previewText = activeScan?.ocrRawText ?? 'Capture prête';
    final qualityLabel =
        activeScan?.extractedData?['qualityLabel'] as String? ??
        'Aperçu en attente';
    final qualityScore = _formatQualityScore(activeScan?.qualityScore);

    return AppPageScaffold(
      title: 'Aperçu de la capture',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AxioraPageHeader(
            icon: Icons.image_outlined,
            title: 'Vérifiez votre capture',
            subtitle:
                'Assurez-vous que le document est lisible avant de lancer l’analyse.',
          ),
          const SizedBox(height: AppSpacing.md),
          OcrResultCard(text: previewText),
          const SizedBox(height: 10),
          ImageQualityBanner(label: qualityLabel, score: qualityScore),
          const SizedBox(height: 12),
          const SizedBox(height: 24),
          AppButton(
            label: 'Lancer l’analyse',
            icon: Icons.arrow_forward_rounded,
            onPressed: () => context.push(RouteNames.processingPath),
          ),
          const SizedBox(height: 10),
          AppButton(
            label: 'Reprendre la capture',
            variant: AppButtonVariant.secondary,
            icon: Icons.camera_alt_outlined,
            onPressed: () => context.pop(),
          ),
        ],
      ),
    );
  }
}

String _formatQualityScore(double? score) {
  if (score == null) return '--';
  return '${(score * 100).round()}%';
}
