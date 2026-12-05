import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/widgets/axiora_scan_activity.dart';
import '../../../../core/providers/app_session_provider.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_page_scaffold.dart';

class ProcessingScreen extends ConsumerStatefulWidget {
  const ProcessingScreen({super.key});

  @override
  ConsumerState<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends ConsumerState<ProcessingScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(appSessionProvider.notifier).markActiveScanProcessing();
    });

    Future<void>.delayed(const Duration(seconds: 2), () {
      if (!mounted) return;
      ref.read(appSessionProvider.notifier).completeActiveScanDemo();
      context.pushReplacement(RouteNames.resultPath);
    });
  }

  @override
  Widget build(BuildContext context) => AppPageScaffold(
    title: 'Analyse de la capture',
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.hero),
          child: const ColoredBox(
            color: AppColors.deepNavy,
            child: AxioraScanActivity(
              icon: Icons.document_scanner_outlined,
              label: 'Analyse de votre capture…',
              detail: 'Vérification de l’image et lecture du document.',
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        AppButton(
          label: 'Annuler',
          variant: AppButtonVariant.secondary,
          icon: Icons.close_rounded,
          onPressed: () => context.pop(),
        ),
      ],
    ),
  );
}
