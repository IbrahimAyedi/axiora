import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/features/constat/data/models/damage_prediction.dart';
import 'package:smart_constat/features/constat/presentation/widgets/cost_estimation_summary.dart';
import 'package:smart_constat/features/constat/presentation/widgets/repair_estimate_values.dart';

const _fixtureEndpoint = 'http://10.0.2.2:5051/api/predict';

CostEstimation _displayEstimation() => const CostEstimation(
  recommendedTotal: 950,
  recommendedLevel: 'haut',
  options: {'bas': 450, 'moyenne': 830, 'haut': 1320},
  dataSource: 'prototype_repair_rules',
);

void main() {
  test('actual QA result maps backend scenarios without deriving moyenne', () {
    final fixture =
        jsonDecode(
              File(
                'test/fixtures/panelpilot/response-000033.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final prediction = DamagePrediction.fromJson(
      fixture,
      endpoint: Uri.parse(_fixtureEndpoint),
    );

    final cost = prediction.costEstimation!;
    expect(cost.recommendedTotal, 950);
    expect(cost.options, {'bas': 450, 'moyenne': 830, 'haut': 1320});
    expect(cost.options['moyenne'], isNot((450 + 1320) / 2));

    final values = repairEstimateValues(cost);
    expect(values.map((value) => value.label), [
      'Minimum',
      'Moyenne',
      'Maximum',
    ]);
    expect(values.map((value) => value.amount), [450, 830, 1320]);
  });

  testWidgets('result summary shows only minimum moyenne and maximum costs', (
    tester,
  ) async {
    final now = DateTime(2026, 10, 28);
    final scan = DocumentScan(
      id: 'damage-qa-33',
      userId: 'qa-user',
      scanType: DocumentScanType.vehiclePhoto,
      status: DocumentScanStatus.completed,
      source: 'camera',
      createdAt: now,
      updatedAt: now,
      extractedData: {'costEstimation': _displayEstimation().toJson()},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CostEstimationSummary(photoScans: [scan]),
          ),
        ),
      ),
    );

    expect(find.text('Minimum'), findsOneWidget);
    expect(find.text('Moyenne'), findsOneWidget);
    expect(find.text('Maximum'), findsOneWidget);
    expect(find.text('450 TND'), findsOneWidget);
    expect(find.text('830 TND'), findsOneWidget);
    expect(find.text('1320 TND'), findsOneWidget);
    expect(find.text('950 TND'), findsNothing);
    expect(find.text('Niveau haut'), findsNothing);
    expect(
      find.text('Estimation indicative à confirmer par un expert.'),
      findsOneWidget,
    );
  });

  test('live damage result and saved summary share the tier-only component', () {
    final liveResultSource = File(
      'lib/features/constat/presentation/screens/photos_damage_screen.dart',
    ).readAsStringSync();
    final savedSummarySource = File(
      'lib/features/constat/presentation/widgets/cost_estimation_summary.dart',
    ).readAsStringSync();

    for (final source in [liveResultSource, savedSummarySource]) {
      expect(source, contains('RepairEstimateValues('));
      expect(source, isNot(contains('recommendedTotal!.toStringAsFixed(0)')));
    }
  });
}
