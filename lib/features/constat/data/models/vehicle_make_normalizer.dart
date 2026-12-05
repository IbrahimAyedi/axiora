/// Canonicalizes a vehicle manufacturer for API lookup without changing the
/// value stored in the user's profile.
String normalizeVehicleMake(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return trimmed;

  final tokens = trimmed
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9]+'), ' ')
      .trim()
      .split(RegExp(r'\s+'));

  final deduplicated = <String>[];
  for (final token in tokens) {
    if (deduplicated.isEmpty || deduplicated.last != token) {
      deduplicated.add(token);
    }
  }

  final key = deduplicated.join(' ');
  const canonicalMakes = <String, String>{
    'MERCEDES': 'Mercedes-Benz',
    'MERCEDES BENZ': 'Mercedes-Benz',
    'ALFA ROMEO': 'Alfa Romeo',
    'LAND ROVER': 'Land Rover',
    'ROLLS ROYCE': 'Rolls-Royce',
  };

  return canonicalMakes[key] ?? trimmed;
}
