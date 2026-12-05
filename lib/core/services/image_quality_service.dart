import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class DocumentImageQualityResult {
  const DocumentImageQualityResult({
    required this.isValid,
    required this.isBlurry,
    required this.isTooDark,
    required this.isTooBright,
    required this.isLowResolution,
    required this.sharpnessScore,
    required this.brightnessScore,
    required this.messages,
  });

  final bool isValid;
  final bool isBlurry;
  final bool isTooDark;
  final bool isTooBright;
  final bool isLowResolution;
  final double sharpnessScore;
  final double brightnessScore;
  final List<String> messages;
}

class ImageQualityService {
  static const int _minWidth = 480;
  static const int _minHeight = 320;

  // Laplacian variance thresholds (on 160px downscale, 0-255 pixel range).
  // Conservative values — only reject obviously bad captures.
  static const double _blurThreshold = 50.0;
  static const double _darkThreshold = 45.0;
  static const double _brightThreshold = 225.0;

  // Downscale target for fast analysis (longest dimension → this many pixels)
  static const int _analyzeMaxDim = 160;

  static Future<DocumentImageQualityResult> validate(File file) async {
    if (!await file.exists()) {
      return const DocumentImageQualityResult(
        isValid: false,
        isBlurry: false,
        isTooDark: false,
        isTooBright: false,
        isLowResolution: false,
        sharpnessScore: 0,
        brightnessScore: 0,
        messages: ["Impossible de lire l'image."],
      );
    }

    try {
      final Uint8List bytes = await file.readAsBytes();
      // Run analysis synchronously — image is downscaled to 160px so it's fast
      return _runAnalysis(bytes);
    } catch (_) {
      return const DocumentImageQualityResult(
        isValid: false,
        isBlurry: false,
        isTooDark: false,
        isTooBright: false,
        isLowResolution: false,
        sharpnessScore: 0,
        brightnessScore: 0,
        messages: ["Erreur lors de l'analyse de l'image."],
      );
    }
  }

  static DocumentImageQualityResult _runAnalysis(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return const DocumentImageQualityResult(
        isValid: false,
        isBlurry: false,
        isTooDark: false,
        isTooBright: false,
        isLowResolution: false,
        sharpnessScore: 0,
        brightnessScore: 0,
        messages: ["Format d'image non reconnu."],
      );
    }

    final origW = decoded.width;
    final origH = decoded.height;
    final isLowRes = origW < _minWidth || origH < _minHeight;

    // Downscale for fast pixel analysis
    final maxDim = max(origW, origH);
    final scale = _analyzeMaxDim / maxDim;
    final smallW = max(2, (origW * scale).round());
    final smallH = max(2, (origH * scale).round());
    final small = img.copyResize(
      decoded,
      width: smallW,
      height: smallH,
      interpolation: img.Interpolation.linear,
    );

    final pixelCount = smallW * smallH;

    // Build grayscale array and compute average brightness simultaneously
    final grays = Float64List(pixelCount);
    double totalLuminance = 0;

    for (int y = 0; y < smallH; y++) {
      for (int x = 0; x < smallW; x++) {
        final px = small.getPixel(x, y);
        final lum = 0.299 * px.r.toDouble() +
            0.587 * px.g.toDouble() +
            0.114 * px.b.toDouble();
        grays[y * smallW + x] = lum;
        totalLuminance += lum;
      }
    }

    final brightness = totalLuminance / pixelCount;
    final isTooDark = brightness < _darkThreshold;
    final isTooBright = brightness > _brightThreshold;

    // Laplacian variance — measures edge contrast as a sharpness proxy
    double lapSum = 0;
    double lapSumSq = 0;
    int lapCount = 0;

    for (int y = 1; y < smallH - 1; y++) {
      for (int x = 1; x < smallW - 1; x++) {
        final center = grays[y * smallW + x];
        final lap = (4 * center
                - grays[(y - 1) * smallW + x]
                - grays[(y + 1) * smallW + x]
                - grays[y * smallW + (x - 1)]
                - grays[y * smallW + (x + 1)])
            .abs();
        lapSum += lap;
        lapSumSq += lap * lap;
        lapCount++;
      }
    }

    double sharpness = 0;
    if (lapCount > 0) {
      final mean = lapSum / lapCount;
      sharpness = (lapSumSq / lapCount) - mean * mean;
    }
    final isBlurry = sharpness < _blurThreshold;

    final messages = <String>[];
    if (isBlurry) {
      messages.add("L'image semble floue. Veuillez reprendre la photo.");
    }
    if (isTooDark) {
      messages.add(
        'La photo est trop sombre. Essayez dans un endroit plus éclairé.',
      );
    }
    if (isTooBright) {
      messages.add(
        'La photo est surexposée. Évitez les sources de lumière directe.',
      );
    }
    if (isLowRes) {
      messages.add(
        'La résolution est trop faible. Rapprochez le téléphone du document.',
      );
    }

    return DocumentImageQualityResult(
      isValid: !isBlurry && !isTooDark && !isTooBright && !isLowRes,
      isBlurry: isBlurry,
      isTooDark: isTooDark,
      isTooBright: isTooBright,
      isLowResolution: isLowRes,
      sharpnessScore: sharpness,
      brightnessScore: brightness,
      messages: messages,
    );
  }
}
