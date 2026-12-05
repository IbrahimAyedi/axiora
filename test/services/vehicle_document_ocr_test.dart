import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/services/ocr_text_cleaner.dart';

OcrTextResult reading(String text, [List<OcrTextLine> positions = const []]) =>
    OcrTextResult(
      rawText: text,
      lines: text.split('\n'),
      processedAt: DateTime(2026),
      positionedLines: positions,
    );

List<OcrTextLine> strip({
  String series = '215',
  String serial = '9876',
  String label = "N° d'immatriculation",
  double scale = 1,
  double offset = 0,
  double serialLeft = 105,
  double confidence = 0.9,
}) => [
  OcrTextLine(
    text: serial,
    left: serialLeft * scale + offset,
    top: 60 * scale + offset,
    width: 40 * scale,
    height: 100 * scale,
    angle: -90,
    confidence: confidence,
  ),
  OcrTextLine(
    text: series,
    left: 100 * scale + offset,
    top: 360 * scale + offset,
    width: 40 * scale,
    height: 85 * scale,
    angle: -92,
    confidence: 0.9,
  ),
  OcrTextLine(
    text: label,
    left: 80 * scale + offset,
    top: 360 * scale + offset,
    width: 15 * scale,
    height: 75 * scale,
    angle: -90,
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = OcrService();

  String? plate(List<OcrTextLine> positions, {String text = ''}) => service
      .parseVehicleDocument(OcrTextCleaner.clean(reading(text, positions)))
      .plateNumber;

  test(
    'joins vertical plate digits beside a registration label at any scale',
    () {
      for (final scale in [0.5, 1.0, 2.0]) {
        expect(plate(strip(scale: scale, offset: 300)), '215 TU 9876');
      }
    },
  );

  test('normalizes Arabic and Persian digits in positioned readings', () {
    expect(plate(strip(series: '٢١٥', serial: '٩٨٧٦')), '215 TU 9876');
    expect(plate(strip(series: '۲۱۵', serial: '۹۸۷۶')), '215 TU 9876');
  });

  test(
    'keeps manufacturer type separate when OCR line order puts it under commercial type',
    () {
      final data = service.parseVehicleDocument(
        reading(
          'N° Serie du type\nDcSBENZ\nType commercial\n204\nIype conshructeur ABC',
          const [
            OcrTextLine(
              text: 'Iype conshructeur ABC',
              left: 440,
              top: 200,
              width: 150,
              height: 20,
              angle: 0,
              confidence: 0.7,
            ),
            OcrTextLine(
              text: '204',
              left: 370,
              top: 200,
              width: 40,
              height: 20,
              angle: 0,
              confidence: 0.95,
            ),
            OcrTextLine(
              text: 'DcSBENZ',
              left: 100,
              top: 200,
              width: 100,
              height: 20,
              angle: 0,
              confidence: 0.5,
            ),
          ],
        ),
      );
      expect(data.manufacturerType, '204');
      expect(data.model, isNull);
    },
  );

  test('leaves the owner blank at the CIN heading and preserves the vehicle identifiers', () {
    final data = service.parseVehicleDocument(
      reading('Nom et prénom\nCIN (ou MF) ce)\nADRESSE\n'
        'Immatriculation: 123 TU 4567\nConstructeur: MERCEDES-BENZ\n'
        'VIN VF1ABCD3141592650\nType constructeur: AB204'),
    );
    expect(data.ownerName, isNull);
    expect(data.model, isNull);
    expect(data.manufacturerType, 'AB204');
    expect(data.plateNumber, '123 TU 4567');
    expect(data.brand, 'MERCEDES-BENZ');
    expect(data.vin, 'VF1ABCD3141592650');
  });

  test('extracts separate commercial and manufacturer values', () {
    final data = service.parseVehicleDocument(
      reading('Titulaire : Nom-Fictif Exemple\nType constructeur\nAB204\n'
        'Type commercial : C 200'),
    );
    expect(data.ownerName, 'Nom-Fictif Exemple');
    expect(data.manufacturerType, 'AB204');
    expect(data.model, 'C 200');
  });

  test('rejects administrative headings with OCR suffixes as field values', () {
    for (final label in ['CIN OU MF', 'C.I.N. du titulaire', 'MF', 'PUISSANCE 7']) {
      final data = service.parseVehicleDocument(
        reading('Titulaire\n$label\nRue du Test\nType commercial\n$label'),
      );
      expect(data.ownerName, isNull, reason: label);
      expect(data.model, isNull, reason: label);
    }
  });

  test('does not treat a short fragment as a known make', () {
    final data = service.parseVehicleDocument(reading('ME'));
    expect(data.brand, isNull);
  });

  test('requires a nearby field label rather than the document heading', () {
    expect(plate(strip().take(2).toList()), isNull);
    expect(plate(strip(label: "CERTIFICAT D'IMMATRICULATION")), isNull);
    expect(plate(strip(label: 'CIN')), isNull);
    final lines = strip();
    lines[2] = const OcrTextLine(
      text: 'Immatriculation',
      left: 800,
      top: 800,
      width: 100,
      height: 20,
    );
    expect(plate(lines), isNull);
  });

  test('rejects unrelated, faint, CIN, VIN, and ambiguous number pairs', () {
    expect(plate(strip(serialLeft: 400)), isNull);
    expect(plate(strip(confidence: 0.5)), isNull);
    expect(plate(strip(series: '1234', serial: '5678')), isNull);
    expect(plate(strip(), text: 'VIN ABCDEFG2159876123'), isNull);
    expect(
      plate([
        ...strip(),
        const OcrTextLine(
          text: '8765',
          left: 102,
          top: 180,
          width: 40,
          height: 100,
          angle: -90,
          confidence: 0.9,
        ),
      ]),
      isNull,
    );
  });

  test(
    'preserves an explicit plate and does not duplicate Mercedes suffix',
    () {
      final result = OcrTextCleaner.clean(
        reading('Immatriculation: 123 TU 4567\nMERCEDES-BENZ', strip()),
      );
      expect(service.parseVehicleDocument(result).plateNumber, '123 TU 4567');
      expect(result.rawText, contains('MERCEDES-BENZ'));
      expect(result.rawText, isNot(contains('BENZ-BENZ')));
      expect(OcrTextCleaner.clean(result).rawText, result.rawText);
      expect(result.positionedLines, hasLength(3));
    },
  );

  group('orientation fallback', () {
    late File card;
    setUp(() async {
      final directory = await Directory.systemTemp.createTemp('vehicle-test-');
      addTearDown(() => directory.delete(recursive: true));
      card = File('${directory.path}/card.jpg');
      await card.writeAsBytes(img.encodeJpg(img.Image(width: 20, height: 30)));
    });

    const complete =
        'Immatriculation: 123 TU 4567\nConstructeur\nRENAULT\n'
        'Type commercial\nAB204\nVIN VF1ABCD3141592650';

    test('complete original avoids rotation retries', () async {
      final ocr = _ReadingsOcr({'original': reading(complete)});
      final data = await ocr.extractVehicleDocument(card);
      expect(data.plateNumber, '123 TU 4567');
      expect(ocr.paths, hasLength(1));
    });

    test(
      'second rotation can recover a make that earlier passes missed',
      () async {
        final partial = complete.replaceFirst('Constructeur\nRENAULT\n', '');
        final ocr = _ReadingsOcr({
          'original': reading(partial),
          '90': reading(partial),
          '270': reading(complete),
        });
        final data = await ocr.extractVehicleDocument(card);
        expect(data.brand, 'RENAULT');
        expect(data.model, 'AB204');
        expect(data.plateNumber, '123 TU 4567');
        expect(ocr.paths, hasLength(3));
      },
    );

    test(
      'retry fills missing plate without replacing original vehicle fields',
      () async {
        final ocr = _ReadingsOcr({
          'original': reading(
            'Constructeur\nRENAULT\nType commercial\nAB204\n'
            'VIN VF1ABCD3141592650',
          ),
          '90': reading(complete.replaceFirst('RENAULT', 'PEUGEOT')),
        });
        final data = await ocr.extractVehicleDocument(card);
        expect(data.plateNumber, '123 TU 4567');
        expect(data.brand, 'RENAULT');
        expect(data.model, 'AB204');
        expect(data.vin, 'VF1ABCD3141592650');
        expect(ocr.paths, hasLength(2));
        expect(await File(ocr.paths.last).exists(), isFalse);
      },
    );

    test(
      'different VIN and failed rotation preserve the original reading',
      () async {
        final ocr = _ReadingsOcr({
          'original': reading('VIN VF1ABCD3141592650'),
          '90': reading(
            complete.replaceFirst('VF1ABCD3141592650', 'VF1ZZZZ3141592650'),
          ),
        });
        final data = await ocr.extractVehicleDocument(card);
        expect(data.plateNumber, isNull);
        expect(data.vin, 'VF1ABCD3141592650');
        expect(ocr.paths, hasLength(3));
        expect(await File(ocr.paths[1]).exists(), isFalse);
      },
    );
  });
}

class _ReadingsOcr extends OcrService {
  _ReadingsOcr(this.readings);
  final Map<String, OcrTextResult> readings;
  final paths = <String>[];

  @override
  Future<OcrTextResult> recognizeFromFile(File imageFile) async {
    paths.add(imageFile.path);
    final key = imageFile.path.contains('rotation_90')
        ? '90'
        : imageFile.path.contains('rotation_270')
        ? '270'
        : 'original';
    return readings[key] ?? (throw StateError('synthetic OCR failure'));
  }
}
