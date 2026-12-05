import '../models/ocr_result.dart';
import '../utils/ocr_date_parser.dart';

final _dateToken = RegExp(
  r'\b(?:\d{1,2}\s*[/.-]\s*\d{1,2}\s*[/.-]\s*\d{4}|'
  r'\d{4}\s*[/.-]\s*\d{1,2}\s*[/.-]\s*\d{1,2})\b',
);
final _marker = RegExp(
  r'(?:^|[\s;|])'
  r'(4\s*[.:-]?\s*[a-d]|1[0-24]|[1-9])'
  r'(?:\s*[.:)\-]|(?=\s|$)|(?<=4[a-d])(?=\d)|(?<=9)(?=[A-Z]))',
  caseSensitive: false,
);
final _labels = <String, RegExp>{
  '1': _label(
    r'nom(?!\s+(?:et\s+)?pr[ée]nom)(?: de famille)?|surname|last name|اللقب',
  ),
  '2': _label(r'pr[ée]noms?|given name|first name|الاسم'),
  '3': _label(r'date(?: et lieu)? de naissance|date of birth'),
  'birthPlace': _label(r'lieu de naissance|place of birth'),
  '4a': _label(
    r'(?:date de )?d[ée]livrance|d[ée]livr[ée] le|date of issue|issue date',
  ),
  '4b': _label(
    r"(?:date d[’' ])?expiration|expire le|valable jusqu[’' ]au|expiry date|date of expiry",
  ),
  '4c': _label(r'autorit[ée] de d[ée]livrance'),
  '4d': _label(
    r'c\.?i\.?n\.?|carte d[’\x27 ]identit[ée](?: nationale)?|national id',
  ),
  '5': _label(
    r'(?:n[°ºo.]?|num[ée]ro)\s*(?:du |de )?permis|licen[cs]e (?:no|number)',
  ),
  '9': _label(r'cat[ée]gories?(?: de permis)?'),
};

RegExp _label(String pattern) =>
    RegExp('^(?:$pattern)(?=[:.)\\s]|-\\s|\$)', caseSensitive: false);

String _normalize(String text) =>
    String.fromCharCodes(
          text.runes.map((code) {
            if (code >= 0x660 && code <= 0x669) return code - 0x660 + 48;
            if (code >= 0x6f0 && code <= 0x6f9) return code - 0x6f0 + 48;
            return code;
          }),
        )
        .replaceAll(RegExp(r'[‐‑–—]'), '-')
        .replaceAll(RegExp(r'[\s\u200e\u200f]+'), ' ')
        .trim();

String _trimValue(String text) =>
    text.replaceAll(RegExp(r'^[\s:;|,.)-]+|[\s:;|,]+$'), '');

typedef _Field = ({String marker, String value, double weight});

List<_Field> _fields(String line, double weight) {
  final dates = _dateToken.allMatches(line).toList();
  final markers = _marker.allMatches(line).where((match) {
    final start =
        match.start + (match.group(0)!.startsWith(RegExp(r'[\s;|]')) ? 1 : 0);
    if (dates.any((date) => start >= date.start && start < date.end)) {
      return false;
    }
    // Inside a merged OCR line require punctuation on bare numeric labels.
    return match.start == 0 ||
        match.group(1)!.startsWith('4') && match.group(1)!.length > 1 ||
        RegExp(r'[.:)\-]\s*$').hasMatch(match.group(0)!) ||
        (match.group(1) == '5' &&
            _regionalNumber(line.substring(match.end).trim()) != null) ||
        (match.group(1) == '9' &&
            match.end < line.length &&
            _categories(line.substring(match.end)) != null);
  }).toList();
  if (markers.isNotEmpty &&
      (markers.first.start == 0 ||
          _documentTitle.hasMatch(line.substring(0, markers.first.start)))) {
    return [
      for (var i = 0; i < markers.length; i++)
        (
          marker: markers[i]
              .group(1)!
              .toLowerCase()
              .replaceAll(RegExp(r'[^0-9a-d]'), ''),
          value: _trimValue(
            line.substring(
              markers[i].end,
              i + 1 < markers.length ? markers[i + 1].start : line.length,
            ),
          ),
          weight: weight,
        ),
    ];
  }

  for (final entry in _labels.entries) {
    final label = entry.value.firstMatch(line);
    if (label != null) {
      return [
        (
          marker: '@${entry.key}',
          value: _trimValue(line.substring(label.end)),
          weight: weight,
        ),
      ];
    }
  }
  return [];
}

final _documentTitle = RegExp(
  r'\bPERMIS DE CONDUIRE\b|\bDRIVING LICEN[CS]E\b|رخصة\s+سياقة',
  caseSensitive: false,
);

bool _hasBox(OcrTextLine line) =>
    line.width > 0 && line.height > 0 && line.text.trim().isNotEmpty;

List<_Field> _positionedFields(List<OcrTextLine> positioned) {
  final readings = [
    for (final line in positioned)
      _fields(_normalize(line.text), (line.confidence ?? 1) < .7 ? .5 : 1),
  ];
  final result = <_Field>[];
  for (var i = 0; i < positioned.length; i++) {
    final line = positioned[i];
    final fields = readings[i];
    if (fields.isEmpty) continue;
    result.addAll(fields);
    final field = fields.last;
    if (field.value.isNotEmpty &&
        !{'3', '@3', '9', '@9'}.contains(field.marker) &&
        !_recoverableField(field.marker)) {
      continue;
    }

    // The printed value is on the same row, to the right of its label.
    // Stop at the next label so adjacent date columns cannot steal a value.
    final neighbors = [
      for (var j = 0; j < positioned.length; j++)
        if (j != i &&
            positioned[j].left >= line.left + line.width - line.height * .25 &&
            ((positioned[j].top + positioned[j].height / 2) -
                        (line.top + line.height / 2))
                    .abs() <=
                line.height * .5)
          j,
    ]..sort((a, b) => positioned[a].left.compareTo(positioned[b].left));
    final parts = <String>[if (field.value.isNotEmpty) field.value];
    var edge = line.left + line.width;
    var weight = field.weight < .8 ? field.weight : .8;
    final isCategory = {'9', '@9'}.contains(field.marker);
    for (final j in neighbors) {
      final next = positioned[j];
      if (readings[j].isNotEmpty || next.left - edge > line.height * 6) break;
      final text = _normalize(next.text);
      if (isCategory && _categories(text) == null && !_categoryGlyphs(text)) {
        break;
      }
      parts.add(text);
      edge = next.left + next.width;
      if ((next.confidence ?? 1) < .7) weight = .5;
      final joined = parts.join(' ');
      if (_recoverableField(field.marker) &&
          !isCategory &&
          _canExtend(field, joined)) {
        break;
      }
    }
    final joined = parts.join(' ');
    final splitMarker = field.marker == '4' && field.value.isEmpty
        ? _fields('4 $joined', weight).firstOrNull
        : null;
    if (splitMarker != null && splitMarker.marker != '4') {
      result.removeLast();
      result.add(splitMarker);
    } else if (joined != field.value && _canExtend(field, joined)) {
      result.removeLast();
      result.add((marker: field.marker, value: joined, weight: weight));
    } else if (field.value.isEmpty && _recoverableField(field.marker)) {
      // A value may be in a separate line immediately below its printed label.
      // Ignore rows that already contain another label.
      final below = {
        for (var j = 0; j < positioned.length; j++)
          if (positioned[j].top >= line.top + line.height * .65 &&
              positioned[j].top - line.top <= line.height * 2 &&
              (positioned[j].left - line.left).abs() <= line.height &&
              readings[j].isEmpty &&
              _canExtend(field, _normalize(positioned[j].text)) &&
              !positioned.asMap().entries.any(
                (other) =>
                    readings[other.key].isNotEmpty &&
                    ((other.value.top - positioned[j].top).abs() <=
                            line.height * .5 ||
                        (other.value.top > line.top + line.height * .5 &&
                            other.value.top < positioned[j].top &&
                            (other.value.left - line.left).abs() <=
                                line.height)),
              ))
            _normalize(positioned[j].text),
      };
      if (below.length == 1) {
        result.add((marker: field.marker, value: below.single, weight: .55));
      }
    }
  }
  return result;
}

bool _recoverableField(String marker) =>
    const {'4a', '4b', '4d', '5', '9'}.contains(marker.replaceFirst('@', ''));

bool _canExtend(_Field field, String value) {
  final marker = field.marker.replaceFirst('@', '');
  final input = _withoutLabel(marker, value);
  return switch (marker) {
    '4a' || '4b' =>
      _date(input) != null && _date(_withoutLabel(marker, field.value)) == null,
    '4d' =>
      _cin(input) != null && _cin(_withoutLabel(marker, field.value)) == null,
    '5' =>
      _licenseNumber(input) != null &&
          _licenseNumber(_withoutLabel(marker, field.value)) == null,
    '9' => _categories(input) != null,
    _ => value.isNotEmpty,
  };
}

List<_Field> _readFields(
  List<String> lines,
  List<List<String>> textStreams,
  List<OcrTextLine> positioned,
) {
  final geometry = _positionedFields(positioned);
  final boxed = positioned.map((line) => _normalize(line.text)).toSet();
  final text = {
    for (final line in lines) line: _fields(line, positioned.isEmpty ? 1 : .85),
  };
  final fields = [
    ...geometry,
    for (final line in lines)
      if (!boxed.contains(line))
        for (final field in text[line]!)
          if (field.value.isNotEmpty) field,
  ];
  final matched = fields
      .where((field) => field.value.isNotEmpty)
      .map((field) => field.marker)
      .toSet();
  return [
    ...fields,
    for (final stream in textStreams)
      for (var i = 0; i + 1 < stream.length; i++)
        if (text[stream[i]] case [final anchor])
          if (anchor.value.isEmpty &&
              !matched.contains(anchor.marker) &&
              text[stream[i + 1]]!.isEmpty &&
              (!boxed.contains(stream[i]) || !boxed.contains(stream[i + 1])))
            (marker: anchor.marker, value: stream[i + 1], weight: .55),
  ];
}

String _withoutLabel(String marker, String value) =>
    _trimValue(value.replaceFirst(_labels[marker] ?? RegExp(r'^$'), ''));

String? _date(String value) {
  final dates = _dateToken.allMatches(value).toList();
  if (dates.length != 1) return null;
  final token = dates.single.group(0)!;
  return OcrDateParser.tryParse(token) == null
      ? null
      : OcrDateParser.normalise(token);
}

String? _name(String value) {
  if (!RegExp(
        r"^\p{L}[\p{L}\p{M} '’\-]{0,79}$",
        unicode: true,
      ).hasMatch(value) ||
      RegExp(
        r'\b(?:PERMIS|CONDUIRE|R[ÉE]PUBLIQUE|SIGNATURE|NAISSANCE|CAT[ÉE]GORIES?)\b',
        caseSensitive: false,
      ).hasMatch(value)) {
    return null;
  }
  return value;
}

String? _place(String value) {
  final date = _dateToken.firstMatch(value);
  if (date == null || _dateToken.allMatches(value).length != 1) return null;
  final place = _trimValue(
    '${value.substring(0, date.start)} ${value.substring(date.end)}'.trim(),
  ).replaceFirst(RegExp(r'^(?:à|a)\s+', caseSensitive: false), '');
  return _name(_withoutLabel('birthPlace', place));
}

String? _licenseNumber(String value) {
  if (_dateToken.hasMatch(value)) return null;
  final region = _regionalNumber(value);
  if (region != null) return region;
  return RegExp(r'^[A-Z]{0,3}\d{5,12}$', caseSensitive: false).hasMatch(value)
      ? value.toUpperCase()
      : null;
}

String? _regionalNumber(String value) {
  final match = RegExp(
    r'^([0-9OZ]{2})(?:\s*[/.:|\-]\s*|\s+)([0-9O]{5,6})$',
    caseSensitive: false,
  ).firstMatch(value);
  if (match == null || !RegExp(r'\d').hasMatch(value)) return null;
  final prefix = match[1]!
      .toUpperCase()
      .replaceAll('O', '0')
      .replaceAll('Z', '2');
  final serial = match[2]!.toUpperCase().replaceAll('O', '0');
  return '$prefix/$serial';
}

String? _cin(String value) {
  final compact = value.replaceAll(RegExp(r'[\s-]'), '');
  return RegExp(r'^\d{8}$').hasMatch(compact) ? compact : null;
}

final _categorySeparators = RegExp(r'[\s,،;؛/|.·•()\[\]\-]+');
const _categoryAnnotations = {'أ', 'ا', 'ب', 'ج', 'د', 'هـ', 'ه', 'ز', 'ح'};

bool _categoryGlyphs(String value) {
  final tokens = value
      .split(_categorySeparators)
      .where((part) => part.isNotEmpty);
  return tokens.isNotEmpty && tokens.every(_categoryAnnotations.contains);
}

String? _categories(String value) {
  final codes = value
      .toUpperCase()
      .replaceAllMapped(RegExp(r'\b([BCD])\s*\+\s*E\b'), (m) => '${m[1]}E')
      .split(_categorySeparators)
      .where((code) => code.isNotEmpty && !_categoryAnnotations.contains(code))
      .toSet();
  const allowed = {
    'AA',
    'A',
    'A1',
    'B',
    'BE',
    'C',
    'CE',
    'D',
    'D1',
    'DE',
    'G',
    'H',
  };
  return codes.isNotEmpty && codes.every(allowed.contains)
      ? codes.join(', ')
      : null;
}

bool _compactDate(String value) {
  if (value.length != 8) return false;
  return _date(
            '${value.substring(0, 2)}/${value.substring(2, 4)}/${value.substring(4)}',
          ) !=
          null ||
      _date(
            '${value.substring(0, 4)}-${value.substring(4, 6)}-${value.substring(6)}',
          ) !=
          null;
}

List<String> _standaloneDates(String value) {
  final remainder = value.replaceAll(_dateToken, '');
  if (remainder.replaceAll(RegExp(r'[\s,;|/-]'), '').isNotEmpty) return [];
  return [for (final token in _dateToken.allMatches(value)) ?_date(token[0]!)];
}

Iterable<String> _identifierTokens(String line) sync* {
  yield line;
  // ML Kit can put the two identifiers in one line. Split only if both
  // sides have distinct, complete identifier shapes.
  for (final space in RegExp(r' ').allMatches(line)) {
    final left = line.substring(0, space.start);
    final right = line.substring(space.end);
    if ((_regionalNumber(left) != null && _cin(right) != null) ||
        (_cin(left) != null && _regionalNumber(right) != null)) {
      yield left;
      yield right;
    }
  }
}

DriverLicenseData parseTunisianDriverLicense(OcrTextResult ocr) {
  List<String> normalized(Iterable<String> lines) =>
      lines.map(_normalize).where((line) => line.isNotEmpty).toList();
  final streams = [normalized(ocr.lines), normalized(ocr.rawText.split('\n'))];
  final lines = {
    ...streams.expand((stream) => stream),
    ...normalized(ocr.positionedLines.map((line) => line.text)),
  }.toList();
  final positioned = ocr.positionedLines.where(_hasBox).toList();
  final fields = _readFields(lines, streams, positioned);
  final weights = <String, double>{};
  final uncertain = <String>{};
  final conflicts = <String>{};
  final markers = fields.map((field) => field.marker).toSet();
  // Select the old numbering only with positive evidence for that layout.
  bool hasValue(String marker, String? Function(String) parse) => fields.any(
    (field) => field.marker == marker && parse(field.value) != null,
  );
  final legacy =
      !markers.any({'4a', '4b', '4c', '4d', '9'}.contains) &&
      hasValue('1', _licenseNumber) &&
      hasValue('2', _date) &&
      hasValue('3', _name);

  String? read(
    String key,
    String marker,
    String? Function(String) parse, {
    String? old,
    bool optional = false,
  }) {
    final candidates = <String, double>{};
    var hasReading = false;
    for (final field in fields) {
      final isPlaceLabel = key == 'birthPlace' && field.marker == '@birthPlace';
      if (!isPlaceLabel &&
          field.marker != '@$marker' &&
          field.marker != (legacy ? old : marker)) {
        continue;
      }
      final input = _withoutLabel(marker, field.value);
      hasReading |= input.isNotEmpty;
      final value = isPlaceLabel ? _name(input) : parse(input);
      if (value == null) continue;
      final weight =
          key == 'licenseNumber' &&
              _regionalNumber(input) != null &&
              RegExp(r'[OZ]', caseSensitive: false).hasMatch(input)
          ? .55
          : field.weight;
      if (weight > (candidates[value] ?? 0)) {
        candidates[value] = weight;
      }
    }
    if (candidates.length != 1) {
      if (candidates.length > 1) conflicts.add(key);
      if (!optional || hasReading) uncertain.add(key);
      return null;
    }
    final candidate = candidates.entries.single;
    weights[key] = candidate.value;
    if (candidate.value < 1) uncertain.add(key);
    return candidate.key;
  }

  final last = read('lastName', '1', _name, old: '3');
  final first = read('firstName', '2', _name, old: '4');
  final birth = read('dateOfBirth', '3', _date);
  final place = read('birthPlace', '3', legacy ? _name : _place, old: '5');
  var issue = read('issueDate', '4a', _date, old: '2');
  var expiry = read('expiryDate', '4b', _date);
  var cin = read('nationalId', '4d', _cin, old: '6', optional: true);
  var number = read('licenseNumber', '5', _licenseNumber, old: '1');
  var category = read('category', '9', _categories, old: '8');

  // Only use values that have not already been associated with a different field.
  final unlabeled = lines
      .where(
        (line) =>
            _fields(line, 1).isEmpty &&
            !fields.any(
              (field) => ' ${field.value.toUpperCase()} '.contains(
                ' ${line.toUpperCase()} ',
              ),
            ),
      )
      .toList();
  String? fallback(String key, Iterable<String> candidates) {
    if (conflicts.contains(key)) return null;
    final distinct = candidates.toSet();
    if (distinct.length != 1) {
      if (distinct.isNotEmpty) uncertain.add(key);
      return null;
    }
    uncertain.add(key);
    weights[key] = .55;
    return distinct.single;
  }

  final hasIdentity = first != null && last != null && birth != null;
  final isPermit = hasIdentity || _documentTitle.hasMatch(ocr.rawText);
  if (isPermit) {
    final identifiers = unlabeled.expand(_identifierTokens);
    number ??= fallback('licenseNumber', [
      for (final line in identifiers)
        if (!_dateToken.hasMatch(line))
          if (_regionalNumber(line) case final value?)
            if (value.replaceAll('/', '') != cin &&
                !_compactDate(value.replaceAll('/', '')))
              value,
    ]);
    // A bare eight-digit value is ambiguous until we have a distinct permit
    // number. Compact dates and known permit numbers cannot become a CIN.
    if (number != null) {
      final permitDigits = number.replaceAll('/', '');
      cin ??= fallback('nationalId', [
        for (final line in identifiers)
          if (_cin(line) case final value?)
            if (value != permitDigits && !_compactDate(value)) value,
      ]);
    }
  }
  if (number != null && number.replaceAll('/', '') == cin) {
    number = null;
    weights.remove('licenseNumber');
    uncertain.add('licenseNumber');
  }

  if (hasIdentity &&
      !legacy &&
      (issue == null || expiry == null) &&
      (number != null ||
          issue != null ||
          expiry != null ||
          _documentTitle.hasMatch(ocr.rawText))) {
    final born = OcrDateParser.tryParse(birth)!;
    final observed =
        unlabeled
            .expand(_standaloneDates)
            .where(
              (value) =>
                  OcrDateParser.tryParse(value)!.isAfter(born) &&
                  value != issue &&
                  value != expiry,
            )
            .toSet()
            .toList()
          ..sort(
            (a, b) => OcrDateParser.tryParse(
              a,
            )!.compareTo(OcrDateParser.tryParse(b)!),
          );
    final now = DateTime.now();
    if (issue == null &&
        expiry == null &&
        observed.length == 2 &&
        !conflicts.contains('issueDate') &&
        !conflicts.contains('expiryDate') &&
        !OcrDateParser.tryParse(observed.first)!.isAfter(now)) {
      issue = fallback('issueDate', [observed.first]);
      expiry = fallback('expiryDate', [observed.last]);
    } else if (observed.length == 1) {
      final date = OcrDateParser.tryParse(observed.single)!;
      if (issue == null &&
          expiry != null &&
          date.isBefore(OcrDateParser.tryParse(expiry)!) &&
          !date.isAfter(now)) {
        issue = fallback('issueDate', observed);
      } else if (expiry == null &&
          issue != null &&
          date.isAfter(OcrDateParser.tryParse(issue)!)) {
        expiry = fallback('expiryDate', observed);
      }
    }
  }

  if (category == null && hasIdentity && number != null) {
    bool containsPermitNumber(String text) {
      final normalized = _normalize(text);
      return _identifierTokens(
            normalized,
          ).any((token) => _licenseNumber(token) == number) ||
          _fields(normalized, 1).any(
            (field) =>
                _licenseNumber(_withoutLabel('5', field.value)) == number,
          );
    }

    final numberRows = positioned.where(
      (line) => containsPermitNumber(line.text),
    );
    final numberIndex = lines.indexWhere(containsPermitNumber);
    category = fallback('category', [
      for (final line in unlabeled)
        if (_categories(line) case final value?)
          if (positioned.any((row) => _normalize(row.text) == line) &&
                  numberRows.isNotEmpty
              ? positioned.any(
                  (row) =>
                      _normalize(row.text) == line &&
                      numberRows.any(
                        (permit) =>
                            row.top >= permit.top + permit.height * .5 ||
                            ((row.top - permit.top).abs() <=
                                    permit.height * .5 &&
                                row.left >= permit.left + permit.width),
                      ),
                )
              : numberIndex >= 0 && lines.indexOf(line) > numberIndex)
            value,
    ]);
  }

  void checkDateOrder(
    String leftKey,
    String? left,
    String rightKey,
    String? right,
  ) {
    if (left == null ||
        right == null ||
        !OcrDateParser.tryParse(
          left,
        )!.isAfter(OcrDateParser.tryParse(right)!)) {
      return;
    }
    for (final key in [leftKey, rightKey]) {
      uncertain.add(key);
      weights[key] = .5;
    }
  }

  checkDateOrder('dateOfBirth', birth, 'issueDate', issue);
  checkDateOrder('issueDate', issue, 'expiryDate', expiry);
  checkDateOrder('dateOfBirth', birth, 'expiryDate', expiry);
  // The optional CIN never raises the score for an otherwise incomplete scan.
  final score =
      weights.entries
          .where((entry) => entry.key != 'nationalId')
          .fold(0.0, (sum, entry) => sum + entry.value) /
      8;
  final fullName = [last, first].whereType<String>().join(' ');
  String? metadata(String marker) {
    final values = fields
        .where((field) => field.marker == marker && field.value.isNotEmpty)
        .map((field) => field.value)
        .toSet();
    return values.length == 1 ? values.single : null;
  }

  return DriverLicenseData(
    fullName: fullName.isEmpty ? null : fullName,
    firstName: first,
    lastName: last,
    dateOfBirth: birth,
    birthPlace: place,
    issueDate: issue,
    expiryDate: expiry,
    nationalId: cin,
    licenseNumber: number,
    category: category,
    issuingCountry:
        RegExp(
          r'\bTUNISI(?:E|A|ENNE)\b|التونسية',
          caseSensitive: false,
        ).hasMatch(ocr.rawText)
        ? 'TN'
        : null,
    issuingAuthority: metadata('4c'),
    address: legacy ? metadata('7') : null,
    rawText: ocr.rawText,
    confidence: score,
    uncertainFields: Set.unmodifiable(uncertain),
  );
}

/// Text is classified locally. Only marker types, shapes and box coordinates
/// leave this function so the development trace never contains OCR values.
List<String> describeTunisianLicenseOcr(OcrTextResult ocr) {
  String describe(String text) {
    final normalized = _normalize(text);
    final fields = _fields(normalized, 1);
    final values = fields.isEmpty
        ? [normalized]
        : fields.map((field) => field.value);
    final shapes = [
      for (final value in values)
        if (value.isEmpty)
          'empty'
        else if (_dateToken.hasMatch(value))
          'date'
        else if (_regionalNumber(value) != null)
          'regional-number'
        else if (_cin(value) != null)
          'eight-digits'
        else if (_categories(value) != null)
          'category-codes'
        else
          'text',
    ];
    return 'markers=${fields.map((field) => field.marker).join(",")} shapes=${shapes.join(",")}';
  }

  final boxed = ocr.positionedLines.where(_hasBox).toList();
  final boxedTexts = boxed.map((line) => _normalize(line.text)).toSet();
  return [
    for (final line in boxed)
      'box=${line.left.round()},${line.top.round()},${line.width.round()},${line.height.round()} ${describe(line.text)}',
    for (final line in {...ocr.lines, ...ocr.rawText.split('\n')})
      if (line.trim().isNotEmpty && !boxedTexts.contains(_normalize(line)))
        'box=none ${describe(line)}',
  ];
}
