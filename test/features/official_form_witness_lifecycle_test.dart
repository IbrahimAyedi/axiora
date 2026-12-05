import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/official_constat_form.dart';
import 'package:smart_constat/features/constat/presentation/screens/official_form_screen.dart';

void main() {
  testWidgets(
    'witness dialog owns controllers across cancel add edit rebuild and dispose',
    (tester) async {
      final witnesses = <Witness>[];

      Future<void> pumpLauncher({Witness? initial, Key? key}) =>
          tester.pumpWidget(
            MaterialApp(
              key: key,
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () async {
                      final value = await showDialog<Witness>(
                        context: context,
                        builder: (_) => WitnessEditorDialog(initial: initial),
                      );
                      if (value != null) witnesses.add(value);
                    },
                    child: const Text('Open witness'),
                  ),
                ),
              ),
            ),
          );

      Future<void> open() async {
        await tester.tap(find.text('Open witness'));
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> submit(String name) async {
        final dialog = find.byType(AlertDialog);
        final fields = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), name);
        await tester.enterText(fields.at(1), 'Tunis');
        await tester.enterText(fields.at(2), '20111222');
        await tester.tap(
          find.descendant(
            of: dialog,
            matching: find.widgetWithText(FilledButton, 'Ajouter'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }

      await pumpLauncher();
      await open();
      await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(witnesses, isEmpty);
      expect(tester.takeException(), isNull);

      await open();
      await submit('Witness One');
      await open();
      await submit('Witness Two');
      expect(witnesses.map((value) => value.name), [
        'Witness One',
        'Witness Two',
      ]);

      await pumpLauncher(initial: witnesses.first);
      await open();
      final editFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(editFields.first).controller!.text,
        'Witness One',
      );
      await submit('Witness One Edited');
      expect(witnesses.last.name, 'Witness One Edited');

      await pumpLauncher(key: const ValueKey('force-rebuild'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    },
  );
}
