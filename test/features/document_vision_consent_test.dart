import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/widgets/document_vision_consent.dart';

void main() {
  const externalVision = bool.fromEnvironment('USE_EXTERNAL_DEMO_VISION');

  testWidgets('document consent gates the analysis action', (tester) async {
    var analysisCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final accepted = await confirmConfiguredDocumentVision(
                  context,
                  image: File('synthetic-test.jpg'),
                );

                if (accepted) analysisCalls++;
              },
              child: const Text('Scanner'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Scanner'));
    await tester.pumpAndSettle();

    if (!externalVision) {
      expect(find.byType(AlertDialog), findsNothing);
      expect(analysisCalls, 1);
      return;
    }

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Analyse du document par IA'), findsOneWidget);
    expect(analysisCalls, 0);

    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();

    expect(analysisCalls, 0);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('Scanner'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Analyser'));
    await tester.pumpAndSettle();

    expect(analysisCalls, 1);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
