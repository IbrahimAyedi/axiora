import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/features/constat/data/models/damage_prediction.dart';

void main() {
  test('parses PanelPilot panels, costs and Android result URL', () {
    final prediction = DamagePrediction.fromJson({
      'conf': 0.25,
      'damage_detected': true,
      'total_detections': 1,
      'images_count': 1,
      'detected_images_count': 1,
      'results': [
        {
          'damage_detected': true,
          'detections_count': 1,
          'severity': 'élevée',
          'annotated_image_url': '/api/results/request/001.jpg',
          'detections': [
            {
              'class_id': 2,
              'class_name': 'crack',
              'confidence': 0.8,
              'panel': 'front_bumper',
              'severity': 'élevée',
              'review_required': true,
              'cost_information': {'min': 380, 'max': 1500, 'complete': false},
            },
          ],
          'cost_estimation': {
            'estimations': [
              {
                'recommended_level': 'haut',
                'data_source': 'manual_prototype_csv',
                'options': {
                  'bas': {'total': 380},
                  'moyenne': {'total': 750},
                  'haut': {'total': 1500},
                },
                'recommended': {'total': 1500},
                'warnings': ['indicative only'],
              },
            ],
          },
        },
      ],
    }, endpoint: Uri.parse('http://10.0.2.2:5051/api/predict'));
    expect(
      prediction.annotatedImageUrl,
      'http://10.0.2.2:5051/api/results/request/001.jpg',
    );
    expect(prediction.severity, 'élevée');
    final detection = prediction.primaryResult!.detections.single;
    expect(detection.panelDisplayName, 'Pare-chocs avant');
    expect(detection.displayName, 'Fissure');
    expect(detection.confidencePercent, 80);
    expect(detection.costMin, 380);
    expect(detection.costComplete, isFalse);
    expect(detection.reviewRequired, isTrue);
    expect(prediction.costEstimation!.recommendedTotal, 1500);
    expect(prediction.toScanData()['results'], isNotEmpty);
  });

  test('unassigned panel is explicit and legacy responses still parse', () {
    final item = DamageDetection.fromJson({
      'class_name': 'dent',
      'confidence': 0.4,
      'panel': 'unassigned',
    });
    expect(item.panelDisplayName, 'Panneau non attribué');
    expect(item.costMin, isNull);
  });

  test('actual PanelPilot inference JSON remains Flutter compatible', () {
    final evidence = Directory('test/fixtures/panelpilot');
    final fixtures = evidence.existsSync()
        ? evidence
              .listSync()
              .whereType<File>()
              .where(
                (f) =>
                    f.path
                        .split(Platform.pathSeparator)
                        .last
                        .startsWith('response-') &&
                    f.path.endsWith('.json'),
              )
              .toList()
        : <File>[];
    // This test is run after actual inference evidence is generated.
    expect(fixtures, isNotEmpty);
    for (final file in fixtures) {
      final prediction = DamagePrediction.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
        endpoint: Uri.parse('http://10.0.2.2:5051/api/predict'),
      );
      expect(prediction.results, isNotEmpty);
      expect(prediction.annotatedImageUrl, startsWith('http://10.0.2.2:5051/'));
      expect(prediction.costEstimation, isNotNull);
      expect(prediction.severity, isNotNull);
      jsonEncode(prediction.toScanData());
    }
  });
}
