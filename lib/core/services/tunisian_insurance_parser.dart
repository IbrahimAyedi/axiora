import 'dart:math' as math;
import '../models/ocr_result.dart';
import 'insurance_vehicle_comparison.dart';

const _numberLabel = r"(?:numero|№|n\s*(?:[°º⁰o0'’]\.?|\.)?)";
const _vehicleFields = {'vin', 'make', 'type', 'plate'};

// Anchored labels only: an insurer watermark or a stamp is not a field value.
final _labels = <String, RegExp>{
  'contract': _label(
    r'(?:contrat|police)(?:\s*(?:n[°ºo.]?|numero))?|عدد\s*العقد',
  ),
  'attestation': _label(r'(?:attestation\s*(?:n[°ºo.]?|numero)|عدد\s*الشهادة)'),
  'company': _label(
    r"entreprise\s*d['’ ]?assurance|compagnie(?:\s*d['’ ]?assurance)?|مؤسسة\s*التأمين",
  ),
  'name': _label(
    r'nom\s*(?:et\s*)?prenom(?:\s*/\s*raison\s*sociale)?|raison\s*sociale|(?:الاسم|اسم)\s*و\s*(?:اللقب|لقب)(?:\s*/\s*الاسم\s*الاجتماعي)?',
  ),
  'holder': _label(r'assure|participant|societaire|المؤمن\s*له|المشترك'),
  'address': _label(
    r"adresse(?:\s+(?:(?:postale\s+)?(?:de\s+l['’ ]\s*assure|du\s+souscripteur|du\s+proprietaire)|postale|personnelle))?|عنوان\s+المؤمن\s+له|العنوان",
  ),
  'vin': _label(
    r'(?:immatriculation\s+ou\s+)?(?:v\.?\s*i\.?\s*n\.?|'
    '$_numberLabel'
    r'\s*(?:d[eu]\s+)?(?:chassis|serie(?:\s+du\s+(?:type|vehicule))?(?!\s+(?:d[eu]|de\s+l)[\s\x27’]))|'
    r'chassis|(?:رقم|عدد)\s+(?:الهيكل|الشاسيه|الشاسي)|العدد\s+الرتبي)',
  ),
  'make': _label(r'marque|الصانع'),
  'type': _label(r'type(?:\s+constructeur)?|النوع'),
  'plate': _label(
    '(?:$_numberLabel\\s*(?:d[eu]\\s+|d[\'’]\\s*)?)?(?:immatriculation|imm\\.?)',
  ),
  'from': _label(r'(?:validite\s*)?(?:du|من)|سريان\s*المفعول\s*من'),
  'to': _label(r'au|الى|إلى'),
  'validity': _label(r'validite|الصلوحية'),
};
RegExp _label(String s) =>
    RegExp('^[:： ]*(?:$s)(?=[:：\\s/|]|\$)', caseSensitive: false);
String _normalize(String s) =>
    String.fromCharCodes(
          s.runes.map((c) {
            if (c >= 0x660 && c <= 0x669) return c - 0x660 + 48;
            if (c >= 0x6f0 && c <= 0x6f9) return c - 0x6f0 + 48;
            return c;
          }),
        )
        .toLowerCase()
        .replaceAll(RegExp('[éèêë]'), 'e')
        .replaceAll(RegExp('[àâ]'), 'a')
        .replaceAll('ô', 'o')
        .trim();
bool _noise(String s) => RegExp(
  r'cachet|signature|duplicata|copie|watermark|timbre|agence|attestation d|federation.*societ|شهادة',
).hasMatch(_normalize(s));
bool _isLabel(String s) => _labels.values.any((r) => r.hasMatch(_normalize(s)));

final _ctamaWithPrefix = RegExp(r'^sp[\s:|.-]+ctama$', caseSensitive: false);
final _vehicleHeading = _label(r'identification\s+(?:du\s+)?vehicule');
final _postalDigits = RegExp(r'(?<!\d)\d{4}(?!\d)');
final _addressMarker = RegExp(
  r'\b(?:rue|avenue|av|route|rte|cite|lotissement|residence|boulevard|bd|impasse|immeuble|imm|batiment|bat|appartement|appt|zone|km|bp|lot)\b|'
  r'\b(?:r|b\s*\.?\s*p)\.(?=\s|$)|شارع|نهج|حي|طريق',
);
final _otherVehicleLabel = RegExp(
  r'^(?:immatriculation|marque|type|cylindree|puissance\s*fiscale|usage|remorque|moteur)\b',
);

/// Contains only geometry, field types and fixed reason codes. Never OCR text.
typedef InsuranceOcrTrace = void Function(Map<String, Object?> event);

class _Line {
  _Line(
    this.id,
    this.text,
    this.x,
    this.y,
    this.w,
    this.h,
    this.vertical, [
    this.confidence,
    this.blockIndex,
  ]);
  final String id, text;
  final double x, y, w, h;
  final bool vertical;
  final double? confidence;
  final int? blockIndex;
  double get left => x - w / 2;
  double get right => x + w / 2;
}

/// Conservative label/cell association. Unpositioned input only permits inline
/// values: reading order alone is not evidence of membership in a table cell.
Map<String, String?> parseTunisianInsuranceFields(
  OcrTextResult input, {
  InsuranceOcrTrace? trace,
}) {
  final positioned = input.positionedLines.isNotEmpty;
  final angles =
      input.positionedLines
          .map((l) => l.angle)
          .whereType<double>()
          .where((a) => a.isFinite && a.abs() <= 180)
          .toList()
        ..sort();
  final angle =
      (angles.isEmpty ? 0 : angles[angles.length ~/ 2]) * math.pi / 180;
  final lines = <_Line>[];
  for (
    var i = 0;
    i < (positioned ? input.positionedLines.length : input.lines.length);
    i++
  ) {
    if (!positioned) {
      lines.add(
        _Line('z$i', input.lines[i].trim(), 0, i.toDouble(), 1, 1, false),
      );
      continue;
    }
    final l = input.positionedLines[i];
    final x = l.left + l.width / 2, y = l.top + l.height / 2;
    lines.add(
      _Line(
        'z$i',
        l.text.trim(),
        x * math.cos(angle) + y * math.sin(angle),
        y * math.cos(angle) - x * math.sin(angle),
        math.cos(angle).abs() < .5 ? l.height : l.width,
        math.cos(angle).abs() < .5 ? l.width : l.height,
        l.angle != null
            ? math.sin(l.angle! * math.pi / 180 - angle).abs() > .7
            : l.height > l.width * 2,
        l.confidence,
        l.blockIndex,
      ),
    );
  }
  final minX = lines.isEmpty ? 0.0 : lines.map((l) => l.left).reduce(math.min);
  final minY = lines.isEmpty
      ? 0.0
      : lines.map((l) => l.y - l.h / 2).reduce(math.min);
  final width = lines.isEmpty
      ? 1.0
      : math.max(1.0, lines.map((l) => l.right).reduce(math.max) - minX);
  final height = lines.isEmpty
      ? 1.0
      : math.max(1.0, lines.map((l) => l.y + l.h / 2).reduce(math.max) - minY);
  void report(String field, _Line? zone, String reason) => trace?.call({
    'field': field,
    'zone': zone?.id,
    'reason': reason,
    if (zone?.blockIndex != null) 'block': zone!.blockIndex,
    if (zone != null && field == 'recognition')
      'shape': {
        'letters': RegExp(
          r'[a-zA-ZÀ-ÿ\u0621-\u064a]',
        ).allMatches(zone.text).length,
        'digits': RegExp(r'\d').allMatches(_normalize(zone.text)).length,
        'contractStem': _normalize(zone.text).contains('contr'),
        'nameStem': _normalize(zone.text).contains('nom'),
        'addressStem': _normalize(zone.text).contains('adress'),
        'serialStem': RegExp(
          r'serie|chassis|\bvin\b',
        ).hasMatch(_normalize(zone.text)),
        'vinShape': normalizeInsuranceVin(zone.text) != null,
        'postalShape': _postalDigits.hasMatch(_normalize(zone.text)),
        'datePattern': RegExp(
          r'\d{1,2}[/.-]\d{1,2}[/.-]\d{4}',
        ).hasMatch(zone.text),
      },
    'coordinates': positioned && zone != null
        ? [
            ((zone.left - minX) / width).clamp(0, 1),
            ((zone.y - zone.h / 2 - minY) / height).clamp(0, 1),
            (zone.w / width).clamp(0, 1),
            (zone.h / height).clamp(0, 1),
          ]
        : null,
  });
  bool repeated(_Line l) =>
      lines.where((v) => _normalize(v.text) == _normalize(l.text)).length >= 3;
  String? rejection(_Line l) => l.vertical
      ? 'vertical_zone'
      : _noise(l.text)
      ? 'stamp_or_noise'
      : repeated(l)
      ? 'repeated_text'
      : null;
  for (final l in lines) {
    report(
      'recognition',
      l,
      rejection(l) ??
          (_isLabel(l.text) ? 'label_recognized' : 'text_recognized'),
    );
  }
  // Join only touching fragments in a row, never across a table-sized gap.
  final tokenLines = <_Line>[];
  for (var i = 0; i < input.positionedElements.length; i++) {
    final l = input.positionedElements[i];
    final x = l.left + l.width / 2, y = l.top + l.height / 2;
    tokenLines.add(
      _Line(
        'e$i',
        l.text.trim(),
        x * math.cos(angle) + y * math.sin(angle),
        y * math.cos(angle) - x * math.sin(angle),
        l.width,
        l.height,
        l.angle != null &&
            math.sin(l.angle! * math.pi / 180 - angle).abs() > .7,
        l.confidence,
        l.blockIndex,
      ),
    );
  }
  for (final l in tokenLines.where(
    (l) =>
        _isLabel(l.text) ||
        RegExp(
          r'contr|adress|prenom|serie|chassis',
        ).hasMatch(_normalize(l.text)),
  )) {
    report(
      'recognition',
      l,
      _isLabel(l.text) ? 'element_label' : 'element_label_fragment',
    );
  }
  final tokenSymbols = <String, List<_Line>>{};
  for (var i = 0; i < input.positionedElements.length; i++) {
    tokenSymbols['e$i'] = [
      for (var j = 0; j < input.positionedElements[i].symbols.length; j++)
        (() {
          final v = input.positionedElements[i].symbols[j];
          final x = v.left + v.width / 2, y = v.top + v.height / 2;
          return _Line(
            's${i}_$j',
            v.text,
            x * math.cos(angle) + y * math.sin(angle),
            y * math.cos(angle) - x * math.sin(angle),
            v.width,
            v.height,
            false,
            v.confidence,
          );
        })(),
    ];
  }
  final addressGroups = <_Line>[];
  for (final seed in tokenLines.where(
    (l) => _postalDigits.hasMatch(_normalize(l.text)),
  )) {
    final group = <_Line>[seed];
    for (final direction in [-1, 1]) {
      var edge = seed;
      for (var n = 0; n < 12; n++) {
        final candidates =
            tokenLines
                .where(
                  (l) =>
                      !group.contains(l) &&
                      !l.vertical &&
                      !_isLabel(l.text) &&
                      !_noise(l.text) &&
                      l.h >= seed.h * .8 &&
                      l.h <= seed.h * 1.25 &&
                      (l.y - seed.y).abs() < math.min(l.h, seed.h) * .5 &&
                      (direction == 1
                          ? l.left >= edge.right - 2 &&
                                l.left - edge.right < seed.h * 1.5
                          : l.right <= edge.left + 2 &&
                                edge.left - l.right < seed.h * 1.5),
                )
                .toList()
              ..sort(
                (a, b) => direction == 1
                    ? a.left.compareTo(b.left)
                    : b.right.compareTo(a.right),
              );
        if (candidates.isEmpty) break;
        edge = candidates.first;
        group.add(edge);
      }
    }
    group.sort((a, b) => a.left.compareTo(b.left));
    addressGroups.add(
      _Line(
        group.map((l) => l.id).join('+'),
        group.map((l) => l.text).join(' '),
        (group.first.left + group.last.right) / 2,
        seed.y,
        group.last.right - group.first.left,
        seed.h,
        false,
      ),
    );
  }
  final anchors = [...lines, ...tokenLines.where((l) => _isLabel(l.text))];
  final labelPieces = tokenLines.isEmpty ? lines : tokenLines;
  if (positioned) {
    for (final first in labelPieces) {
      var joined = first;
      for (var n = 0; n < 7; n++) {
        final next =
            labelPieces
                .where(
                  (l) =>
                      l.left >= joined.right - 1 &&
                      l.id != first.id &&
                      (l.y - joined.y).abs() < math.min(l.h, joined.h) * .5 &&
                      l.left - joined.right < math.max(l.h, joined.h) * 1.8 &&
                      !l.vertical,
                )
                .toList()
              ..sort((a, b) => a.left.compareTo(b.left));
        if (next.isEmpty) break;
        final l = next.first;
        joined = _Line(
          '${joined.id}+${l.id}',
          '${joined.text} ${l.text}',
          (first.left + l.right) / 2,
          first.y,
          l.right - first.left,
          math.max(first.h, l.h),
          first.vertical,
        );
        // Reconstruct fragmented labels, not arbitrary unrelated text.
        if (_labels.values.any((pattern) {
          final match = pattern.firstMatch(_normalize(joined.text));
          return match != null &&
              joined.text
                  .substring(match.end)
                  .replaceAll(RegExp(r'[\s:°º/|.-]'), '')
                  .isEmpty;
        })) {
          anchors.add(joined);
        }
      }
    }
  }
  final vehicleHeading = lines
      .where((l) => !l.vertical && _vehicleHeading.hasMatch(_normalize(l.text)))
      .firstOrNull;
  final holderHeading = lines
      .where(
        (l) =>
            !l.vertical &&
            _labels['holder']!.hasMatch(_normalize(l.text)) &&
            (vehicleHeading == null ||
                l.left < vehicleHeading.left - width * .12),
      )
      .firstOrNull;
  final vehicleAnchors = <String, List<_Line>>{
    for (final field in _vehicleFields)
      field: anchors
          .where(
            (a) =>
                !a.vertical &&
                _labels[field]!.hasMatch(_normalize(a.text)) &&
                (vehicleHeading != null
                    ? a.y > vehicleHeading.y &&
                          a.left >= vehicleHeading.left - width * .20
                    : holderHeading != null &&
                          a.y > holderHeading.y &&
                          a.left > holderHeading.left + width * .30),
          )
          .toList(),
  };
  final vehicleColumn =
      vehicleHeading != null ||
          vehicleAnchors.values.where((anchors) => anchors.isNotEmpty).length >=
              2
      ? [
          if (vehicleHeading != null) vehicleHeading.left,
          for (final candidates in vehicleAnchors.values)
            for (final anchor in candidates) anchor.left,
        ].reduce(math.min)
      : null;

  String clean(String s) =>
      s.replaceFirst(RegExp(r'^[\s:：°º/|.–-]+'), '').trim();
  String? date(String s) {
    final m = RegExp(
      r'^(\d{1,2})\s*[/.-]\s*(\d{1,2})\s*[/.-]\s*(\d{4})$',
    ).firstMatch(_normalize(s));
    if (m == null) return null;
    final d = int.parse(m[1]!), mo = int.parse(m[2]!), y = int.parse(m[3]!);
    final dt = DateTime(y, mo, d);
    if (y < 2000 || y > 2100 || dt.day != d || dt.month != mo) return null;
    return '${m[1]!.padLeft(2, '0')}/${m[2]!.padLeft(2, '0')}/${m[3]}';
  }

  final letters = RegExp(r'[a-zA-ZÀ-ÿ\u0621-\u064a]');
  String? fieldValue(String f, String s) {
    if (f == 'vin') return normalizeInsuranceVin(s);
    if (f == 'from' || f == 'to') return date(s);
    return f == 'company' && _ctamaWithPrefix.hasMatch(s) ? 'CTAMA' : s;
  }

  bool accept(String f, String s) {
    if (s.isEmpty || _noise(s) || _isLabel(s)) return false;
    switch (f) {
      case 'contract':
      case 'attestation':
        return RegExp(
              r'^[A-Za-z0-9][A-Za-z0-9/.-]{3,29}$',
            ).hasMatch(_normalize(s)) &&
            RegExp(r'\d').hasMatch(_normalize(s));
      case 'company':
        return s.length >= 3 &&
            s.length <= 100 &&
            letters.allMatches(s).length >= 3 &&
            !RegExp(r'\d').hasMatch(s) &&
            !RegExp(
              r'[^a-zà-ÿ\u0621-\u064a .&’\x27()-]',
              caseSensitive: false,
            ).hasMatch(s);
      case 'name':
      case 'holder':
        return RegExp(
              r"^[A-Za-zÀ-ÿ\u0621-\u064a]+(?:[ ’'-][A-Za-zÀ-ÿ\u0621-\u064a]+)+$",
            ).hasMatch(s) &&
            s.length >= 5 &&
            s.length <= 100 &&
            !RegExp(r'\d').hasMatch(s) &&
            s
                    .split(RegExp(r'\s+'))
                    .where((w) => letters.allMatches(w).length >= 2)
                    .length >=
                2 &&
            !RegExp(
              r'assurance|entreprise|raison sociale|validite|اسم|لقب|اجتماعي',
            ).hasMatch(_normalize(s));
      case 'address':
        final normalized = _normalize(s);
        return s.length >= 8 &&
            s.length <= 160 &&
            letters.allMatches(s).length >= 4 &&
            (_addressMarker.hasMatch(normalized) ||
                _postalDigits.hasMatch(normalized) ||
                RegExp(
                  r'^\d{1,4}[a-z]?\s+[a-zà-ÿ]{2,}\s+[a-zà-ÿ]{2,}',
                ).hasMatch(normalized));
      case 'vin':
        return normalizeInsuranceVin(s) != null;
      case 'plate':
        return normalizeTunisianInsurancePlate(s) != null;
      case 'make':
        return normalizeInsuranceVin(s) == null &&
            s.length <= 32 &&
            letters.allMatches(s).length >= 2 &&
            RegExp(r'^[A-Za-zÀ-ÿ\u0621-\u064a0-9 .&-]+$').hasMatch(s);
      case 'type':
        return normalizeInsuranceVin(s) == null &&
            s.length <= 15 &&
            RegExp(r'^[A-Za-z0-9][A-Za-z0-9 .-]*$').hasMatch(s);
      case 'from':
      case 'to':
        return date(s) != null;
    }
    return false;
  }

  String bounded(String f, String s) {
    final boundary = RegExp(switch (f) {
      'address' =>
        r'\s+(?:(?:contrat|police|validite|entreprise|immatriculation|marque|vin)\s*(?:[:：]|n[°º])|(?:au|du)\s*[:：]?\s*\d{1,2}[/.-]\d{1,2})',
      'vin' || 'make' || 'type' || 'plate' =>
        r'\s+(?:(?:immatriculation|marque|type|moteur|contrat|validite|puissance|cylindree)\b|(?:n\s*[°ºo0.]?\s*)(?:imm\b|serie\b))',
      _ =>
        r'\s+(?:au|الى|إلى|adresse|العنوان|عدد العقد|contrat|validite|nom et|entreprise)\b',
    }).firstMatch(_normalize(s));
    return boundary == null ? s : s.substring(0, boundary.start).trim();
  }

  String? value(String f) {
    final results = <String>{};
    var found = false;
    var ambiguous = false;
    for (final a in anchors) {
      final m = _labels[f]!.firstMatch(_normalize(a.text));
      if (m == null) continue;
      final vehicleField = _vehicleFields.contains(f);
      if (vehicleField &&
          vehicleColumn != null &&
          (a.left < vehicleColumn - a.h ||
              (vehicleHeading != null && a.y < vehicleHeading.y))) {
        report(f, a, 'outside_vehicle_section');
        continue;
      }
      final insuredColumn =
          f == 'address' && holderHeading != null && vehicleColumn != null;
      if (insuredColumn &&
          (a.y <= holderHeading.y || a.left >= vehicleColumn)) {
        report(f, a, 'outside_insured_section');
        continue;
      }
      if (a.id.startsWith('e') &&
          lines.any(
            (l) =>
                _labels[f]!.hasMatch(_normalize(l.text)) &&
                a.left >= l.left - 2 &&
                a.right <= l.right + 2 &&
                (a.y - l.y).abs() < math.max(a.h, l.h) * .6 &&
                (!vehicleField ||
                    (() {
                      final label = _labels[f]!.firstMatch(_normalize(l.text))!;
                      final rest = bounded(
                        f,
                        clean(l.text.substring(label.end)),
                      );
                      final parsed = fieldValue(f, rest);
                      return (rest.isEmpty && l.right <= a.right + l.h) ||
                          (parsed != null && accept(f, parsed));
                    })()),
          )) {
        continue;
      }
      found = true;
      if (f == 'name' && positioned) {
        final sections = lines
            .where((l) => _labels['holder']!.hasMatch(_normalize(l.text)))
            .toList();
        if (sections.isNotEmpty &&
            !sections.any(
              (l) =>
                  a.y > l.y &&
                  a.left >= l.left - l.h * 2 &&
                  a.left <= l.right + l.h * 2,
            )) {
          report(f, a, 'outside_insured_section');
          continue;
        }
      }
      report(f, a, 'anchor');
      if (rejection(a) != null) {
        report(f, a, rejection(a)!);
        continue;
      }
      var inline = clean(a.text.substring(m.end));
      for (var i = 0; i < 2; i++) {
        final b = _labels[f]!.firstMatch(_normalize(inline));
        if (b == null) break;
        inline = clean(inline.substring(b.end));
      }
      inline = bounded(f, inline);
      final inlineValue = fieldValue(f, inline);
      if (inlineValue != null && accept(f, inlineValue)) {
        results.add(inlineValue);
        report(f, a, 'accepted_inline');
        continue;
      }
      if (inline.isNotEmpty) report(f, a, 'invalid_inline');
      if (vehicleField && inline.isNotEmpty && !positioned) continue;
      if (!positioned) {
        report(f, a, 'no_geometry');
        continue;
      }
      final nearby =
          [
              ...lines,
              if (f == 'address') ...addressGroups,
              if (vehicleField) ...tokenLines,
            ].where((l) {
              if (a.id.split('+').contains(l.id)) return false;
              if (a.id.startsWith('e') &&
                  a.left >= l.left - 2 &&
                  a.right <= l.right + 2 &&
                  (a.y - l.y).abs() < math.max(a.h, l.h) * .6) {
                return false;
              }
              final h = math.max(a.h, l.h);
              final leftCompany =
                  f == 'company' &&
                  (l.y - a.y).abs() <= h * .8 &&
                  l.right <= a.left + h &&
                  a.left - l.right <= width * .3;
              final row =
                  (l.y - a.y).abs() <=
                      (['from', 'to'].contains(f)
                              ? math.max(a.h, l.h)
                              : math.min(a.h, l.h)) *
                          1.0 &&
                  l.left >= a.right - h * .3 &&
                  l.left - a.right <=
                      (vehicleField
                          ? width * .53
                          : math.min(width * .3, h * 14));
              final below =
                  l.y > a.y + h * .6 &&
                  l.y - a.y <=
                      (insuredColumn
                          ? math.max(h * 6, height * .12)
                          : h * 3.5) &&
                  l.left >= a.left - h * 2 &&
                  (insuredColumn
                      ? l.left < vehicleColumn
                      : l.left - a.left <=
                            (vehicleField && vehicleColumn != null
                                ? width * .5
                                : f == 'contract'
                                ? width * .25
                                : h * 3));
              return (row &&
                      !(f == 'name' &&
                          _normalize(a.text).contains('raison'))) ||
                  (below &&
                      f != 'company' &&
                      (f != 'name' || l.left <= a.right)) ||
                  leftCompany;
            }).toList()
            ..sort(
              (l, r) => ((l.y - a.y).abs() * 4 + (l.left - a.right).abs())
                  .compareTo((r.y - a.y).abs() * 4 + (r.left - a.right).abs()),
            );
      final candidates = <String>{};
      final sameRow = <String>{};
      for (final rawCandidate in nearby) {
        var l = rawCandidate;
        if (insuredColumn &&
            lines.any(
              (s) =>
                  s.left < vehicleColumn &&
                  RegExp(
                    r'cachet|signature|agence',
                  ).hasMatch(_normalize(s.text)) &&
                  s.y > a.y &&
                  s.y <= l.y + l.h * .5,
            )) {
          report(f, l, 'stamp_region');
          continue;
        }
        if (f == 'name' || f == 'address') {
          final columns = lines
              .where(
                (b) =>
                    RegExp(
                      r'^(?:identification.*vehicule|marque|cylindree|puissance\s*fiscale|usage|remorque)',
                    ).hasMatch(_normalize(b.text)) &&
                    b.left > a.left + width * .15,
              )
              .map((b) => b.left)
              .toList();
          if (f == 'address' && columns.isNotEmpty && l.id.startsWith('e')) {
            final parts =
                tokenLines
                    .where(
                      (part) =>
                          l.id.split('+').contains(part.id) &&
                          part.left >= a.left - a.h * .5 &&
                          part.right <= columns.reduce(math.min) + a.h * .5,
                    )
                    .toList()
                  ..sort((a, b) => a.left.compareTo(b.left));
            // An OCR word can contain both watermark and address characters.
            // Clip characters, not the entire word; retain their original order.
            final symbols = [
              for (final id in l.id.split('+')) ...?tokenSymbols[id],
            ];
            if (symbols.isNotEmpty) {
              final digitBottoms =
                  symbols
                      .where(
                        (p) =>
                            RegExp(r'^\d$').hasMatch(p.text) &&
                            p.left >= a.left &&
                            p.right <= columns.reduce(math.min) &&
                            (p.y - l.y).abs() <= l.h * .65,
                      )
                      .map((p) => p.y + p.h / 2)
                      .toList()
                    ..sort();
              final baseline = digitBottoms.isEmpty
                  ? l.y + l.h / 2
                  : digitBottoms[digitBottoms.length ~/ 2];
              final kept =
                  symbols
                      .where(
                        (p) =>
                            p.left >= a.left - a.h * .5 &&
                            p.right <= columns.reduce(math.min) + a.h * .5 &&
                            (p.y - l.y).abs() <= l.h * .65 &&
                            p.h >= l.h * .55 &&
                            (p.y + p.h / 2 - baseline).abs() <= l.h * .2 &&
                            p.h <= l.h * 1.4 &&
                            RegExp(
                              r"[A-Za-zÀ-ÿ\u0621-\u064a0-9'-]",
                            ).hasMatch(p.text),
                      )
                      .toList()
                    ..sort((a, b) {
                      final ap = a.id.split('_'), bp = b.id.split('_');
                      return ap.first == bp.first
                          ? int.parse(ap.last).compareTo(int.parse(bp.last))
                          : a.x.compareTo(b.x);
                    });
              if (kept.isNotEmpty) {
                // Do not delete uncertain letters inside a word. A sustained
                // low-confidence edge with no digits is a separate OCR tail.
                var end = kept.length;
                while (end > 0 &&
                    kept[end - 1].confidence != null &&
                    kept[end - 1].confidence! < .65) {
                  end--;
                }
                if (kept.length - end >= 3 &&
                    end > 0 &&
                    (kept[end - 1].confidence ?? 0) >= .65 &&
                    kept.skip(end).any((p) => (p.confidence ?? 1) < .4) &&
                    !kept
                        .skip(end)
                        .any((p) => RegExp(r'\d').hasMatch(p.text))) {
                  kept.removeRange(end, kept.length);
                  report(f, l, 'weak_trailing_run_rejected');
                }
                final widths = kept.map((p) => p.w).toList()..sort();
                final gap = widths[widths.length ~/ 2] * .65;
                final buffer = StringBuffer();
                for (var i = 0; i < kept.length; i++) {
                  if (i > 0 &&
                      (kept[i].id.split('_').first !=
                              kept[i - 1].id.split('_').first ||
                          kept[i].left - kept[i - 1].right > gap) &&
                      !(RegExp(r'^\d$').hasMatch(kept[i - 1].text) &&
                          RegExp(r'^\d$').hasMatch(kept[i].text))) {
                    buffer.write(' ');
                  }
                  buffer.write(kept[i].text);
                }
                final text = buffer.toString();
                if (accept('address', text)) {
                  l = _Line(
                    kept.map((p) => p.id).join('+'),
                    text,
                    (kept.first.left + kept.last.right) / 2,
                    l.y,
                    kept.last.right - kept.first.left,
                    l.h,
                    false,
                  );
                  report(f, l, 'symbols_inside_cell');
                }
              }
            }
            if (!l.id.startsWith('s') &&
                parts.isNotEmpty &&
                parts.any(
                  (p) => RegExp(r'\b\d{4}\b').hasMatch(_normalize(p.text)),
                )) {
              l = _Line(
                parts.map((p) => p.id).join('+'),
                parts.map((p) => p.text).join(' '),
                (parts.first.left + parts.last.right) / 2,
                l.y,
                parts.last.right - parts.first.left,
                l.h,
                false,
              );
              report(f, l, 'elements_inside_cell');
            }
          }
          if (columns.isNotEmpty && l.right > columns.reduce(math.min) + a.h) {
            report(f, l, 'crosses_column');
            continue;
          }
        }
        if (f == 'name') {
          final confidence = l.id.startsWith('z')
              ? input.positionedLines[int.parse(l.id.substring(1))].confidence
              : null;
          if (l.h < a.h * .6 ||
              l.h > a.h * 1.8 ||
              (confidence != null && confidence < .7)) {
            report(f, l, 'uncertain_name_typography');
            continue;
          }
        }
        final reason = rejection(l);
        if (reason != null) {
          report(f, l, reason);
          continue;
        }
        if (_isLabel(l.text)) {
          report(f, l, 'other_label');
          continue;
        }
        // Another label between anchor and value bounds the cell, even when
        // ML Kit emits the columns in reverse order.
        final blocked = lines.any(
          (b) =>
              !a.id.split('+').contains(b.id) &&
              b.id != l.id &&
              (_isLabel(b.text) ||
                  (vehicleField &&
                      _otherVehicleLabel.hasMatch(_normalize(b.text)))) &&
              ((b.y - a.y).abs() < a.h &&
                      (l.y - a.y).abs() < a.h &&
                      b.left > a.right &&
                      b.left < l.left ||
                  b.y > a.y + a.h * .6 &&
                      b.y < l.y &&
                      (vehicleField && vehicleColumn != null
                          ? b.left >= vehicleColumn - a.h
                          : (b.left - a.left).abs() < a.h * 2)),
        );
        if (blocked) {
          report(f, l, 'other_cell');
          continue;
        }
        var candidate = l.text;
        // Adjacent value fragments are joined only within the same tight row.
        final fragments =
            lines
                .where(
                  (v) =>
                      v.left >= l.right - 1 &&
                      v.left - l.right < l.h * 1.5 &&
                      (v.y - l.y).abs() < l.h * .5 &&
                      !_isLabel(v.text) &&
                      rejection(v) == null,
                )
                .toList()
              ..sort((a, b) => a.left.compareTo(b.left));
        if (fragments.isNotEmpty &&
            !['contract', 'attestation', 'from', 'to'].contains(f) &&
            !((vehicleField || f == 'name' || f == 'address') &&
                accept(f, candidate)) &&
            (f != 'name' ||
                (candidate.split(RegExp(r'\s+')).length == 1 &&
                    fragments.first.text.split(RegExp(r'\s+')).length == 1 &&
                    fragments.first.left - l.right <= l.h * .75 &&
                    (fragments.first.h - l.h).abs() <= l.h * .2)) &&
            !(f == 'address' &&
                (l.id.startsWith('e') || l.id.startsWith('s')))) {
          candidate = '$candidate ${fragments.first.text}';
        }
        final parsed = fieldValue(
          f,
          vehicleField ? bounded(f, candidate) : candidate,
        );
        if (parsed != null && accept(f, parsed)) {
          if (vehicleField && (l.y - a.y).abs() <= math.min(a.h, l.h)) {
            sameRow.add(parsed);
          } else {
            candidates.add(parsed);
          }
          if (insuredColumn &&
              (l.y - a.y > math.max(l.h, a.h) * 3.5 ||
                  l.left - a.left > math.max(l.h, a.h) * 3)) {
            report(f, l, 'outside_previous_address_window');
          }
          report(f, l, 'candidate');
        } else {
          report(f, l, 'invalid_value');
        }
      }
      if (sameRow.isNotEmpty) {
        candidates
          ..clear()
          ..addAll(sameRow);
      }
      if (candidates.length == 1) {
        results.add(candidates.single);
      } else if (candidates.length > 1) {
        ambiguous = true;
        report(f, a, 'ambiguous_cell');
      }
    }
    report(
      f,
      null,
      ambiguous
          ? 'ambiguous_cell'
          : !found
          ? 'label_missing'
          : results.length == 1
          ? 'selected'
          : results.length > 1
          ? 'ambiguous_values'
          : 'no_safe_value',
    );
    return !ambiguous && results.length == 1 ? results.single : null;
  }

  final output = <String, String?>{
    for (final f in [
      'contract',
      'attestation',
      'company',
      'name',
      'address',
      'vin',
      'make',
      'type',
      'plate',
      'from',
      'to',
    ])
      f: value(f),
  };
  if (!anchors.any((l) => _labels['name']!.hasMatch(_normalize(l.text)))) {
    output['name'] = value('holder');
  }
  // Both date labels may occupy a single recognized line.
  final ends = <String>{if (output['to'] != null) output['to']!};
  for (final l in lines.where(
    (l) =>
        rejection(l) == null && _labels['from']!.hasMatch(_normalize(l.text)),
  )) {
    for (final m in RegExp(
      r'(?:\bau\b|إلى|الى)\s*:?\s*(\d{1,2}\s*[/.-]\s*\d{1,2}\s*[/.-]\s*\d{4})',
      caseSensitive: false,
    ).allMatches(_normalize(l.text))) {
      final d = date(m[1]!);
      if (d != null) ends.add(d);
    }
  }
  output['to'] = ends.length == 1 ? ends.single : null;
  if (output['from'] != null && output['to'] != null) {
    DateTime dt(String s) {
      final p = s.split('/').map(int.parse).toList();
      return DateTime(p[2], p[1], p[0]);
    }

    if (dt(output['to']!).isBefore(dt(output['from']!))) {
      output['to'] = null;
      report('to', null, 'inverted_interval');
    }
  }
  return output;
}
