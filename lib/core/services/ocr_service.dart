import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;

import '../models/insurance_ocr_response.dart';
import '../models/ocr_result.dart';
import 'insurance_ocr_adapter.dart';
import 'ocr_text_cleaner.dart';
import 'tunisian_license_parser.dart';
import 'tunisian_insurance_parser.dart';

enum LocalDocumentOcrFailure implements Exception { noFields, wrongType }

abstract interface class DocumentScanner {
  Future<DriverLicenseData> readDriverLicense(File image);
  Future<VehicleDocumentData> readVehicleRegistration(File image);
  Future<InsuranceOcrResponse> readInsurance(File image);
}

// service principal mte3 OCR
// yesta3mel Google ML Kit Text Recognition bech ya9ra text men image
// ba3ed yparse raw text l data structured: carte grise, assurance, permis
class OcrService implements DocumentScanner {
  final TextRecognizer _textRecognizer = TextRecognizer();

  Future<DriverLicenseData> readDriverLicense(File image) async {
    final text = await recognizeFromFile(image);
    _checkDocumentTitle(text.rawText, 'driving_license');
    final data = parseDriverLicense(text);
    if ([
      data.firstName,
      data.lastName,
      data.licenseNumber,
      data.nationalId,
      data.dateOfBirth,
      data.birthPlace,
      data.issueDate,
      data.expiryDate,
      data.category,
    ].every((value) => value == null || value.trim().isEmpty)) {
      throw LocalDocumentOcrFailure.noFields;
    }
    return data;
  }

  Future<VehicleDocumentData> readVehicleRegistration(File image) async {
    final data = await extractVehicleDocument(image);
    _checkDocumentTitle(data.rawText, 'vehicle_registration');
    if ([
      data.plateNumber,
      data.vin,
      data.brand,
      data.model,
    ].every((value) => value == null || value.trim().isEmpty)) {
      throw LocalDocumentOcrFailure.noFields;
    }
    return data;
  }

  Future<InsuranceOcrResponse> readInsurance(File image) async {
    final text = await recognizeFromFile(image);
    _checkDocumentTitle(text.rawText, 'insurance');
    final data = parseInsuranceDocument(OcrTextCleaner.clean(text));
    final fields = InsuranceOcrAdapter.localFields(data);
    if (!InsuranceOcrAdapter.hasMeaningfulExtraction(fields)) {
      throw LocalDocumentOcrFailure.noFields;
    }
    return InsuranceOcrResponse(
      success: true,
      documentType: 'insurance',
      fields: InsuranceOcrFields.fromJson(fields),
      confidence: data.confidence,
      engine: 'mlkit-local',
    );
  }

  // Reject a conflicting heading when it is legible. Cropped or worn
  // documents can lack a heading and still supply fields for human review.
  static void _checkDocumentTitle(String? text, String expectedType) {
    if (text == null) return;
    final titles = {
      'driving_license': r'PERMIS\s+DE\s+CONDUIRE|DRIVING\s+LICEN[CS]E',
      'vehicle_registration':
          r"CERTIFICAT\s+D['’ ]\s*IMMATRICULATION|CARTE\s+GRISE",
      'insurance': r"ATTESTATION\s+D['’ ]\s*ASSURANCE",
    };
    final detected = titles.entries.where((entry) {
      return RegExp(
        '^\\s*(?:${entry.value})\\s*[:.]*\\s*\$',
        caseSensitive: false,
        multiLine: true,
      ).hasMatch(text);
    }).map((entry) => entry.key).toList();
    if (detected.length == 1 && detected.single != expectedType) {
      throw LocalDocumentOcrFailure.wrongType;
    }
  }

  /// Recognize text from image file
  Future<OcrTextResult> recognizeFromFile(File imageFile) =>
      recognizeInputImage(InputImage.fromFile(imageFile));

  Future<OcrTextResult> recognizeInputImage(InputImage inputImage) async {
    try {
      final recognizedText = await _textRecognizer.processImage(inputImage);

      final lines = recognizedText.blocks
          .expand((block) => block.lines)
          .map((line) => line.text)
          .toList();

      final rawText = recognizedText.text;

      return OcrTextResult(
        rawText: rawText,
        lines: lines,
        processedAt: DateTime.now(),
        positionedElements: [
          for (final block in recognizedText.blocks.asMap().entries)
            for (final line in block.value.lines)
              for (final element in line.elements)
                OcrTextLine(
                  text: element.text,
                  left: element.boundingBox.left,
                  top: element.boundingBox.top,
                  width: element.boundingBox.width,
                  height: element.boundingBox.height,
                  angle: element.angle,
                  confidence: element.confidence,
                  blockIndex: block.key,
                  symbols: [
                    for (final symbol in element.symbols)
                      OcrTextLine(
                        text: symbol.text,
                        left: symbol.boundingBox.left,
                        top: symbol.boundingBox.top,
                        width: symbol.boundingBox.width,
                        height: symbol.boundingBox.height,
                        angle: symbol.angle,
                        confidence: symbol.confidence,
                      ),
                  ],
                ),
        ],
        positionedLines: [
          for (final block in recognizedText.blocks.asMap().entries)
            for (final line in block.value.lines)
              OcrTextLine(
                text: line.text,
                left: line.boundingBox.left,
                top: line.boundingBox.top,
                width: line.boundingBox.width,
                height: line.boundingBox.height,
                angle: line.angle,
                confidence: line.confidence,
                blockIndex: block.key,
              ),
        ],
      );
    } catch (e) {
      throw Exception('Error processing image: $e');
    }
  }

  /// Retry incomplete cards at right angles without replacing readable fields.
  Future<VehicleDocumentData> extractVehicleDocument(File imageFile) async {
    var data = parseVehicleDocument(
      OcrTextCleaner.clean(await recognizeFromFile(imageFile)),
    );
    bool complete() => [
      data.plateNumber,
      data.brand,
      data.model,
      data.vin,
    ].every((value) => value != null && value.trim().isNotEmpty);
    if (complete()) return data;

    Directory? temporary;
    try {
      final bytes = await imageFile.readAsBytes();
      temporary = await Directory.systemTemp.createTemp('vehicle_ocr_');
      for (final angle in [90, 270]) {
        final rotatedBytes = await compute(_rotateVehicleImage, (bytes, angle));
        if (rotatedBytes == null) break;
        final rotated = File('${temporary.path}/rotation_$angle.jpg');
        await rotated.writeAsBytes(rotatedBytes, flush: true);
        final next = parseVehicleDocument(
          OcrTextCleaner.clean(await recognizeFromFile(rotated)),
        );
        // Readings of a different VIN must never supply this vehicle's fields.
        if (data.vin != null && next.vin != null && data.vin != next.vin) {
          continue;
        }
        final plate = data.plateNumber ?? next.plateNumber;
        final brand = data.brand ?? next.brand;
        final manufacturerType = data.manufacturerType ?? next.manufacturerType;
        final model = data.model ??
            (next.model?.toUpperCase() == manufacturerType?.toUpperCase()
                ? null
                : next.model);
        final vin = data.vin ?? next.vin;
        data = VehicleDocumentData(
          ownerName: data.ownerName ?? next.ownerName,
          plateNumber: plate,
          vin: vin,
          registrationNumber:
              data.registrationNumber ?? next.registrationNumber,
          brand: brand,
          model: model,
          manufacturerType: manufacturerType,
          registrationDate: data.registrationDate ?? next.registrationDate,
          rawText: data.rawText,
          confidence:
              [
                plate,
                brand,
                model,
                vin,
              ].where((value) => value != null && value.isNotEmpty).length /
              4,
        );
        if (complete()) break;
      }
    } catch (_) {
      // A failed optional pass must preserve the readable original fields.
    } finally {
      if (temporary != null) {
        try {
          await temporary.delete(recursive: true);
        } catch (_) {}
      }
    }
    return data;
  }

  /// Extract structured vehicle data from OCR text (Tunisian carte grise)
  VehicleDocumentData parseVehicleDocument(OcrTextResult ocrResult) {
    final rawText = ocrResult.rawText;
    final lines = ocrResult.lines
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    // Part 6 privacy: raw OCR text is never logged (debug builds included).

    String? ownerName;
    String? ownerCin;
    String? plateNumber;
    String? vin;
    String? registrationNumber;
    String? brand;
    String? vehicleType;
    String? registrationDate;

    // Extract VIN first (17 characters alphanumeric, excluding I, O, Q)
    vin = _carteGriseExtractVin(rawText, lines);

    // Extract brand (Constructeur / الصانع) - pass VIN to exclude fragments
    brand = _carteGriseExtractBrand(lines, vin);
    brand = _readablePositionedValue(brand, ocrResult.positionedLines);

    final modelOnLabel = _carteGriseInlineValue(
      lines,
      _commercialModelLabel,
      vin,
      brand,
    );
    // On bilingual cards the left-hand value has its own box. OCR can append
    // fragments from the neighboring column to the printed label.
    final manufacturerType =
        _carteGrisePositionedValue(
          ocrResult.positionedLines,
          _manufacturerTypeLabel,
          _commercialModelLabel,
          vin,
          brand,
        ) ??
        _carteGriseInlineValue(lines, _manufacturerTypeLabel, vin, brand) ??
        _carteGriseFollowingValue(
          lines,
          _manufacturerTypeLabel,
          vin,
          brand,
          excluded: modelOnLabel,
        );
    final model = (modelOnLabel?.toUpperCase() == manufacturerType?.toUpperCase()
            ? null
            : modelOnLabel) ??
        _carteGrisePositionedValue(
          ocrResult.positionedLines,
          _commercialModelLabel,
          _manufacturerTypeLabel,
          vin,
          brand,
          excluded: manufacturerType,
        ) ??
        _readablePositionedValue(
          _carteGriseFollowingValue(
            lines,
            _commercialModelLabel,
            vin,
            brand,
            excluded: manufacturerType,
          ),
          ocrResult.positionedLines,
        );

    // Extract plate number (Tunisian format) - pass VIN to exclude fragments
    plateNumber =
        _carteGriseExtractPlateNumber(rawText, lines, vin) ??
        _carteGriseExtractPositionedPlate(ocrResult.positionedLines, vin);

    // Extract owner name (Nom et Prénom / الاسم واللقب)
    ownerName = _carteGriseExtractOwnerName(lines);

    // Extract owner CIN
    ownerCin = _carteGriseExtractOwnerCin(lines);

    // Extract vehicle type (Genre)
    vehicleType = _carteGriseExtractVehicleType(lines);

    // Extract first registration date (Date première mise en circulation / تاريخ أول إذن بالجولان)
    registrationDate = _carteGriseExtractRegistrationDate(lines);

    // Calculate confidence based on extracted fields (VIN and brand are most important)
    int extractedFields = 0;
    if (vin != null) extractedFields++;
    if (brand != null) extractedFields++;
    if (model != null) extractedFields++;
    if (plateNumber != null) extractedFields++;
    double confidence = extractedFields / 4.0;

    if (kDebugMode) {
      debugPrint('Carte grise parse completed:');
      debugPrint('  vin: ${vin != null ? "present" : "absent"}');
      debugPrint('  brand: ${brand != null ? "present" : "absent"}');
      debugPrint('  model: ${model != null ? "present" : "absent"}');
      debugPrint(
        '  plateNumber: ${plateNumber != null ? "present" : "absent"}',
      );
      debugPrint('  ownerName: ${ownerName != null ? "present" : "absent"}');
      debugPrint('  ownerCin: ${ownerCin != null ? "present" : "absent"}');
      debugPrint(
        '  vehicleType: ${vehicleType != null ? "present" : "absent"}',
      );
      debugPrint(
        '  registrationDate: ${registrationDate != null ? "present" : "absent"}',
      );
      debugPrint('  confidence: $confidence');
    }

    return VehicleDocumentData(
      ownerName: ownerName,
      plateNumber: plateNumber,
      vin: vin,
      registrationNumber: registrationNumber,
      brand: brand,
      model: model,
      manufacturerType: manufacturerType,
      registrationDate: registrationDate,
      rawText: ocrResult.rawText,
      confidence: confidence,
    );
  }

  /// Extract structured insurance document data from OCR text (Tunisian attestation d'assurance)
  InsuranceDocumentData parseInsuranceDocument(OcrTextResult ocrResult) {
    final fields = parseTunisianInsuranceFields(
      ocrResult,
      trace:
          kDebugMode && const bool.fromEnvironment('INSURANCE_OCR_DIAGNOSTICS')
          ? (event) => debugPrint('INSURANCE_OCR ${jsonEncode(event)}')
          : null,
    );
    final lines = ocrResult.lines
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    String? insuranceNumber;
    String? companyName;
    String? policyHolderName;
    String? policyType;
    String? contractNumber;
    String? validFrom;
    String? validTo;
    String? vehiclePlate;
    String? vin;
    String? vehicleBrand;
    String? vehicleModel;

    // Extract insurance number (near Attestation d'Assurance / شهادة تأمين)
    insuranceNumber = fields['attestation'];

    // Extract company name (Entreprise d'Assurance / مؤسسة التأمين)
    companyName = fields['company'];

    // Extract policy holder name (Assuré / Participant / المؤمن له)
    policyHolderName = fields['name'];

    // Extract policy type / usage (Usage / الاستعمال)
    policyType = _insuranceExtractPolicyType(lines);

    // Extract contract number (Contrat N° / عدد العقد)
    contractNumber = fields['contract'];

    // Extract validity dates (Validité Du/Au / من/إلى)
    validFrom = fields['from'];
    validTo = fields['to'];

    // Extract vehicle information (optional)
    vehicleBrand = fields['make'];
    vehicleModel = fields['type'];
    vin = fields['vin'];
    vehiclePlate = fields['plate'];

    // Calculate confidence based on extracted fields
    int extractedFields = 0;
    if (insuranceNumber != null) extractedFields++;
    if (companyName != null) extractedFields++;
    if (policyHolderName != null) extractedFields++;
    if (policyType != null) extractedFields++;
    double confidence = extractedFields / 4.0;

    return InsuranceDocumentData(
      insuranceNumber: insuranceNumber,
      companyName: companyName,
      policyHolderName: policyHolderName,
      insuredAddress: fields['address'],
      policyType: policyType,
      contractNumber: contractNumber,
      validFrom: validFrom,
      validTo: validTo,
      vehiclePlate: vehiclePlate,
      vin: vin,
      vehicleBrand: vehicleBrand,
      vehicleModel: vehicleModel,
      rawText: ocrResult.rawText,
      confidence: confidence,
    );
  }

  /// Extract structured driver license data using ML Kit line positions.
  DriverLicenseData parseDriverLicense(OcrTextResult ocrResult) {
    final data = parseTunisianDriverLicense(ocrResult);
    if (kDebugMode && const bool.fromEnvironment('AXIORA_PERMIS_OCR_TRACE')) {
      for (final row in describeTunisianLicenseOcr(ocrResult)) {
        debugPrint('Permis ML Kit: $row');
      }
      final found = [
        if (data.lastName != null) '1',
        if (data.firstName != null) '2',
        if (data.dateOfBirth != null) '3-date',
        if (data.birthPlace != null) '3-place',
        if (data.issueDate != null) '4a',
        if (data.expiryDate != null) '4b',
        if (data.nationalId != null) '4d',
        if (data.licenseNumber != null) '5',
        if (data.category != null) '9',
      ];
      debugPrint(
        'Permis parsing: fields=$found uncertain=${data.uncertainFields} '
        'score=${data.confidence}',
      );
    }
    return data;
  }

  /// Dispose resources
  Future<void> dispose() async {
    await _textRecognizer.close();
  }
}

// ============================================================================
// Carte Grise (Vehicle Registration) Parsing Helper Functions
// ============================================================================

Uint8List? _rotateVehicleImage((Uint8List, int) input) {
  final decoded = img.decodeImage(input.$1);
  if (decoded == null) return null;
  var upright = img.bakeOrientation(decoded);
  if (math.max(upright.width, upright.height) > 2200) {
    upright = img.copyResize(
      upright,
      width: upright.width >= upright.height ? 2200 : null,
      height: upright.height > upright.width ? 2200 : null,
    );
  }
  return img.encodeJpg(img.copyRotate(upright, angle: input.$2), quality: 95);
}

String? _readablePositionedValue(String? value, List<OcrTextLine> lines) {
  if (value == null) return null;
  final sources = lines
      .where(
        (line) => _normalizeForSearch(line.text) == _normalizeForSearch(value),
      )
      .toList();
  if (sources.isNotEmpty &&
      sources.every(
        (line) => line.confidence != null && line.confidence! < 0.8,
      )) {
    return null;
  }
  return value;
}

final _commercialModelLabel = RegExp(
  r'^(?:TYPE COMMERCIAL|MODELE?|النوع التجاري)(?=$|[^A-Z0-9])',
);
final _manufacturerTypeLabel = RegExp(
  r'^(?:(?:TYPE|IYPE|LYPE) CONS[A-Z]{4,12}|نوع الصانع)(?=$|[^A-Z0-9])',
);

double? _carteGriseLabelDistance(OcrTextLine label, OcrTextLine value) {
  if (identical(label, value)) return null;
  final angle = (label.angle ?? 0) * math.pi / 180;
  final cosine = math.cos(angle);
  final sine = math.sin(angle);
  final thickness = sine.abs() * label.width + cosine.abs() * label.height;
  if (thickness <= 0) return null;
  if (value.angle != null) {
    final delta = (value.angle! - (label.angle ?? 0)).abs() % 180;
    if (math.min(delta, 180 - delta) > 15) return null;
  }
  final dx = value.left + value.width / 2 - label.left - label.width / 2;
  final dy = value.top + value.height / 2 - label.top - label.height / 2;
  final along = (dx * cosine + dy * sine).abs() / thickness;
  final across = (-dx * sine + dy * cosine).abs() / thickness;
  return along <= 10 && across <= 2.5 ? along + across * 2 : null;
}

bool _isCarteGriseModelValue(String value, String? vin, String? brand) =>
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9 ./-]{0,24}$').hasMatch(value) &&
    !RegExp(r'^\d{4}[./-]').hasMatch(value) &&
    _isValidModelCandidate(value, vin, {?brand});

String? _carteGrisePositionedValue(
  List<OcrTextLine> lines,
  RegExp field,
  RegExp other,
  String? vin,
  String? brand, {
  String? excluded,
}) {
  final labels = lines.where(
    (line) => field.hasMatch(_normalizeForSearch(line.text)),
  );
  final otherLabels = lines.where(
    (line) => other.hasMatch(_normalizeForSearch(line.text)),
  ).toList();
  String? result;
  var best = double.infinity;
  for (final label in labels) {
    for (final line in lines) {
      final value = line.text.trim();
      if (value.toUpperCase() == excluded?.toUpperCase() ||
          (line.confidence ?? 1) < 0.8 ||
          !_isCarteGriseModelValue(value, vin, brand)) {
        continue;
      }
      final score = _carteGriseLabelDistance(label, line);
      if (score == null || score >= best || otherLabels.any((otherLabel) {
        final otherScore = _carteGriseLabelDistance(otherLabel, line);
        return otherScore != null && otherScore <= score;
      })) {
        continue;
      }
      result = value;
      best = score;
    }
  }
  return result;
}

String? _carteGriseInlineValue(
  List<String> lines,
  RegExp field,
  String? vin,
  String? brand,
) {
  for (final line in lines) {
    final normalized = _normalizeForSearch(line);
    final label = field.firstMatch(normalized);
    if (label == null) continue;
    final value = _valueAfterLabel(line, normalized, label.group(0)!);
    if (value != null && _isCarteGriseModelValue(value, vin, brand)) return value;
  }
  return null;
}

String? _carteGriseFollowingValue(
  List<String> lines,
  RegExp field,
  String? vin,
  String? brand, {
  String? excluded,
}) {
  for (var i = 0; i + 1 < lines.length; i++) {
    final normalized = _normalizeForSearch(lines[i]);
    final label = field.firstMatch(normalized);
    if (label == null ||
        _valueAfterLabel(lines[i], normalized, label.group(0)!) != null) {
      continue;
    }
    final value = lines[i + 1];
    if (value.toUpperCase() != excluded?.toUpperCase() &&
        _isCarteGriseModelValue(value, vin, brand)) {
      return value;
    }
  }
  return null;
}

String _plateDigits(String text) => String.fromCharCodes(
  text.trim().runes.map((rune) {
    if (rune >= 0x0660 && rune <= 0x0669) return rune - 0x0660 + 48;
    if (rune >= 0x06f0 && rune <= 0x06f9) return rune - 0x06f0 + 48;
    return rune;
  }),
);

String? _carteGriseExtractPositionedPlate(
  List<OcrTextLine> lines,
  String? vin,
) {
  final labels = lines.where((line) {
    final text = line.text.toUpperCase();
    return !text.contains('CERTIFICAT') &&
        RegExp(
          r'IMMATRICULATION|^N.{0,10}IMM|PLAQUE|REGISTRATION\s*(?:NO|NUMBER)|رقم التسجيل',
        ).hasMatch(text);
  }).toList();
  if (labels.isEmpty) return null;

  final numbers = lines
      .where(
        (line) =>
            line.width > 0 &&
            line.height > 0 &&
            (line.confidence == null || line.confidence! >= 0.75) &&
            RegExp(r'^\d{1,4}$').hasMatch(_plateDigits(line.text)),
      )
      .toList();
  final candidates = <String>{};
  for (var i = 0; i < numbers.length; i++) {
    for (var j = i + 1; j < numbers.length; j++) {
      final a = numbers[i];
      final b = numbers[j];
      final vertical = a.height > a.width * 1.2 && b.height > b.width * 1.2;
      final horizontal = a.width > a.height * 1.2 && b.width > b.height * 1.2;
      if (!vertical && !horizontal) continue;
      if (a.angle != null && b.angle != null) {
        final delta = (a.angle! - b.angle!).abs() % 180;
        if (math.min(delta, 180 - delta) > 12) continue;
      }
      final thickness = vertical
          ? math.max(a.width, b.width)
          : math.max(a.height, b.height);
      final smaller = vertical
          ? math.min(a.width, b.width)
          : math.min(a.height, b.height);
      if (thickness > smaller * 1.8) continue;
      final across = vertical
          ? (a.left + a.width / 2 - b.left - b.width / 2).abs()
          : (a.top + a.height / 2 - b.top - b.height / 2).abs();
      final along = vertical
          ? (a.top + a.height / 2 - b.top - b.height / 2).abs()
          : (a.left + a.width / 2 - b.left - b.width / 2).abs();
      if (across > thickness * 0.8 ||
          along < thickness * 1.5 ||
          along > thickness * 16) {
        continue;
      }

      final left = math.min(a.left, b.left);
      final top = math.min(a.top, b.top);
      final right = math.max(a.left + a.width, b.left + b.width);
      final bottom = math.max(a.top + a.height, b.top + b.height);
      final nearbyLabel = labels.any((label) {
        final dx = math.max(
          0,
          math.max(left - label.left - label.width, label.left - right),
        );
        final dy = math.max(
          0,
          math.max(top - label.top - label.height, label.top - bottom),
        );
        return dx <= thickness * 1.5 && dy <= thickness * 1.5;
      });
      if (!nearbyLabel) continue;
      final first = _plateDigits(a.text);
      final second = _plateDigits(b.text);
      // The vertical strip may be read in either direction.
      final normalized = _normalizeTunisianPlate(first, second).split(' TU ');
      if (_isValidTunisianPlate(normalized[0], normalized[1], vin)) {
        candidates.add('${normalized[0]} TU ${normalized[1]}');
      }
    }
  }
  return candidates.length == 1 ? candidates.single : null;
}

/// Extract VIN from carte grise OCR text
/// VIN is typically 17 characters, alphanumeric, excluding I, O, Q
String? _carteGriseExtractVin(String rawText, List<String> lines) {
  if (kDebugMode) {
    debugPrint('VIN extraction starting...');
  }

  // VIN pattern: 17 characters, excluding I, O, Q
  final vinPattern = RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b');

  // First try: exact 17-character match without spaces
  final vinMatch = vinPattern.firstMatch(rawText.toUpperCase());
  if (vinMatch != null) {
    if (kDebugMode) {
      debugPrint('VIN found (exact match)');
    }
    return vinMatch.group(0);
  }

  // Second try: VIN with spaces, dashes, or slashes
  // Pattern: 9-10 chars + separator + 7-8 chars = 17 total
  final vinWithSeparatorPattern = RegExp(
    r'\b([A-HJ-NPR-Z0-9]{9,10})[\s\-/]+([A-HJ-NPR-Z0-9]{7,8})\b',
    caseSensitive: false,
  );

  for (final match in vinWithSeparatorPattern.allMatches(
    rawText.toUpperCase(),
  )) {
    final part1 = match.group(1) ?? '';
    final part2 = match.group(2) ?? '';
    final combined = part1 + part2;

    // Must be exactly 17 characters when combined
    if (combined.length == 17) {
      if (kDebugMode) {
        debugPrint('VIN found (with separator)');
      }
      return combined;
    }
  }

  // Third try: Look near VIN labels
  final vinLabels = [
    'N SERIE',
    'N° SERIE',
    'NUMERO SERIE',
    'N SERIE DU TYPE',
    'N° SERIE DU TYPE',
    'VIN',
    'CHASSIS',
    'رقم الهيكل',
  ];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalizedLine = _normalizeForSearch(line);

    for (final label in vinLabels.map(_normalizeForSearch)) {
      if (_containsLabel(normalizedLine, label)) {
        // Check same line
        final sameLineValue = _valueAfterLabel(line, normalizedLine, label);
        if (sameLineValue != null) {
          // Try exact match
          final vinMatch = vinPattern.firstMatch(sameLineValue.toUpperCase());
          if (vinMatch != null) {
            if (kDebugMode) {
              debugPrint('VIN found (after label, same line)');
            }
            return vinMatch.group(0);
          }

          // Try with separator
          final separatorMatch = vinWithSeparatorPattern.firstMatch(
            sameLineValue.toUpperCase(),
          );
          if (separatorMatch != null) {
            final part1 = separatorMatch.group(1) ?? '';
            final part2 = separatorMatch.group(2) ?? '';
            final combined = part1 + part2;
            if (combined.length == 17) {
              if (kDebugMode) {
                debugPrint('VIN found (after label, with separator)');
              }
              return combined;
            }
          }
        }

        // Check next lines
        for (var j = i + 1; j < lines.length && j <= i + 2; j++) {
          final nextLine = lines[j];

          // Try exact match
          final vinMatch = vinPattern.firstMatch(nextLine.toUpperCase());
          if (vinMatch != null) {
            if (kDebugMode) {
              debugPrint('VIN found (next line after label)');
            }
            return vinMatch.group(0);
          }

          // Try with separator
          final separatorMatch = vinWithSeparatorPattern.firstMatch(
            nextLine.toUpperCase(),
          );
          if (separatorMatch != null) {
            final part1 = separatorMatch.group(1) ?? '';
            final part2 = separatorMatch.group(2) ?? '';
            final combined = part1 + part2;
            if (combined.length == 17) {
              if (kDebugMode) {
                debugPrint('VIN found (next line, with separator)');
              }
              return combined;
            }
          }
        }
      }
    }
  }

  if (kDebugMode) {
    debugPrint('No VIN found');
  }
  return null;
}

/// Extract plate number from carte grise OCR text
/// Tunisian plates can have various formats
String? _carteGriseExtractPlateNumber(
  String rawText,
  List<String> lines,
  String? vin,
) {
  final plateCandidates = <String>[];

  if (kDebugMode) {
    debugPrint('Plate number extraction starting...');
    debugPrint('VIN present for plate exclusion: ${vin != null}');
  }

  // Try Tunisian plate patterns in single line
  // Common formats: 123 TU 1234, 123 TUNIS 1234, 123 تونس 1234
  final singleLinePlatePatterns = [
    // Standard format with clear marker
    RegExp(
      r'\b(\d{1,4})\s*(TU|TUNIS|TUNISIE|TN)\s*(\d{3,4})\b',
      caseSensitive: false,
    ),
    // With Arabic تونس
    RegExp(r'\b(\d{1,4})\s*تونس\s*(\d{3,4})\b'),
    // With noisy OCR markers (wuii, tuni, tn, etc.)
    RegExp(
      r'\b(\d{1,4})\s*(wuii|tuni|tunis|tunisie|tn|tu)\s*(\d{3,4})\b',
      caseSensitive: false,
    ),
  ];

  for (final pattern in singleLinePlatePatterns) {
    for (final match in pattern.allMatches(rawText)) {
      final firstNum = match.group(1) ?? '';
      final secondNum = match.groupCount >= 3 ? match.group(3) : match.group(2);

      if (firstNum.isNotEmpty && secondNum != null && secondNum.isNotEmpty) {
        if (_isValidTunisianPlate(firstNum, secondNum, vin)) {
          final normalized = _normalizeTunisianPlate(firstNum, secondNum);
          plateCandidates.add(normalized);
          if (kDebugMode) {
            debugPrint('Plate candidate found (single line pattern)');
          }
        } else if (kDebugMode) {
          debugPrint('Rejected plate candidate (validation failed)');
        }
      }
    }
  }

  // Try multi-line Tunisian plate detection
  // Line 1: first number (e.g., "148")
  // Line 2: marker + second number (e.g., "wuii 6968" or "تونس 6968")
  for (var i = 0; i < lines.length - 1; i++) {
    final line1 = lines[i].trim();
    final line2 = lines[i + 1].trim();

    // Check if line1 is a short number (1-4 digits)
    final firstNumMatch = RegExp(r'^(\d{1,4})$').firstMatch(line1);
    if (firstNumMatch == null) continue;

    final firstNum = firstNumMatch.group(1)!;

    // Check if line2 contains marker + second number
    final line2Patterns = [
      // With clear marker
      RegExp(r'^(TU|TUNIS|TUNISIE|TN|تونس)\s*(\d{3,4})$', caseSensitive: false),
      // With noisy marker
      RegExp(
        r'^(wuii|tuni|tunis|tunisie|tn|tu)\s*(\d{3,4})$',
        caseSensitive: false,
      ),
      // Marker and number together (e.g., "wuii6968")
      RegExp(
        r'^(wuii|tuni|tunis|tunisie|tn|tu|تونس)(\d{3,4})$',
        caseSensitive: false,
      ),
      // Just the second number if first line was a plate number
      RegExp(r'^(\d{3,4})$'),
    ];

    for (final pattern in line2Patterns) {
      final match = pattern.firstMatch(line2);
      if (match != null) {
        final secondNum = match.groupCount >= 2 && match.group(2) != null
            ? match.group(2)!
            : match.group(1)!;

        // If secondNum is not a number, skip
        if (!RegExp(r'^\d{3,4}$').hasMatch(secondNum)) continue;

        if (_isValidTunisianPlate(firstNum, secondNum, vin)) {
          final normalized = _normalizeTunisianPlate(firstNum, secondNum);
          plateCandidates.add(normalized);
          if (kDebugMode) {
            debugPrint('Plate candidate found (multi-line pattern)');
          }
        } else if (kDebugMode) {
          debugPrint(
            'Rejected plate candidate (multi-line, validation failed)',
          );
        }
        break;
      }
    }
  }

  // Try to find near labels
  final plateLabels = [
    'IMMATRICULATION',
    'N IMMATRICULATION',
    'N° IMMATRICULATION',
    'NUMERO IMMATRICULATION',
    'PLAQUE',
    'رقم التسجيل',
  ];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalizedLine = _normalizeForSearch(line);

    for (final label in plateLabels.map(_normalizeForSearch)) {
      if (_containsLabel(normalizedLine, label)) {
        // Check same line
        final sameLineValue = _valueAfterLabel(line, normalizedLine, label);
        if (sameLineValue != null) {
          for (final pattern in singleLinePlatePatterns) {
            final match = pattern.firstMatch(sameLineValue);
            if (match != null) {
              final firstNum = match.group(1) ?? '';
              final secondNum = match.groupCount >= 3
                  ? match.group(3)
                  : match.group(2);

              if (firstNum.isNotEmpty &&
                  secondNum != null &&
                  secondNum.isNotEmpty) {
                if (_isValidTunisianPlate(firstNum, secondNum, vin)) {
                  final normalized = _normalizeTunisianPlate(
                    firstNum,
                    secondNum,
                  );
                  plateCandidates.add(normalized);
                  if (kDebugMode) {
                    debugPrint('Plate candidate found (same line after label)');
                  }
                }
              }
            }
          }
        }

        // Check next lines
        for (var j = i + 1; j < lines.length && j <= i + 3; j++) {
          final nextLine = lines[j].trim();

          for (final pattern in singleLinePlatePatterns) {
            final match = pattern.firstMatch(nextLine);
            if (match != null) {
              final firstNum = match.group(1) ?? '';
              final secondNum = match.groupCount >= 3
                  ? match.group(3)
                  : match.group(2);

              if (firstNum.isNotEmpty &&
                  secondNum != null &&
                  secondNum.isNotEmpty) {
                if (_isValidTunisianPlate(firstNum, secondNum, vin)) {
                  final normalized = _normalizeTunisianPlate(
                    firstNum,
                    secondNum,
                  );
                  plateCandidates.add(normalized);
                  if (kDebugMode) {
                    debugPrint('Plate candidate found (next line after label)');
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  if (kDebugMode) {
    debugPrint('Plate candidates found: ${plateCandidates.length}');
  }

  // Return first candidate if found
  if (plateCandidates.isNotEmpty) {
    if (kDebugMode) {
      debugPrint('Plate candidate selected');
    }
    return plateCandidates.first;
  }

  if (kDebugMode) {
    debugPrint('No confident plate number found (leaving empty)');
  }
  return null;
}

/// Validate if the extracted numbers form a valid Tunisian plate
bool _isValidTunisianPlate(String firstNum, String secondNum, String? vin) {
  // First number: 1-4 digits
  if (firstNum.isEmpty || firstNum.length > 4) {
    if (kDebugMode) {
      debugPrint('Rejected plate: first number length invalid');
    }
    return false;
  }

  // Second number: 3-4 digits
  if (secondNum.length < 3 || secondNum.length > 4) {
    if (kDebugMode) {
      debugPrint('Rejected plate: second number length invalid');
    }
    return false;
  }

  // Exclude if it's a VIN fragment
  final combined = firstNum + secondNum;
  if (vin != null) {
    final vinUpper = vin.toUpperCase();
    if (vinUpper.contains(combined) || combined.contains(vinUpper)) {
      if (kDebugMode) {
        debugPrint('Rejected plate: VIN fragment');
      }
      return false;
    }
  }

  // Exclude if it looks like a CIN (8 digits total)
  if (combined.length == 8) {
    if (kDebugMode) {
      debugPrint('Rejected plate: looks like CIN');
    }
    return false;
  }

  // Exclude if first number is too large (likely year or other data)
  final firstNumInt = int.tryParse(firstNum);
  if (firstNumInt != null && firstNumInt > 9999) {
    if (kDebugMode) {
      debugPrint('Rejected plate: first number too large');
    }
    return false;
  }

  // Exclude common date/year patterns
  if (firstNumInt != null && (firstNumInt >= 1900 && firstNumInt <= 2099)) {
    if (kDebugMode) {
      debugPrint('Rejected plate: looks like year');
    }
    return false;
  }

  return true;
}

/// Normalize Tunisian plate to standard format: shorter number + TU + longer number
/// Example: "6968 TU 148" -> "148 TU 6968"
String _normalizeTunisianPlate(String firstNum, String secondNum) {
  // Prefer shorter/smaller number first, longer/larger number second
  // This matches Tunisian plate format: 1-4 digits + TU + 3-4 digits

  // If lengths are different, put shorter one first
  if (firstNum.length < secondNum.length) {
    return '$firstNum TU $secondNum';
  } else if (secondNum.length < firstNum.length) {
    return '$secondNum TU $firstNum';
  }

  // If same length, prefer smaller numeric value first
  final firstInt = int.tryParse(firstNum);
  final secondInt = int.tryParse(secondNum);

  if (firstInt != null && secondInt != null) {
    if (firstInt < secondInt) {
      return '$firstNum TU $secondNum';
    } else if (secondInt < firstInt) {
      return '$secondNum TU $firstNum';
    }
  }

  // If ambiguous, keep original order
  return '$firstNum TU $secondNum';
}

/// Extract brand/manufacturer from carte grise OCR text
String? _carteGriseExtractBrand(List<String> lines, String? vin) {
  final brandLabels = [
    'CONSTRUCTEUR',
    'MARQUE',
    'FABRICANT',
    'MANUFACTURER',
    'MAKE',
    'الصانع',
  ];

  // Common vehicle brands for validation
  final knownBrands = {
    'MERCEDES',
    'MERCEDES-BENZ',
    'MERCEDES BENZ',
    'PEUGEOT',
    'RENAULT',
    'TOYOTA',
    'CITROEN',
    'CITROËN',
    'VOLKSWAGEN',
    'BMW',
    'AUDI',
    'FIAT',
    'HYUNDAI',
    'KIA',
    'NISSAN',
    'FORD',
    'OPEL',
    'SEAT',
    'SKODA',
    'MAZDA',
    'HONDA',
    'MITSUBISHI',
    'SUZUKI',
    'DACIA',
    'CHEVROLET',
    'VOLVO',
    'IVECO',
  };

  final brandCandidates = <String>[];

  if (kDebugMode) {
    debugPrint('Brand extraction - VIN present: ${vin != null}');
  }

  // FIRST: Search for known brands anywhere in the OCR text
  for (final line in lines) {
    final cleaned = line.trim().toUpperCase();
    final normalized = _normalizeForSearch(cleaned);

    // Skip if it's a label or noise
    if (_isCarteGriseLabel(normalized)) {
      if (kDebugMode) {
        debugPrint('Skipping line (label/noise)');
      }
      continue;
    }

    // Check if this line is or contains a known brand
    for (final knownBrand in knownBrands) {
      final normalizedBrand = _normalizeForSearch(knownBrand);
      if (normalized == normalizedBrand ||
          normalized.contains(normalizedBrand)) {
        // Additional validation
        if (_isValidBrandCandidate(cleaned, vin, knownBrands)) {
          brandCandidates.add(cleaned);
          if (kDebugMode) {
            debugPrint('Brand candidate (known brand match)');
          }
          break;
        }
      }
    }
  }

  // If we found known brands, prefer them
  if (brandCandidates.isNotEmpty) {
    if (kDebugMode) {
      debugPrint('Brand candidates found: ${brandCandidates.length}');
      debugPrint('Known brand candidate selected');
    }
    return brandCandidates.first;
  }

  // SECOND: Try label-neighbor extraction with strict validation
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalizedLine = _normalizeForSearch(line);

    for (final label in brandLabels.map(_normalizeForSearch)) {
      if (_containsLabel(normalizedLine, label) &&
          !normalizedLine.contains('TYPE')) {
        // Check same line
        final sameLineValue = _valueAfterLabel(line, normalizedLine, label);
        if (sameLineValue != null &&
            _isValidBrandCandidate(sameLineValue, vin, knownBrands)) {
          brandCandidates.add(sameLineValue.trim().toUpperCase());
          if (kDebugMode) {
            debugPrint('Brand candidate found (same line after label)');
          }
        }

        // Check next lines with strict validation
        for (var j = i + 1; j < lines.length && j <= i + 2; j++) {
          final nextLine = lines[j].trim();
          final normalizedNext = _normalizeForSearch(nextLine);

          // Skip if it's a label or noise
          if (_isCarteGriseLabel(normalizedNext)) {
            if (kDebugMode) {
              debugPrint('Rejected brand candidate (label/noise)');
            }
            continue;
          }

          if (_isValidBrandCandidate(nextLine, vin, knownBrands)) {
            brandCandidates.add(nextLine.toUpperCase());
            if (kDebugMode) {
              debugPrint('Brand candidate found (next line after label)');
            }
          }
        }
      }
    }
  }

  if (kDebugMode) {
    debugPrint('Brand candidates found: ${brandCandidates.length}');
  }

  // Return first valid candidate
  if (brandCandidates.isNotEmpty) {
    if (kDebugMode) {
      debugPrint('Brand candidate selected');
    }
    return brandCandidates.first;
  }

  if (kDebugMode) {
    debugPrint('No valid brand found');
  }
  return null;
}

/// Titulaire must be on its label line or the immediately following row.
String? _carteGriseExtractOwnerName(List<String> lines) {
  final ownerLabel = RegExp(
    r'^(?:NOM (?:ET )?PRENOM|TITULAIRE|PROPRIETAIRE|OWNER|الاسم واللقب)(?=$|[^A-Z0-9])',
  );
  final nameCharacters = RegExp(
    r"^[\p{L}\p{M}][\p{L}\p{M} ’'\-]*$",
    unicode: true,
  );
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalized = _normalizeForSearch(line);
    final label = ownerLabel.firstMatch(normalized);
    if (label == null) continue;
    final inline = _valueAfterLabel(line, normalized, label.group(0)!);
    final value = inline ?? (i + 1 < lines.length ? lines[i + 1] : '');
    if (nameCharacters.hasMatch(value) &&
        _isLikelyName(value) &&
        !_isCarteGriseLabel(_normalizeForSearch(value))) {
      return value;
    }
  }
  return null;
}

/// Extract owner CIN from carte grise OCR text
String? _carteGriseExtractOwnerCin(List<String> lines) {
  final cinLabels = [
    'CIN',
    'N CIN',
    'N° CIN',
    'NUMERO CIN',
    'CARTE IDENTITE',
    'بطاقة التعريف',
  ];

  // CIN pattern: 8 digits
  final cinPattern = RegExp(r'\b\d{8}\b');

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalizedLine = _normalizeForSearch(line);

    for (final label in cinLabels.map(_normalizeForSearch)) {
      if (_containsLabel(normalizedLine, label)) {
        // Check same line
        final sameLineValue = _valueAfterLabel(line, normalizedLine, label);
        if (sameLineValue != null) {
          final cinMatch = cinPattern.firstMatch(sameLineValue);
          if (cinMatch != null) return cinMatch.group(0);
        }

        // Check next lines
        for (var j = i + 1; j < lines.length && j <= i + 2; j++) {
          final nextLine = lines[j];
          final cinMatch = cinPattern.firstMatch(nextLine);
          if (cinMatch != null) return cinMatch.group(0);
        }
      }
    }
  }

  return null;
}

/// Extract vehicle type from carte grise OCR text
String? _carteGriseExtractVehicleType(List<String> lines) {
  final typeLabels = ['GENRE', 'TYPE VEHICULE', 'VEHICLE TYPE', 'CATEGORY'];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalizedLine = _normalizeForSearch(line);

    for (final label in typeLabels.map(_normalizeForSearch)) {
      if (_containsLabel(normalizedLine, label)) {
        // Check same line
        final sameLineValue = _valueAfterLabel(line, normalizedLine, label);
        if (sameLineValue != null && sameLineValue.trim().length >= 2) {
          return sameLineValue.trim();
        }

        // Check next lines
        for (var j = i + 1; j < lines.length && j <= i + 2; j++) {
          final nextLine = lines[j].trim();
          if (nextLine.length >= 2 && nextLine.length <= 30) {
            return nextLine;
          }
        }
      }
    }
  }

  return null;
}

/// Extract first registration date from carte grise OCR text
String? _carteGriseExtractRegistrationDate(List<String> lines) {
  final dateLabels = [
    'DATE PREMIERE MISE EN CIRCULATION',
    'PREMIERE MISE EN CIRCULATION',
    'MISE EN CIRCULATION',
    'DATE IMMATRICULATION',
    'FIRST REGISTRATION',
    'تاريخ أول إذن بالجولان',
  ];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalizedLine = _normalizeForSearch(line);

    for (final label in dateLabels.map(_normalizeForSearch)) {
      if (_containsLabel(normalizedLine, label)) {
        // Check same line
        final sameLineValue = _valueAfterLabel(line, normalizedLine, label);
        if (sameLineValue != null) {
          final dates = _extractDates(sameLineValue);
          if (dates.isNotEmpty) return dates.first;
        }

        // Check next lines
        for (var j = i + 1; j < lines.length && j <= i + 2; j++) {
          final nextLine = lines[j];
          final dates = _extractDates(nextLine);
          if (dates.isNotEmpty) return dates.first;
        }
      }
    }
  }

  return null;
}

final _carteGriseAdministrativeLabel = RegExp(
  r"^(?:(?:N(?:O|UMERO)?[°.]?\s+)?(?:C[. ]?I[. ]?N|C[. ]?N|M[. ]?F|MATRICULE FISCAL|CARTE D['’ ]?IDENTITE)|TITULAIRE|NOM (?:ET )?PRENOM|PROPRIETAIRE|DATE|IMMATRICULATION|VIN|CHASSIS|SERIE|PUISSANCE|CYLINDREE|ENERGIE|CARBURANT|POIDS)(?:$|[^A-Z0-9])",
);

/// Check if a value is a carte grise label or noise
bool _isCarteGriseLabel(String normalizedValue) {
  final labels = {
    'GENRE',
    'ACTIVITE',
    'ACTIVITÉ',
    'ACTIVITE AL',
    'ACTIVITÉ AL',
    'ADRESSE',
    'DPMC',
    'NOM ET PRENOM',
    'NOM ET PRÉNOM',
    'NOM PRENOM',
    'TYPE',
    'TYPE COMMERCIAL',
    'TYPE CONSTRUCTEUR',
    'CONSTRUCTEUR',
    'HA CONSTRUCTEUR',
    'COMMERCIAL',
    'CERTIFICAT',
    'IMMATRICULATION',
    'CIN',
    'CN',
    'MF',
    'MARQUE',
    'FABRICANT',
    'PROPRIETAIRE',
    'PROPRIÉTAIRE',
    'OWNER',
    'DATE',
    'NUMERO',
    'NUMBER',
    'SERIE',
    'CHASSIS',
    'VIN',
    'MODELE',
    'MODÈLE',
    'MODEL',
  };

  if (_manufacturerTypeLabel.hasMatch(normalizedValue) ||
      _commercialModelLabel.hasMatch(normalizedValue) ||
      _carteGriseAdministrativeLabel.hasMatch(normalizedValue) ||
      labels.contains(normalizedValue)) {
    return true;
  }

  // Check if it contains problematic keywords
  final problematicKeywords = [
    'ACTIVITE',
    'ACTIVITÉ',
    'GENRE',
    'ADRESSE',
    'DPMC',
    'CONSTRUCTEUR',
    'COMMERCIAL',
  ];

  for (final keyword in problematicKeywords) {
    if (normalizedValue.contains(keyword)) {
      return true;
    }
  }

  // Reject CIN-like values (8 digits)
  if (RegExp(r'^\d{8}$').hasMatch(normalizedValue)) {
    return true;
  }

  // Reject date-like values
  if (RegExp(
    r'\d{2,4}[/\-\.]\d{1,2}[/\-\.]\d{1,4}',
  ).hasMatch(normalizedValue)) {
    return true;
  }

  return false;
}

/// Check if a value is a valid brand candidate (excludes labels and VIN fragments)
bool _isValidBrandCandidate(
  String value,
  String? vin,
  Set<String> knownBrands,
) {
  final cleaned = value.trim();
  final normalized = _normalizeForSearch(cleaned);

  // Length check
  if (cleaned.length < 2 || cleaned.length > 30) return false;

  // Must start with a letter
  if (!RegExp(r'^[A-Za-z]').hasMatch(cleaned)) return false;

  // Exclude if it's a VIN or VIN fragment (10+ chars matching VIN)
  if (vin != null && cleaned.length >= 10) {
    final cleanedUpper = cleaned.toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '',
    );
    final vinUpper = vin.toUpperCase();
    if (vinUpper.contains(cleanedUpper) || cleanedUpper.contains(vinUpper)) {
      if (kDebugMode) {
        debugPrint('Rejected brand candidate (VIN fragment)');
      }
      return false;
    }
  }

  // Exclude carte grise labels
  if (_isCarteGriseLabel(normalized)) {
    if (kDebugMode) {
      debugPrint('Rejected brand candidate (label)');
    }
    return false;
  }

  // Exclude if it's a document keyword
  if (_isDocumentKeyword(normalized)) {
    if (kDebugMode) {
      debugPrint('Rejected brand candidate (document keyword)');
    }
    return false;
  }

  // Avoid long numbers
  if (RegExp(r'[0-9]{5,}').hasMatch(cleaned)) {
    if (kDebugMode) {
      debugPrint('Rejected brand candidate (long numbers)');
    }
    return false;
  }

  return true;
}

/// Check if a value is a valid model candidate (excludes labels, VIN fragments, and brands)
bool _isValidModelCandidate(
  String value,
  String? vin,
  Set<String> knownBrands,
) {
  final cleaned = value.trim();
  final normalized = _normalizeForSearch(cleaned);

  // Length check
  if (cleaned.isEmpty || cleaned.length > 50) return false;

  // Must contain alphanumeric
  if (!RegExp(r'[A-Za-z0-9]').hasMatch(cleaned)) return false;

  // Exclude if it's a VIN or VIN fragment (10+ chars matching VIN)
  if (vin != null && cleaned.length >= 10) {
    final cleanedUpper = cleaned.toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '',
    );
    final vinUpper = vin.toUpperCase();
    if (vinUpper.contains(cleanedUpper) || cleanedUpper.contains(vinUpper)) {
      if (kDebugMode) {
        debugPrint('Rejected model candidate (VIN fragment)');
      }
      return false;
    }
  }

  // Exclude if it's exactly the VIN
  if (vin != null && cleaned.toUpperCase() == vin.toUpperCase()) {
    if (kDebugMode) {
      debugPrint('Rejected model candidate (exact VIN)');
    }
    return false;
  }

  // Exclude if it's a known brand
  for (final knownBrand in knownBrands) {
    final normalizedBrand = _normalizeForSearch(knownBrand);
    if (normalized == normalizedBrand ||
        normalized.contains(normalizedBrand) ||
        normalizedBrand.contains(normalized)) {
      if (kDebugMode) {
        debugPrint('Rejected model candidate (known brand)');
      }
      return false;
    }
  }

  // Exclude carte grise labels
  if (_isCarteGriseLabel(normalized)) {
    if (kDebugMode) {
      debugPrint('Rejected model candidate (label)');
    }
    return false;
  }

  // Exclude if it's a document keyword
  if (_isDocumentKeyword(normalized)) {
    if (kDebugMode) {
      debugPrint('Rejected model candidate (document keyword)');
    }
    return false;
  }

  return true;
}

// ============================================================================
// Insurance Document Parsing Helper Functions
// ============================================================================

/// Extract policy type/usage from insurance document OCR text
String? _insuranceExtractPolicyType(List<String> lines) {
  final policyTypeCandidates = <String>[];

  // Known policy/usage types (ordered by specificity - longer first)
  final knownPolicyTypes = [
    'AFFAIRES ET PROMENADES',
    'TOUS DEPLACEMENTS',
    'USAGE PROFESSIONNEL',
    'USAGE PRIVE',
    'PROMENADES',
    'COMMERCIAL',
    'PERSONNEL',
    'AFFAIRES',
  ];

  // Labels that should not be confused with policy types
  final excludedLabels = {
    'USAGE',
    'TYPE',
    'CATEGORIE',
    'CLASSE',
    'CACHET',
    'SIGNATURE',
    'SIG',
  };

  // FIRST: Search for known policy types anywhere in the OCR text
  for (final line in lines) {
    final cleaned = line.trim().toUpperCase();
    final normalized = _normalizeForSearch(cleaned);

    // Skip if it's a label or noise
    if (_isInsuranceLabel(normalized) || excludedLabels.contains(normalized)) {
      continue;
    }

    // Check if this line is or contains a known policy type
    for (final knownType in knownPolicyTypes) {
      final normalizedType = _normalizeForSearch(knownType);

      // Exact match
      if (normalized == normalizedType) {
        policyTypeCandidates.add(cleaned);
        break;
      }
      // Line contains policy type
      else if (normalized.contains(normalizedType)) {
        policyTypeCandidates.add(cleaned);
        break;
      }
      // Policy type contains line (for shorter types)
      else if (normalizedType.length > 5 &&
          normalizedType.contains(normalized) &&
          normalized.length >= 5) {
        policyTypeCandidates.add(cleaned);
        break;
      }
    }
  }

  // If we found known policy types, prefer the longest/most specific one
  if (policyTypeCandidates.isNotEmpty) {
    // Sort by length (longer = more specific)
    policyTypeCandidates.sort((a, b) => b.length.compareTo(a.length));

    return policyTypeCandidates.first;
  }

  // SECOND: Try label-neighbor extraction
  final policyTypeLabels = ['USAGE', 'TYPE', 'CATEGORIE', 'الاستعمال'];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final normalizedLine = _normalizeForSearch(line);

    for (final label in policyTypeLabels.map(_normalizeForSearch)) {
      if (_containsLabel(normalizedLine, label)) {
        // Check same line
        final sameLineValue = _valueAfterLabel(line, normalizedLine, label);
        if (sameLineValue != null &&
            sameLineValue.trim().length >= 3 &&
            !_isInsuranceLabel(_normalizeForSearch(sameLineValue)) &&
            !excludedLabels.contains(
              _normalizeForSearch(sameLineValue.trim()),
            )) {
          policyTypeCandidates.add(sameLineValue.trim().toUpperCase());
        }

        // Check next lines
        for (var j = i + 1; j < lines.length && j <= i + 2; j++) {
          final nextLine = lines[j].trim();
          final normalizedNext = _normalizeForSearch(nextLine);

          if (_isInsuranceLabel(normalizedNext) ||
              excludedLabels.contains(normalizedNext)) {
            continue;
          }

          if (nextLine.length >= 3 && nextLine.length <= 50) {
            policyTypeCandidates.add(nextLine.toUpperCase());
          }
        }
      }
    }
  }

  if (policyTypeCandidates.isNotEmpty) {
    return policyTypeCandidates.first;
  }

  return null;
}

/// Check if a value is an insurance document label or noise
bool _isInsuranceLabel(String normalizedValue) {
  final labels = {
    'ATTESTATION',
    'ATTESTATION D ASSURANCE',
    'ATTESTATION ASSURANCE',
    'ASSURANCE',
    'ENTREPRISE',
    'ENTREPRISE D ASSURANCE',
    'COMPAGNIE',
    'CONTRAT',
    'POLICE',
    'VALIDITE',
    'PERIODE',
    'USAGE',
    'CATEGORIE',
    'CLASSE',
    'INTERMEDIAIRE',
    'IDENTIFICATION',
    'IDENTIFICATION DU VEHICULE',
    'VEHICULE',
    'MARQUE',
    'TYPE',
    'MODELE',
    'N SERIE',
    'NUMERO SERIE',
    'CHASSIS',
    'IMMATRICULATION',
    'PUISSANCE',
    'PUISSANCE FISCALE',
    'CYLINDREE',
    'CACHET',
    'SIGNATURE',
    'ASSURE',
    'PARTICIPANT',
    'SOCIETAIRE',
    'NOM ET PRENOM',
    'RAISON SOCIALE',
    'DU',
    'AU',
    'DE',
    'A',
  };

  return labels.contains(normalizedValue);
}

// Shared OCR text helpers.

final RegExp _datePattern = RegExp(
  r'\b(?:\d{1,2}\s*[./-]\s*\d{1,2}\s*[./-]\s*\d{2,4}|\d{4}\s*[./-]\s*\d{1,2}\s*[./-]\s*\d{1,2})\b',
);
String _normalizeForSearch(String value) {
  return value
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(
        RegExp('[\u00e0\u00e1\u00e2\u00e3\u00e4\u00e5]', caseSensitive: false),
        'A',
      )
      .replaceAll(RegExp('[\u00e7]', caseSensitive: false), 'C')
      .replaceAll(
        RegExp('[\u00e8\u00e9\u00ea\u00eb]', caseSensitive: false),
        'E',
      )
      .replaceAll(
        RegExp('[\u00ec\u00ed\u00ee\u00ef]', caseSensitive: false),
        'I',
      )
      .replaceAll(RegExp('[\u00f1]', caseSensitive: false), 'N')
      .replaceAll(
        RegExp('[\u00f2\u00f3\u00f4\u00f5\u00f6]', caseSensitive: false),
        'O',
      )
      .replaceAll(
        RegExp('[\u00f9\u00fa\u00fb\u00fc]', caseSensitive: false),
        'U',
      )
      .replaceAll(RegExp('[\u00fd\u00ff]', caseSensitive: false), 'Y')
      .toUpperCase();
}

bool _containsLabel(String normalizedLine, String label) {
  return RegExp(
    '(^|[^A-Z0-9])${RegExp.escape(label)}([^A-Z0-9]|\$)',
  ).hasMatch(normalizedLine);
}

String? _valueAfterLabel(
  String originalLine,
  String normalizedLine,
  String normalizedLabel,
) {
  final labelIndex = normalizedLine.indexOf(normalizedLabel);
  if (labelIndex == -1) return null;

  final valueStart = labelIndex + normalizedLabel.length;
  if (valueStart >= originalLine.length) return null;

  final value = originalLine
      .substring(valueStart)
      .replaceFirst(RegExp(r'^[\s:\-#/().]+'), '');

  return value.trim().isEmpty ? null : value.trim();
}

List<String> _extractDates(String text) {
  final matches = _datePattern.allMatches(text);
  return matches
      .map((match) => _normalizeDate(match.group(0)))
      .whereType<String>()
      .toSet()
      .toList();
}

String? _normalizeDate(String? value) {
  if (value == null) return null;
  return value
      .trim()
      .replaceAllMapped(RegExp(r'\s*([./-])\s*'), (match) => match.group(1)!)
      .replaceAll(RegExp(r'\s+'), ' ');
}

bool _isLikelyName(String value) {
  final cleaned = _cleanValue(value);
  final normalized = _normalizeForSearch(cleaned);
  if (cleaned.length < 2) return false;
  if (RegExp(r'\d').hasMatch(cleaned)) return false;
  if (RegExp(r'[./\\]').hasMatch(cleaned)) return false;
  if (cleaned.split(RegExp(r'\s+')).length > 5) return false;
  return !_isDocumentKeyword(normalized);
}

bool _isDocumentKeyword(String normalizedValue) {
  const keywords = [
    'PERMIS',
    'CONDUIRE',
    'DRIVING',
    'LICENSE',
    'LICENCE',
    'REPUBLIQUE',
    'REPUBLIC',
    'TUNISIENNE',
    'MINISTERE',
    'MINISTRY',
    'TRANSPORT',
    'AGENCE',
    'AGENCY',
    'AUTORITE',
    'AUTHORITY',
    'SIGNATURE',
    'ROYAUME',
    'KINGDOM',
    'MAROC',
    'MOROCCO',
    'FRANCE',
    'ALGERIE',
    'TUNISIE',
    'CARTE',
    'DATE',
    'BIRTH',
    'NAISSANCE',
    'VALIDITE',
    'EXPIRATION',
    'CATEGORIES',
    'CATEGORIE',
    '\u062c\u0645\u0647\u0648\u0631\u064a\u0629',
    '\u062a\u0648\u0646\u0633\u064a\u0629',
    '\u062a\u0648\u0646\u0633',
    '\u0631\u062e\u0635\u0629',
    '\u0633\u064a\u0627\u0642\u0629',
    '\u0627\u0644\u0635\u0646\u0641',
    '\u0648\u0632\u0627\u0631\u0629',
  ];

  return keywords.any(normalizedValue.contains);
}

String _cleanValue(String value) {
  return value
      .replaceFirst(RegExp(r'^[\s:\-#/().]+'), '')
      .replaceFirst(RegExp(r'[\s:\-#/().]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
