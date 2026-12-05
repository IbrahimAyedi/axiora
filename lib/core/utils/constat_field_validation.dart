const tunisianPhoneValidationMessage =
    'V\u00e9rifiez le num\u00e9ro de t\u00e9l\u00e9phone : 8 chiffres requis.';
const tunisianCinValidationMessage =
    'V\u00e9rifiez le num\u00e9ro CIN : 8 chiffres requis.';
const driverLicenseValidationMessage =
    'V\u00e9rifiez le num\u00e9ro de permis.';

String? normalizeTunisianPhone(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty ||
      RegExp(r'^\d{1,2}[./-]\d{1,2}[./-]\d{2,4}$').hasMatch(trimmed) ||
      !RegExp(r'^\+?[0-9\s-]+$').hasMatch(trimmed)) {
    return null;
  }

  var compact = trimmed.replaceAll(RegExp(r'[\s-]'), '');
  if (compact.startsWith('+216')) {
    compact = compact.substring(4);
  } else if (compact.startsWith('00216')) {
    compact = compact.substring(5);
  } else if (compact.startsWith('+')) {
    return null;
  }

  return RegExp(r'^[24579]\d{7}$').hasMatch(compact) ? compact : null;
}

String? validateTunisianPhone(String? value) =>
    normalizeTunisianPhone(value) == null
    ? tunisianPhoneValidationMessage
    : null;

String normalizeCinPrefill(String? value) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty) return '';
  if (RegExp(r'^[0-9\s-]+$').hasMatch(trimmed)) {
    return trimmed.replaceAll(RegExp(r'\D'), '');
  }
  return trimmed;
}

String? validateTunisianCin(String? value) {
  final trimmed = value?.trim() ?? '';
  return RegExp(r'^\d{8}$').hasMatch(trimmed)
      ? null
      : tunisianCinValidationMessage;
}

/// The current AXIORA contract defines the permit number only as non-empty.
String? validateDriverLicenseNumber(String? value) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty || RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed)) {
    return driverLicenseValidationMessage;
  }
  return null;
}

String? personalNameWithoutLocation(String? name, String? location) {
  final trimmedName = name?.trim();
  final trimmedLocation = location?.trim();
  if (trimmedName == null || trimmedName.isEmpty) return null;
  if (trimmedLocation == null || trimmedLocation.isEmpty) return trimmedName;

  final nameParts = trimmedName.split(RegExp(r'\s+'));
  final locationParts = trimmedLocation.split(RegExp(r'\s+'));
  if (nameParts.length < locationParts.length) return trimmedName;

  String fold(String value) =>
      value.toLowerCase().replaceAll(RegExp(r"[^a-z\u00c0-\u024f']"), '');
  final foldedName = nameParts.map(fold).toList();
  final foldedLocation = locationParts
      .map(fold)
      .where((part) => part.isNotEmpty)
      .toList();
  if (foldedLocation.isEmpty || foldedName.length < foldedLocation.length) {
    return trimmedName;
  }

  bool sameAt(int start) {
    for (var index = 0; index < foldedLocation.length; index++) {
      if (foldedName[start + index] != foldedLocation[index]) return false;
    }
    return true;
  }

  if (foldedName.length == foldedLocation.length && sameAt(0)) {
    return null;
  }
  if (sameAt(0)) {
    return nameParts.skip(foldedLocation.length).join(' ');
  }
  final endStart = foldedName.length - foldedLocation.length;
  if (sameAt(endStart)) {
    return nameParts.take(endStart).join(' ');
  }
  return trimmedName;
}

String? composePersonalName({
  String? firstName,
  String? lastName,
  String? fullName,
  String? birthPlace,
}) {
  final cleanFirst = personalNameWithoutLocation(firstName, birthPlace);
  final cleanLast = personalNameWithoutLocation(lastName, birthPlace);
  final separated = [
    cleanFirst,
    cleanLast,
  ].whereType<String>().where((part) => part.isNotEmpty).join(' ');
  if (separated.isNotEmpty) return separated;
  return personalNameWithoutLocation(fullName, birthPlace);
}

/// Tunisian permits print the family name (Nom) before the given name
/// (Prenom). Keep the stored semantic fields intact while using the document
/// order for the driver display name.
String? composeDriverDisplayName({
  String? firstName,
  String? lastName,
  String? fullName,
  String? birthPlace,
}) {
  final cleanFirst = personalNameWithoutLocation(firstName, birthPlace);
  final cleanLast = personalNameWithoutLocation(lastName, birthPlace);
  final separated = [
    cleanLast,
    cleanFirst,
  ].whereType<String>().where((part) => part.isNotEmpty).join(' ');
  if (separated.isNotEmpty) return separated;
  return personalNameWithoutLocation(fullName, birthPlace);
}
