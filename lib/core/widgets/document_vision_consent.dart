import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_tokens.dart';

const syntheticVisionConsent = 'synthetic-free-v1';

Future<bool> confirmDocumentVision(BuildContext context, {File? image}) async {
  String? digest;
  if (image != null) {
    digest = (await sha256.bind(image.openRead()).single).toString();
  }
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlay(context),
        builder: (context) => AlertDialog(
          title: const Text('Analyser cette image avec Vision'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Cette image sera envoyée à OpenRouter et NVIDIA si elle a '
                  'été approuvée. Vérifiez qu’elle contient uniquement des '
                  'données inventées.',
                ),
                if (digest != null) ...[
                  const SizedBox(height: 12),
                  SelectableText('SHA-256 de cette image\n$digest'),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Analyser le JPEG de test'),
            ),
          ],
        ),
      ) ??
      false;
}

Future<bool> confirmConfiguredDocumentVision(
  BuildContext context, {
  required File image,
  bool directDocumentAi = false,
}) async {
  const externalVision = bool.fromEnvironment('USE_EXTERNAL_DEMO_VISION');
  const localPilot = bool.fromEnvironment('USE_LOCAL_VISION_PILOT');

  if (!context.mounted) return false;

  if (!externalVision) {
    if (directDocumentAi && !localPilot) {
      return confirmDocumentVision(context, image: image);
    }
    return true;
  }

  return await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlay(context),
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Analyse du document par IA'),
          content: const Text(
            'Cette photo sera transmise au service IA externe '
            'configure pour AXIORA afin de lire les informations utiles. '
            'Le fournisseur configure pour cette demo est Cloudflare. '
            'Assurez-vous que vous etes autorise a transmettre ce document.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Analyser'),
            ),
          ],
        ),
      ) ??
      false;
}
