import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/features/constat/data/models/damage_prediction.dart';
import 'package:smart_constat/features/constat/data/models/vehicle_make_normalizer.dart';

DamagePrediction _prediction(double confidence) {
  return DamagePrediction.fromJson({
    'conf': 0.25,
    'damage_detected': true,
    'detected_images_count': 1,
    'images_count': 1,
    'total_detections': 1,
    'results': [
      {
        'damage_detected': true,
        'detections_count': 1,
        'detections': [
          {'class_id': 1, 'class_name': 'scratch', 'confidence': confidence},
        ],
      },
    ],
  }, endpoint: Uri.parse('http://127.0.0.1:5000/api/predict'));
}

void main() {
  test('confidence is converted from fraction to percentage exactly once', () {
    expect(_prediction(0.591).bestConfidencePercent, closeTo(59.1, 1e-9));
    expect(_prediction(0.546).bestConfidencePercent, closeTo(54.6, 1e-9));
    expect(_prediction(0.005).bestConfidencePercent, closeTo(0.5, 1e-9));
  });

  test('canonicalizes repeated compound manufacturer suffixes', () {
    expect(normalizeVehicleMake('MERCEDES-BENZ-BENZ'), 'Mercedes-Benz');
    expect(normalizeVehicleMake('Alfa Romeo Romeo'), 'Alfa Romeo');
    expect(normalizeVehicleMake('Land Rover Rover'), 'Land Rover');
    expect(normalizeVehicleMake('Rolls-Royce-Royce'), 'Rolls-Royce');
  });

  test('preserves unrelated manufacturer values', () {
    expect(normalizeVehicleMake('SEAT'), 'SEAT');
    expect(normalizeVehicleMake('Peugeot'), 'Peugeot');
  });

  test(
    'cost aggregation exposes mixed sources and highest physical severity',
    () {
      final cost = CostEstimation.fromJson({
        'estimations': [
          {
            'recommended_level': 'bas',
            'data_source': 'rule_based_fallback',
            'options': {
              'bas': {'total': 200},
              'moyenne': {'total': 360},
              'haut': {'total': 570},
            },
            'recommended': {'total': 200},
          },
          {
            'recommended_level': 'haut',
            'data_source': 'manual_csv',
            'options': {
              'bas': {'total': 380},
              'moyenne': {'total': 750},
              'haut': {'total': 1500},
            },
            'recommended': {'total': 1500},
          },
        ],
      });

      expect(cost.dataSource, 'mixed');
      expect(cost.recommendedLevel, 'haut');
      expect(cost.recommendedTotal, 1700);
      expect(cost.options, {'bas': 580, 'moyenne': 1110, 'haut': 2070});
    },
  );
}
