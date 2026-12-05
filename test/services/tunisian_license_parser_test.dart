import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/services/tunisian_license_parser.dart';

DriverLicenseData _parse(
  String text, {
  List<OcrTextLine> positioned = const [],
}) {
  return OcrService().parseDriverLicense(
    OcrTextResult(
      rawText: text,
      lines: text.split('\n'),
      positionedLines: positioned,
      processedAt: DateTime(2026),
    ),
  );
}

OcrTextLine _line(
  String text,
  double left,
  double top,
  double width, {
  double? confidence,
}) => OcrTextLine(
  text: text,
  left: left,
  top: top,
  width: width,
  height: 12,
  confidence: confidence,
);

void main() {
  test('field 9 accepts Latin codes with bilingual annotations and bullets', () {
    final data = _parse('9. B (ب) • BE (ب هـ)، CE (ج هـ)');
    expect(data.category, 'B, BE, CE');
    expect(_parse('9. ب هـ').category, isNull);
    expect(_parse('9. B NOM-FICTIF').category, isNull);
  });

  const identity = '''
1. NOM-FICTIF
2. PRÉNOM-FICTIF
3. 01/02/1992 VILLE FICTIVE''';

  test('partial boxes retain reliable text from other ML Kit blocks', () {
    final data = _parse(
      '''$identity
5. 01 / 999999
4d. 0000 9876
4a23/06/2020
4b23-06-2030
9B BE''',
      positioned: [
        _line('1. NOM-FICTIF', 31, 12, 90),
        _line('2. PRÉNOM-FICTIF', 31, 25, 110),
        _line('3. 01/02/1992 VILLE FICTIVE', 31, 39, 130),
        _line('5. 01 / 999999', 31, 85, 0),
      ],
    );
    expect(data.lastName, 'NOM-FICTIF');
    expect(data.firstName, 'PRÉNOM-FICTIF');
    expect(data.dateOfBirth, '01/02/1992');
    expect(data.birthPlace, 'VILLE FICTIVE');
    expect(data.licenseNumber, '01/999999');
    expect(data.nationalId, '00009876');
    expect(data.issueDate, '23/06/2020');
    expect(data.expiryDate, '23/06/2030');
    expect(data.category, 'B, BE');
    expect(data.uncertainFields, contains('licenseNumber'));
  });

  test('unlabelled permit data uses unique candidates and stays uncertain', () {
    final data = _parse('''$identity
23-06-2030
23/06/2020
O1 99999O
01021992
00009876
B; CE''');
    expect(data.licenseNumber, '01/999990');
    expect(data.nationalId, '00009876');
    expect(data.issueDate, '23/06/2020');
    expect(data.expiryDate, '23/06/2030');
    expect(data.category, 'B, CE');
    expect(
      data.uncertainFields,
      containsAll([
        'licenseNumber',
        'nationalId',
        'issueDate',
        'expiryDate',
        'category',
      ]),
    );
    expect(data.confidence, greaterThan(.7));
  });

  test(
    'combined identifiers and category use box positions when text is shuffled',
    () {
      final data = _parse(
        '''$identity
BE
01/999999 0000 9876
CE''',
        positioned: [
          _line('CE', 130, 15, 18), // stray code above the permit fields
          _line('BE', 31, 95, 20),
          _line('01/999999 0000 9876', 31, 81, 145),
        ],
      );
      expect(data.licenseNumber, '01/999999');
      expect(data.nationalId, '00009876');
      expect(data.category, 'BE');
      expect(
        data.uncertainFields,
        containsAll(['licenseNumber', 'nationalId', 'category']),
      );
    },
  );

  test(
    'split and stacked date labels use local geometry instead of OCR order',
    () {
      final data = _parse(
        identity,
        positioned: [
          _line('b.', 49, 73, 15),
          _line('23-06-2030', 67, 73, 65),
          _line('4', 31, 73, 12),
          _line('4a.', 31, 52, 20),
          _line('23/06/2020', 31, 64, 64),
          _line('9.', 31, 90, 18),
          _line('B BE', 57, 90, 28),
          _line('NOM-FICTIF', 89, 90, 80),
        ],
      );
      expect(data.issueDate, '23/06/2020');
      expect(data.expiryDate, '23/06/2030');
      expect(data.category, 'B, BE');
    },
  );

  test(
    'ambiguous identifiers, unassigned date and name-like category stay empty',
    () {
      final data = _parse('''$identity
01/999999
02/999998
00009876
23/06/2030
B NOM-FICTIF''');
      expect(data.licenseNumber, isNull);
      expect(data.nationalId, isNull);
      expect(data.issueDate, isNull);
      expect(data.expiryDate, isNull);
      expect(data.category, isNull);
    },
  );

  test('development trace exposes shapes and boxes without OCR values', () {
    final trace = describeTunisianLicenseOcr(
      OcrTextResult(
        rawText: '4a. 23/06/2020\n00009876',
        lines: const ['4a. 23/06/2020', '00009876'],
        processedAt: DateTime(2026),
        positionedLines: [_line('4a. 23/06/2020', 31, 52, 82)],
      ),
    ).join('\n');
    expect(trace, contains('box=31,52,82,12 markers=4a shapes=date'));
    expect(trace, contains('box=none markers= shapes=eight-digits'));
    expect(trace, isNot(contains('23/06/2020')));
    expect(trace, isNot(contains('00009876')));
  });

  test('official numbering survives shuffled and merged OCR lines', () {
    final data = _parse('''
REPUBLIQUE TUNISIENNE
9. AA ; B+E / CE
4 b) 23-06-2030 5: 01 - 999999
2) PRÉNOM-FICTIF
4d. 0000 0000
3: 1 - 2 - 1992, VILLE FICTIVE 4.a: 23/06/2020
1. NOM-FICTIF
''');
    expect(data.lastName, 'NOM-FICTIF');
    expect(data.firstName, 'PRÉNOM-FICTIF');
    expect(data.dateOfBirth, '01/02/1992');
    expect(data.birthPlace, 'VILLE FICTIVE');
    expect(data.issueDate, '23/06/2020');
    expect(data.expiryDate, '23/06/2030');
    expect(data.nationalId, '00000000');
    expect(data.licenseNumber, '01/999999');
    expect(data.category, 'AA, BE, CE');
    expect(data.confidence, 1);
    expect(data.uncertainFields, isEmpty);
  });

  test('ML Kit positions join split columns and stop at the next label', () {
    final data = _parse(
      '1.\n2.\nNOM-FICTIF\nPRÉNOM-FICTIF',
      positioned: [
        _line('23/06/2030', 195, 54, 64),
        _line('VILLE FICTIVE', 117, 39, 75),
        _line('NOM-FICTIF', 56, 12, 79),
        _line('4b', 173, 54, 18),
        _line('1.', 31, 12, 10),
        _line('3.', 31, 39, 10),
        _line('4a.', 31, 54, 16),
        _line('01-02-1992', 54, 39, 61),
        _line('2.', 31, 25, 10),
        _line('PRÉNOM-FICTIF', 54, 25, 85, confidence: .4),
        _line('9. B', 31, 69, 25),
        _line('BE', 59, 69, 14),
      ],
    );
    expect(data.lastName, 'NOM-FICTIF');
    expect(data.firstName, 'PRÉNOM-FICTIF');
    expect(data.dateOfBirth, '01/02/1992');
    expect(data.birthPlace, 'VILLE FICTIVE');
    expect(data.issueDate, isNull);
    expect(data.expiryDate, '23/06/2030');
    expect(data.category, 'B, BE');
    expect(data.uncertainFields, containsAll(['firstName', 'issueDate']));
    expect(data.confidence, lessThan(.65));
  });

  test('missing 4a–4d markers leave official field meanings intact', () {
    final data = _parse('''
2 PRÉNOM-FICTIF
1 NOM-FICTIF
5 00000099
3 ٢٩/٠٢/١٩٩٢ - VILLE FICTIVE
9 NOM-FICTIF
''');
    expect(data.lastName, 'NOM-FICTIF');
    expect(data.firstName, 'PRÉNOM-FICTIF');
    expect(data.licenseNumber, '00000099');
    expect(data.dateOfBirth, '29/02/1992');
    expect(data.category, isNull);
    expect(data.nationalId, isNull);
    expect(
      data.uncertainFields,
      containsAll(['category', 'issueDate', 'expiryDate']),
    );
    expect(data.uncertainFields, isNot(contains('nationalId')));
    expect(data.confidence, .625);
  });

  test(
    'rejects invalid or conflicting values and does not use CIN as permit',
    () {
      final data = _parse('''
1. NOM-FICTIF
1. AUTRE-FICTIF
2. PRÉNOM-FICTIF
3. 31/02/1992
4a. 23/06/2025
4b. 23/06/2020
4d. 00000000
5. 00000000
9. B NOM-FICTIF
''');
      expect(data.lastName, isNull);
      expect(data.dateOfBirth, isNull);
      expect(data.licenseNumber, isNull);
      expect(data.category, isNull);
      expect(data.issueDate, '23/06/2025');
      expect(data.expiryDate, '23/06/2020');
      expect(
        data.uncertainFields,
        containsAll([
          'lastName',
          'dateOfBirth',
          'issueDate',
          'expiryDate',
          'licenseNumber',
          'category',
        ]),
      );
      expect(data.confidence, .25);
    },
  );

  test(
    'labelled text and adjacent values remain editable with lower confidence',
    () {
      final data = _parse('''
Nom : NOM-FICTIF
Prénom
PRÉNOM-FICTIF
Lieu de naissance : VILLE FICTIVE
Date de délivrance : 03-04-2021
Date d’expiration : 03/04/2031
CIN: non lisible
''');
      expect(data.firstName, 'PRÉNOM-FICTIF');
      expect(data.birthPlace, 'VILLE FICTIVE');
      expect(data.issueDate, '03/04/2021');
      expect(data.expiryDate, '03/04/2031');
      expect(data.uncertainFields, containsAll(['firstName', 'nationalId']));
    },
  );

  test('older numbering still works when independently identified', () {
    final data = _parse('''
1. 01/999999
2. 01/02/2020
3. NOM-FICTIF
4. PRÉNOM-FICTIF
5. VILLE FICTIVE
8. B+E
''');
    expect(data.licenseNumber, '01/999999');
    expect(data.issueDate, '01/02/2020');
    expect(data.lastName, 'NOM-FICTIF');
    expect(data.firstName, 'PRÉNOM-FICTIF');
    expect(data.birthPlace, 'VILLE FICTIVE');
    expect(data.category, 'BE');
    expect(data.dateOfBirth, isNull);
  });

  test('standalone dates and names have no implied field assignment', () {
    final data = _parse('NOM-FICTIF\nPRÉNOM-FICTIF\n2/2/1992\nB');
    expect(data.isEmpty, isTrue);
    expect(data.confidence, 0);
  });
}
