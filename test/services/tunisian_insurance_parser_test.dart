import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/services/insurance_ocr_adapter.dart';
import 'package:smart_constat/core/services/insurance_confirmation_mapper.dart';
import 'package:smart_constat/core/services/tunisian_insurance_parser.dart';

OcrTextResult text(
  List<String> lines, {
  List<OcrTextLine> positions = const [],
}) => OcrTextResult(
  rawText: lines.join('\n'),
  lines: lines,
  processedAt: DateTime(2026),
  positionedLines: positions,
);

void main() {
  OcrTextLine zone(
    String text,
    double x,
    double y, {
    double w = 120,
    double angle = 0,
  }) => OcrTextLine(
    text: text,
    left: x,
    top: y,
    width: w,
    height: 18,
    angle: angle,
  );

  test('word-element boundary preserves the space after an address prefix', () {
    List<OcrTextLine> glyphs(String value, double start) {
      final result = <OcrTextLine>[];
      var x = start;
      for (final ch in value.split('')) {
        if (ch != ' ') {
          result.add(
            OcrTextLine(
              text: ch,
              left: x,
              top: 150,
              width: 8,
              height: 18,
              confidence: .95,
            ),
          );
        }
        x += ch == ' ' ? 12 : 9;
      }
      return result;
    }

    final result = parseTunisianInsuranceFields(
      OcrTextResult(
        rawText: '',
        lines: [],
        processedAt: DateTime(2026),
        positionedLines: [
          zone('Adresse', 20, 100),
          zone(
            'PARASITE 42 RUE FICTIVE 3030 REGION AUTRE COLONNE',
            0,
            150,
            w: 950,
          ),
          zone('Marque', 500, 20),
        ],
        positionedElements: [
          OcrTextLine(
            text: 'PARASITE 42',
            left: 0,
            top: 150,
            width: 53,
            height: 18,
            symbols: glyphs('42', 35),
          ),
          OcrTextLine(
            text: 'RUE FICTIVE 3030 REGION AUTRE COLONNE',
            left: 55,
            top: 150,
            width: 895,
            height: 18,
            symbols: glyphs('RUE FICTIVE 3030 REGION', 55),
          ),
        ],
      ),
    );
    expect(result['address'], '42 RUE FICTIVE 3030 REGION');
  });
  test(
    'low confidence text under insured label is never a replacement name',
    () {
      final r = parseTunisianInsuranceFields(
        text(
          [],
          positions: [
            zone('Assuré / Participant / Sociétaire', 20, 100, w: 420),
            zone('Nom et Prénom / Raison Sociale', 20, 140, w: 350),
            const OcrTextLine(
              text: 'TEXTE INCOHERENT',
              left: 60,
              top: 190,
              width: 200,
              height: 18,
              confidence: .4,
            ),
            zone('Contrat N° : SYN-1234', 20, 20, w: 280),
            zone('Compagnie : MUTUELLE FICTIVE', 400, 20, w: 360),
            zone('Du : 01/02/2026', 20, 65, w: 250),
            zone('Au : 31/01/2027', 400, 65, w: 250),
          ],
        ),
      );
      expect(r['name'], isNull);
      expect(r['contract'], 'SYN-1234');
      expect(r['company'], 'MUTUELLE FICTIVE');
      expect(r['from'], '01/02/2026');
      expect(r['to'], '31/01/2027');
    },
  );
  test('complete insured name must not absorb a neighbouring watermark', () {
    final r = parseTunisianInsuranceFields(
      text(
        [],
        positions: [
          zone('Assuré / Participant / Sociétaire', 20, 100, w: 420),
          zone('Nom et Prénom / Raison Sociale', 20, 140, w: 350),
          zone('PERSONNE FICTIVE', 60, 190, w: 200),
          zone('TEXTE PARASITE', 265, 190, w: 180),
          zone('Identification du Véhicule', 600, 100, w: 300),
          zone('AUTRE PERSONNE', 620, 190, w: 200),
          zone('Contrat N° : SYN-1234', 20, 20, w: 280),
          zone('Compagnie : MUTUELLE FICTIVE', 400, 20, w: 360),
          zone('Du : 01/02/2026', 20, 65, w: 250),
          zone('Au : 31/01/2027', 400, 65, w: 250),
        ],
      ),
    );
    expect(r['name'], 'PERSONNE FICTIVE');
    expect(r['contract'], 'SYN-1234');
    expect(r['company'], 'MUTUELLE FICTIVE');
    expect(r['from'], '01/02/2026');
    expect(r['to'], '31/01/2027');
  });
  test(
    'incoherent insured text remains empty without losing protected fields',
    () {
      final r = parseTunisianInsuranceFields(
        text([
          'Nom et Prénom : xx / %% qq',
          'Contrat N° : SYN-1234',
          'Compagnie : MUTUELLE FICTIVE',
          'Du : 01/02/2026',
          'Au : 31/01/2027',
        ]),
      );
      expect(r['name'], isNull);
      expect(r['contract'], 'SYN-1234');
      expect(r['company'], 'MUTUELLE FICTIVE');
      expect(r['from'], '01/02/2026');
      expect(r['to'], '31/01/2027');
    },
  );
  test(
    'character clipping retains address prefix inside a merged OCR word',
    () {
      final phrase = '42 RUE FICTIVE 3030 REGION';
      final chars = <OcrTextLine>[];
      var x = 35.0;
      for (final ch in phrase.split('')) {
        if (ch != ' ') {
          chars.add(
            OcrTextLine(
              text: ch,
              left: x,
              top: 150,
              width: 8,
              height: 18,
              confidence: ch == 'R' ? .3 : .95,
            ),
          );
        }
        x += ch == ' ' ? 12 : 9;
      }
      for (final ch in 'FILIGRANE'.split('')) {
        chars.add(
          OcrTextLine(
            text: ch,
            left: x + 15,
            top: 150,
            width: 8,
            height: 18,
            confidence: .3,
          ),
        );
        x += 9;
      }
      final r = parseTunisianInsuranceFields(
        OcrTextResult(
          rawText: '',
          lines: [],
          processedAt: DateTime(2026),
          positionedLines: [
            zone('Adresse', 20, 100),
            zone(
              'PARASITE 42 RUE FICTIVE 3030 REGION AUTRE COLONNE',
              0,
              150,
              w: 950,
            ),
            zone('Marque', 500, 20),
            zone('Contrat N° : SYN-1234', 20, 300, w: 280),
            zone('Compagnie : MUTUELLE FICTIVE', 400, 300, w: 360),
            zone('Du : 01/02/2026', 20, 350, w: 250),
            zone('Au : 31/01/2027', 400, 350, w: 250),
          ],
          positionedElements: [
            OcrTextLine(
              text: 'PARASITE 42 RUE FICTIVE 3030 REGION AUTRE COLONNE',
              left: 0,
              top: 150,
              width: 950,
              height: 18,
              symbols: chars,
            ),
          ],
        ),
      );
      expect(r['address'], phrase);
      expect(r['contract'], 'SYN-1234');
      expect(r['company'], 'MUTUELLE FICTIVE');
      expect(r['from'], '01/02/2026');
      expect(r['to'], '31/01/2027');
    },
  );
  test('two columns, vertical margin, fragments and reversed OCR order', () {
    final events = <Map<String, Object?>>[];
    final result = parseTunisianInsuranceFields(
      text(
        [],
        positions: [
          zone('000099887766', 980, 20, w: 18, angle: 90),
          zone('AUTRE PERSONNE', 680, 160),
          zone('Conducteur', 530, 160),
          zone('SYN-0099', 210, 80),
          zone('N°', 145, 80, w: 30),
          zone('Contrat', 20, 80, w: 115),
          zone('PERSONNE', 210, 160, w: 110),
          zone('FICTIVE', 325, 160, w: 80),
          zone('Nom et Prénom', 20, 160, w: 170),
          zone("Entreprise d'Assurance", 20, 20, w: 200),
          zone('MUTUELLE FICTIVE', 250, 20, w: 200),
          zone('Adresse', 20, 220),
          zone('Chssur', 210, 220),
          zone('Du', 20, 300, w: 30),
          zone('01/02/2026', 70, 300),
          zone('Au', 530, 300, w: 30),
          zone('31/01/2027', 580, 300),
          zone('COPIE', 100, 500),
          zone('COPIE', 200, 550),
          zone('COPIE', 300, 600),
        ],
      ),
      trace: events.add,
    );
    expect(result['contract'], 'SYN-0099');
    expect(result['company'], 'MUTUELLE FICTIVE');
    expect(result['name'], 'PERSONNE FICTIVE');
    expect(result['address'], isNull);
    expect(result['from'], '01/02/2026');
    expect(result['to'], '31/01/2027');
    final diagnostic = events.toString();
    expect(diagnostic, contains('vertical_zone'));
    for (final secret in [
      'SYN-0099',
      'PERSONNE',
      'MUTUELLE',
      'Chssur',
      '01/02/2026',
    ]) {
      expect(diagnostic, isNot(contains(secret)));
    }
  });

  test('right-side company label and table cells below labels', () {
    final r = parseTunisianInsuranceFields(
      text(
        [],
        positions: [
          zone(": Entreprise d'Assurance", 700, 20, w: 250),
          zone('MUTUELLE FICTIVE', 450, 20, w: 220),
          zone('Contrat N°', 400, 100, w: 130),
          zone('SYN-2026/88', 610, 125, w: 140),
          zone('Nom et Prénom / Raison Sociale', 20, 220, w: 350),
          zone('PERSONNE FICTIVE', 70, 270, w: 230),
          zone('MARQUE AUTOMOBILE', 700, 270, w: 220),
          zone('Adresse', 20, 380),
          zone('VILLE-FICTIVE-3030-REGION', 70, 430, w: 360),
          zone('Du', 150, 150, w: 30),
          zone('01/02/2026', 250, 150),
          zone('Au', 150, 180, w: 30),
          zone('31/01/2027', 250, 180),
        ],
      ),
    );
    expect(r['company'], 'MUTUELLE FICTIVE');
    expect(r['contract'], 'SYN-2026/88');
    expect(r['name'], 'PERSONNE FICTIVE');
    expect(r['address'], 'VILLE-FICTIVE-3030-REGION');
    expect(r['from'], '01/02/2026');
    expect(r['to'], '31/01/2027');
  });

  test('elements recover labels contaminated by merged watermark lines', () {
    final result = parseTunisianInsuranceFields(
      OcrTextResult(
        rawText: '',
        lines: [],
        processedAt: DateTime(2026),
        positionedLines: [
          zone('PARASITE Contrat N°', 400, 20, w: 260),
          zone('SYN-0088', 610, 45, w: 130),
          zone('AdresseCh', 20, 180),
          zone('42 RUE FICTIVE', 60, 230, w: 220),
        ],
        positionedElements: [
          zone('Contrat', 450, 20, w: 80),
          zone('N°', 535, 20, w: 30),
          zone('Adresse', 20, 180, w: 95),
        ],
      ),
    );
    expect(result['contract'], 'SYN-0088');
    expect(result['address'], '42 RUE FICTIVE');
  });

  test('address must not contain OCR merged from the vehicle column', () {
    final result = parseTunisianInsuranceFields(
      OcrTextResult(
        rawText: '',
        lines: [],
        processedAt: DateTime(2026),
        positionedLines: [
          zone('Adresse', 20, 100),
          zone('VILLE FICTIVE 3030 TEXTE VEHICULE PARASITE', 0, 150, w: 950),
          zone('Marque', 500, 20),
        ],
        positionedElements: [
          zone('PARASITE', 0, 150, w: 25),
          zone('VILLE-FICTIVE', 30, 150, w: 140),
          zone('3030', 180, 150, w: 50),
          zone('REGION', 240, 150, w: 80),
          zone('AUTRE COLONNE', 330, 150, w: 250),
        ],
      ),
    );
    expect(result['address'], 'VILLE-FICTIVE 3030 REGION');
  });
  test(
    'missing geometry cannot assign following lines from unknown columns',
    () {
      final r = parseTunisianInsuranceFields(
        text([
          "Entreprise d'Assurance",
          '123456789',
          'Nom et Prénom',
          'AUTRE PERSONNE',
          'Adresse : Chssur',
          'Contrat N° : SYN-0001',
          'Du : 02/02/2026',
          'Au : 01/02/2026',
        ]),
      );
      expect(r['company'], isNull);
      expect(r['name'], isNull);
      expect(r['address'], isNull);
      expect(r['to'], isNull);
      expect(r['contract'], 'SYN-0001');
    },
  );
  test('competing dates, numbers and repeated watermark are rejected', () {
    final r = parseTunisianInsuranceFields(
      text(
        [],
        positions: [
          zone('Contrat N°', 20, 20),
          zone('SYN-0001', 180, 20),
          zone('SYN-0002', 180, 20),
          zone("Entreprise d'Assurance", 20, 100, w: 190),
          zone('FILIGRANE', 240, 100),
          zone('FILIGRANE', 240, 200),
          zone('FILIGRANE', 240, 300),
          zone('Au', 20, 400, w: 30),
          zone('01/02/2027', 80, 400),
          zone('02/02/2027', 80, 400),
        ],
      ),
    );
    expect(r['contract'], isNull);
    expect(r['company'], isNull);
    expect(r['to'], isNull);
  });

  for (final labels in [
    [
      'Contrat N°',
      "Entreprise d'Assurance",
      'Nom et Prénom / Raison Sociale',
      'Adresse',
      'Validité Du',
      'Au',
    ],
    ['Police N°', 'Compagnie', 'Sociétaire', 'Adresse', 'Du', 'Au'],
    ['عدد العقد', 'مؤسسة التأمين', 'الاسم و اللقب', 'العنوان', 'من', 'إلى'],
  ]) {
    test('synthetic bilingual template ${labels.first}', () {
      final result = parseTunisianInsuranceFields(
        text([
          '${labels[0]} : SYN-2026/042',
          '${labels[1]} : CTAMA',
          '${labels[2]} : PERSONNE SYNTHETIQUE',
          '${labels[3]} : 42 RUE FICTIVE',
          '${labels[4]} : 01/02/2026',
          '${labels[5]} : 31/01/2027',
          'Attestation N° : ATT-999999',
          'Cachet AGENCE PERSONNE PARASITE',
        ]),
      );
      expect(result, {
        'contract': 'SYN-2026/042',
        'attestation': 'ATT-999999',
        'company': 'CTAMA',
        'name': 'PERSONNE SYNTHETIQUE',
        'address': '42 RUE FICTIVE',
        'vin': null,
        'make': null,
        'type': null,
        'plate': null,
        'from': '01/02/2026',
        'to': '31/01/2027',
      });
    });
  }
  for (final angle in [0.0, 12.0, -10.0, 90.0, -90.0, 180.0]) {
    test('shuffled positioned lines deskew $angle degrees', () {
      OcrTextLine line(String t, double x, double y, double w) {
        final a = angle * math.pi / 180;
        final cx = x + w / 2, cy = y + 5;
        return OcrTextLine(
          text: t,
          left:
              cx * math.cos(a) -
              cy * math.sin(a) -
              (math.cos(a).abs() < .5 ? 10 : w) / 2,
          top:
              cx * math.sin(a) +
              cy * math.cos(a) -
              (math.cos(a).abs() < .5 ? w : 10) / 2,
          width: math.cos(a).abs() < .5 ? 10 : w,
          height: math.cos(a).abs() < .5 ? w : 10,
          angle: angle,
        );
      }

      final result = parseTunisianInsuranceFields(
        text(
          [],
          positions: [
            line('PERSONNE SYNTHETIQUE', 160, 100, 140),
            line('CTAMA CTAMA CTAMA', 400, 400, 180),
            line('Contrat N°', 10, 50, 80),
            line('SYN-0042', 160, 50, 100),
            line('Nom et Prénom', 10, 100, 100),
            line("Entreprise d'Assurance", 10, 20, 130),
            line('CTAMA', 160, 20, 50),
          ],
        ),
      );
      expect(result['name'], 'PERSONNE SYNTHETIQUE');
      expect(result['contract'], 'SYN-0042');
      expect(result['company'], 'CTAMA');
    });
  }
  test('no guessing across regions, repeated stamps, ambiguous values', () {
    final result = parseTunisianInsuranceFields(
      text([
        'Assuré',
        'Adresse',
        'PERSONNE PARASITE',
        'Contrat N° : SYN-0042',
        'Contrat N° : SYN-0088',
        'Attestation N° : ATT-999999',
        'Cachet CTAMA',
        'Cachet CTAMA',
        'Du : 31/02/2026',
        'Au : 30/01/2026',
      ]),
    );
    expect(result['name'], isNull);
    expect(result['contract'], isNull);
    expect(result['company'], isNull);
    expect(result['from'], isNull);
  });
  test('combined dates and Arabic digits', () {
    final result = parseTunisianInsuranceFields(
      text(['Validité Du ٠١/٠٢/٢٠٢٦ Au ٣١/٠١/٢٠٢٧']),
    );
    expect(result['from'], '01/02/2026');
    expect(result['to'], '31/01/2027');
  });
  test('known CTAMA prefix is removed without shortening other names', () {
    for (final entry in {
      'sp CTAMA': 'CTAMA',
      'sp - CTAMA': 'CTAMA',
      'CTAMA': 'CTAMA',
      'SP Assurances Fictives': 'SP Assurances Fictives',
      'Mutuelle CTAMA Fictive': 'Mutuelle CTAMA Fictive',
    }.entries) {
      expect(
        parseTunisianInsuranceFields(
          text(['Compagnie : ${entry.key}']),
        )['company'],
        entry.value,
      );
    }
    final positioned = parseTunisianInsuranceFields(
      text(
        [],
        positions: [
          zone('Compagnie', 10, 20, w: 90),
          zone('sp', 120, 20, w: 15),
          zone('CTAMA', 140, 20, w: 60),
        ],
      ),
    );
    expect(positioned['company'], 'CTAMA');
  });

  test('explicit address labels and abbreviated streets preserve OCR text', () {
    expect(
      parseTunisianInsuranceFields(
        text([
          'Adresse de l’assuré：42 R. FICTIVE AU PARC',
          'Contrat N° : SYN-0042',
        ]),
      )['address'],
      '42 R. FICTIVE AU PARC',
    );
    expect(
      parseTunisianInsuranceFields(
        text(
          [],
          positions: [
            zone('Adresse du souscripteur', 20, 70, w: 204),
            zone('12 QUARTIER FICTIF', 24, 102, w: 170),
          ],
        ),
      )['address'],
      '12 QUARTIER FICTIF',
    );
    expect(
      parseTunisianInsuranceFields(
        text(['Adresse postale : ILLISIBLE']),
      )['address'],
      isNull,
    );
  });

  const vin = 'VF1ABCD3141592650';
  test(
    'CTAMA columns use coordinates for address, chassis and vehicle fields',
    () {
      final positioned = [
        zone('ZXF', 700, 298, w: 82),
        zone('N° Imm.', 515, 585, w: 83),
        zone('EXEMPLE 6789 NORD Cylindrée', 180, 518, w: 515),
        zone('Cachet Agence', 25, 560, w: 175),
        zone('99 RUE DE L AGENCE 4567', 25, 590, w: 237),
        zone(vin, 670, 408, w: 190),
        zone('N° Série', 515, 367, w: 110),
        zone('Puissance fiscale : 5', 515, 455, w: 170),
        zone('Identification du véhicule', 530, 246, w: 250),
        zone('Marque', 515, 298, w: 75),
        zone('Assuré / Participant / Sociétaire', 25, 246, w: 330),
        zone('Type', 515, 335, w: 65),
        zone('B42', 720, 335, w: 65),
        zone('Nom et Prénom : PERSONNE FICTIVE', 25, 310, w: 350),
        zone('4321TU103', 730, 585, w: 120),
        zone('Adresse', 25, 431, w: 90),
        zone("Entreprise d'Assurance : sp CTAMA", 25, 32, w: 335),
        zone('Contrat N° : SYN-0042', 25, 82, w: 210),
        zone('Validité Du : 01/02/2026 Au : 31/01/2027', 25, 152, w: 400),
      ];
      final elements = [
        zone('EXEMPLE', 180, 518, w: 75),
        zone('6789', 263, 518, w: 41),
        zone('NORD', 310, 518, w: 50),
        zone('Cylindrée', 530, 518, w: 113),
      ];
      final result = parseTunisianInsuranceFields(
        OcrTextResult(
          rawText: positioned.map((l) => l.text).join('\n'),
          lines: positioned.map((l) => l.text).toList(),
          processedAt: DateTime(2026),
          positionedLines: positioned,
          positionedElements: elements,
        ),
      );
      expect(result['address'], 'EXEMPLE 6789 NORD');
      expect(result['vin'], vin);
      expect(result['plate'], '4321TU103');
      expect(result['make'], 'ZXF');
      expect(result['type'], 'B42');
      expect(result['contract'], 'SYN-0042');
      expect(result['company'], 'CTAMA');
      expect(result['name'], 'PERSONNE FICTIVE');
      expect(result['from'], '01/02/2026');
      expect(result['to'], '31/01/2027');
    },
  );

  for (final label in [
    'VIN',
    'V.I.N.',
    'N° de châssis',
    'N° Série',
    'No Serie',
    'N ° Série',
    '№ Série',
    'Numéro du châssis',
    'Immatriculation ou numéro du châssis',
    'Nº de série',
    'Numéro de série du véhicule',
    'رقم الهيكل',
  ]) {
    test('VIN label $label supports spaced and lowercase OCR fragments', () {
      final result = parseTunisianInsuranceFields(
        text(['$label : vf1abcd3-141592650']),
      );
      expect(result['vin'], vin);
    });
  }

  test('VIN geometry can associate a value on the same row or below', () {
    for (final value in [zone(vin, 180, 60), zone(vin, 33, 92)]) {
      final result = parseTunisianInsuranceFields(
        text([], positions: [value, zone('N° de châssis', 20, 60, w: 130)]),
      );
      expect(result['vin'], vin);
    }
  });

  test('VIN is absent for ambiguous, invalid or unrelated OCR values', () {
    for (final lines in [
      ['N° de série du contrat : $vin'],
      ['Contrat N° : $vin'],
      ['VIN : VF1ABCD314159265O'],
      ['VIN : 12345678901234567'],
      ['VIN : $vin', 'N° de série : VF1ABCD3141592651'],
      ['VIN', 'Contrat N°', vin],
    ]) {
      expect(parseTunisianInsuranceFields(text(lines))['vin'], isNull);
    }
    final blocked = parseTunisianInsuranceFields(
      text(
        [],
        positions: [
          zone('VIN', 14, 50, w: 36),
          zone('Moteur', 65, 50, w: 70),
          zone(vin, 155, 50, w: 150),
        ],
      ),
    );
    expect(blocked['vin'], isNull);
  });

  test(
    'local parser and adapter preserve address and distinct identifiers',
    () {
      final fields = InsuranceOcrAdapter.localFields(
        OcrService().parseInsuranceDocument(
          text([
            'Contrat N° : SYN-0042',
            'Attestation N° : ATT-999999',
            'Adresse : 42 RUE FICTIVE',
            'VIN : $vin',
          ]),
        ),
      );
      expect(fields['contractNumber'], 'SYN-0042');
      expect(fields['attestationNumber'], 'ATT-999999');
      expect(fields['insuredAddress'], '42 RUE FICTIVE');
      expect(fields['vehicleSerialNumber'], vin);
      final reviewed = InsuranceConfirmationMapper.fromReviewedFields(
        fields: {
          for (final e in fields.entries) e.key: e.value?.toString() ?? '',
          'insuredFullName': 'PERSONNE CORRIGEE',
          'startDate': '01/02/2026',
          'endDate': '31/01/2027',
        },
        id: 'synthetic-insurance',
        userId: 'synthetic-owner',
        now: DateTime(2026),
      );
      expect(reviewed.insuredFullName, 'PERSONNE CORRIGEE');
      expect(reviewed.insuredAddress, '42 RUE FICTIVE');
      expect(reviewed.vehicleSerialNumber, vin);
      expect(reviewed.contractNumber, 'SYN-0042');
      expect(reviewed.startDate, DateTime(2026, 2, 1));
    },
  );
}
