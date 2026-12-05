import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/services/insurance_ocr_adapter.dart';
import 'package:smart_constat/core/services/insurance_confirmation_mapper.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final table in [false, true]) {
    testWidgets('Android ML Kit synthetic certificate table=$table', (
      tester,
    ) async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
      final lines = [
        "Entreprise d'Assurance : CTAMA",
        'Contrat N : SYN-2026-0042',
        'Attestation N : ATT-999999',
        'Nom et Prenom : PERSONNE SYNTHETIQUE',
        'Adresse : 42 RUE FICTIVE',
        'Validite Du : 01/02/2026',
        'Au : 31/01/2027',
      ];

      void draw(String value, double x, double y, {double width = 1350}) {
        final builder =
            ui.ParagraphBuilder(
                ui.ParagraphStyle(
                  fontSize: 30,
                  textDirection: ui.TextDirection.ltr,
                ),
              )
              ..pushStyle(ui.TextStyle(color: const ui.Color(0xff000000)))
              ..addText(value);
        final paragraph = builder.build()
          ..layout(ui.ParagraphConstraints(width: width));
        canvas.drawParagraph(paragraph, ui.Offset(x, y));
      }

      if (!table) {
        for (var i = 0; i < lines.length; i++) {
          draw(lines[i], 30, 40 + i * 115);
        }
      } else {
        draw('MUTUELLE FICTIVE', 400, 50, width: 340);
        draw(": Entreprise d'Assurance", 800, 50, width: 550);
        draw('Contrat N', 400, 160, width: 220);
        draw('SYN-2026-0042', 650, 198, width: 280);
        draw('Attestation N : ATT-999999', 30, 105, width: 600);
        draw('Validite', 30, 280, width: 160);
        draw('Du', 220, 250, width: 60);
        draw('01/02/2026', 360, 250, width: 240);
        draw('Au', 220, 300, width: 60);
        draw('31/01/2027', 360, 300, width: 240);
        draw('Assure / Participant / Societaire', 30, 390, width: 700);
        draw('Identification du Vehicule', 800, 390, width: 600);
        draw('Nom et Prenom / Raison Sociale', 30, 450, width: 700);
        draw('PERSONNE SYNTHETIQUE', 70, 510, width: 600);
        draw('Marque', 800, 450, width: 200);
        draw('MARQUE FICTIVE', 830, 510, width: 500);
        draw('Adresse', 30, 660, width: 180);
        draw('42 RUE FICTIVE', 70, 720, width: 600);
        canvas.save();
        canvas.translate(1400, 80);
        canvas.rotate(1.57079632679);
        draw('000099998888', 0, 0, width: 400);
        canvas.restore();
        draw('COPIE', 800, 700, width: 200);
        draw('COPIE', 1000, 750, width: 200);
        draw('COPIE', 800, 800, width: 200);
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(1450, 900);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = await Directory.systemTemp.createTemp(
        'insurance-synthetic-',
      );
      final file = File('${directory.path}/certificate.png');
      final service = OcrService();
      try {
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        final raw = await service.recognizeFromFile(file);
        expect(raw.positionedLines, isNotEmpty);
        final parsed = service.parseInsuranceDocument(raw);
        expect(parsed.contractNumber, 'SYN-2026-0042');
        expect(parsed.insuranceNumber, 'ATT-999999');
        expect(parsed.companyName, table ? 'MUTUELLE FICTIVE' : 'CTAMA');
        expect(parsed.policyHolderName, 'PERSONNE SYNTHETIQUE');
        expect(parsed.insuredAddress, '42 RUE FICTIVE');
        expect(parsed.validFrom, '01/02/2026');
        expect(parsed.validTo, '31/01/2027');
        final fields = InsuranceOcrAdapter.localFields(parsed);
        final confirmed = InsuranceConfirmationMapper.fromReviewedFields(
          fields: {
            for (final e in fields.entries) e.key: e.value?.toString() ?? '',
            'insuredFullName': 'PERSONNE CORRIGEE',
          },
          id: 'synthetic',
          userId: 'synthetic',
          now: DateTime(2026),
        );
        expect(confirmed.insuredFullName, 'PERSONNE CORRIGEE');
        expect(confirmed.insuredAddress, '42 RUE FICTIVE');
      } finally {
        await service.dispose();
        image.dispose();
        picture.dispose();
        await directory.delete(
          recursive: true,
        ); // Only this generated test image.
      }
    });
  }
}
