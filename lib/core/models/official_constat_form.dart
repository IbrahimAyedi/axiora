import 'package:flutter/foundation.dart';

import '../../features/constat/domain/models/reconstruction_scene.dart';

const officialCircumstanceIds = <String>[
  'PARKED',
  'LEAVING_PARKING',
  'ENTERING_PARKING',
  'EXITING_PRIVATE_PLACE',
  'ENTERING_PRIVATE_PLACE',
  'STOPPED_IN_TRAFFIC',
  'SAME_LANE_SIDESWIPE',
  'REAR_END_SAME_LANE',
  'SAME_DIRECTION_DIFFERENT_LANE',
  'CHANGING_LANE',
  'OVERTAKING',
  'TURNING_RIGHT',
  'TURNING_LEFT',
  'REVERSING',
  'ENTERING_ONCOMING_LANE',
  'COMING_FROM_RIGHT_AT_JUNCTION',
  'FAILED_TO_OBSERVE_PRIORITY',
];

const officialCircumstanceLabels = <String, String>{
  'PARKED': 'En stationnement',
  'LEAVING_PARKING': 'Quittait un stationnement',
  'ENTERING_PARKING': 'Prenait un stationnement',
  'EXITING_PRIVATE_PLACE': "Sortait d'un parking ou d'un lieu privé",
  'ENTERING_PRIVATE_PLACE': "S'engageait dans un parking ou un lieu privé",
  'STOPPED_IN_TRAFFIC': 'Arrêt de circulation',
  'SAME_LANE_SIDESWIPE': 'Frottement sans changement de file',
  'REAR_END_SAME_LANE': "Heurtait à l'arrière sur la même file",
  'SAME_DIRECTION_DIFFERENT_LANE':
      'Roulait dans le même sens sur une file différente',
  'CHANGING_LANE': 'Changeait de file',
  'OVERTAKING': 'Doublait',
  'TURNING_RIGHT': 'Virait à droite',
  'TURNING_LEFT': 'Virait à gauche',
  'REVERSING': 'Reculait',
  'ENTERING_ONCOMING_LANE': 'Empiétait sur la chaussée du sens inverse',
  'COMING_FROM_RIGHT_AT_JUNCTION': 'Venait de droite dans un carrefour',
  'FAILED_TO_OBSERVE_PRIORITY': "N'avait pas observé un signal de priorité",
};

@immutable
class FormPoint {
  const FormPoint({
    required this.x,
    required this.y,
    this.startsStroke = false,
  });
  final double x;
  final double y;
  final bool startsStroke;
  factory FormPoint.fromJson(Map<String, dynamic> json) => FormPoint(
    x: (json['x'] as num?)?.toDouble() ?? 0,
    y: (json['y'] as num?)?.toDouble() ?? 0,
    startsStroke: json['startsStroke'] as bool? ?? false,
  );
  Map<String, dynamic> toJson() => {
    'x': x.clamp(0, 1),
    'y': y.clamp(0, 1),
    'startsStroke': startsStroke,
  };
}

@immutable
class Witness {
  const Witness({
    this.name = '',
    this.address = '',
    this.phoneNumber = '',
    this.passengerOf = 'none',
  });
  final String name;
  final String address;
  final String phoneNumber;
  final String passengerOf;
  factory Witness.fromJson(Map<String, dynamic> json) => Witness(
    name: _text(json['name']),
    address: _text(json['address']),
    phoneNumber: _text(json['phoneNumber']),
    passengerOf: const {'none', 'A', 'B'}.contains(json['passengerOf'])
        ? json['passengerOf'] as String
        : 'none',
  );
  Map<String, dynamic> toJson() => {
    'name': name,
    'address': address,
    'phoneNumber': phoneNumber,
    'passengerOf': passengerOf,
  };
}

@immutable
class OfficialPartyForm {
  const OfficialPartyForm({
    this.driverFirstName = '',
    this.driverLastName = '',
    this.driverFullName = '',
    this.driverAddress = '',
    this.licenseNumber = '',
    this.licenseIssueDate,
    this.insuredFirstName = '',
    this.insuredLastName = '',
    this.insuredAddress = '',
    this.insuredPhoneNumber = '',
    this.insuredProfession = '',
    this.plateNumber = '',
    this.brand = '',
    this.vehicleTypeOrModel = '',
    this.comingFrom = '',
    this.goingTo = '',
    this.companyName = '',
    this.insuranceNumber = '',
    this.agency = '',
    this.insuranceValidFrom,
    this.insuranceValidTo,
    this.circumstanceIds = const [],
    this.initialImpact,
    this.apparentDamage = '',
    this.observations = '',
    this.signature = const [],
    this.owner = const {},
  });
  final String driverFirstName, driverLastName, driverFullName, driverAddress;
  final String licenseNumber;
  final DateTime? licenseIssueDate;
  final String insuredFirstName, insuredLastName, insuredAddress;
  final String insuredPhoneNumber, insuredProfession;
  final String plateNumber, brand, vehicleTypeOrModel, comingFrom, goingTo;
  final String companyName, insuranceNumber, agency;
  final DateTime? insuranceValidFrom, insuranceValidTo;
  final List<String> circumstanceIds;
  final FormPoint? initialImpact;
  final String apparentDamage, observations;
  final List<FormPoint> signature;
  final Map<String, dynamic> owner;

  String get displayDriverName {
    final split = '$driverFirstName $driverLastName'.trim();
    return split.isNotEmpty ? split : driverFullName;
  }

  /// Copies confirmed profile/snapshot values into the canonical official
  /// party without replacing official values the user already edited.
  ///
  /// [insuredPhoneNumber] is deliberately separate from the driver snapshot:
  /// a phone captured with a driving licence is not proof of the insured's
  /// phone number.
  OfficialPartyForm mergeConfirmedSources({
    Map<String, dynamic>? driver,
    Map<String, dynamic>? vehicle,
    Map<String, dynamic>? insurance,
    String? confirmedInsuredPhoneNumber,
  }) {
    String firstText(String current, Iterable<Object?> candidates) {
      if (current.trim().isNotEmpty) return current.trim();
      for (final candidate in candidates) {
        final text = _text(candidate);
        if (text.isNotEmpty) return text;
      }
      return '';
    }

    DateTime? firstDate(DateTime? current, Iterable<Object?> candidates) {
      if (current != null) return current;
      for (final candidate in candidates) {
        final value = _date(candidate);
        if (value != null) return value;
      }
      return null;
    }

    final legacyDriverName = firstText(driverFullName, [driver?['fullName']]);
    final driverParts = _canonicalNameParts(legacyDriverName);
    final insuredName = firstText('', [
      insurance?['insuredFullName'],
      insurance?['policyHolderName'],
    ]);
    final insuredParts = _canonicalNameParts(insuredName);

    return copyWith(
      driverFirstName: firstText(driverFirstName, [
        driver?['firstName'],
        driverParts.$1,
      ]),
      driverLastName: firstText(driverLastName, [
        driver?['lastName'],
        driverParts.$2,
      ]),
      driverFullName: legacyDriverName,
      driverAddress: firstText(driverAddress, [driver?['address']]),
      licenseNumber: firstText(licenseNumber, [driver?['licenseNumber']]),
      licenseIssueDate: firstDate(licenseIssueDate, [
        driver?['licenseIssueDate'],
      ]),
      insuredFirstName: firstText(insuredFirstName, [
        insurance?['insuredFirstName'],
        insuredParts.$1,
      ]),
      insuredLastName: firstText(insuredLastName, [
        insurance?['insuredLastName'],
        insuredParts.$2,
      ]),
      insuredAddress: firstText(insuredAddress, [insurance?['insuredAddress']]),
      insuredPhoneNumber: firstText(insuredPhoneNumber, [
        insurance?['insuredPhoneNumber'],
        insurance?['insuredPhone'],
        insurance?['policyHolderPhone'],
        insurance?['contactPhone'],
        insurance?['phoneNumber'],
        confirmedInsuredPhoneNumber,
      ]),
      plateNumber: firstText(plateNumber, [
        vehicle?['plateNumber'],
        vehicle?['registrationNumber'],
        insurance?['vehicleRegistration'],
      ]),
      brand: firstText(brand, [vehicle?['brand'], insurance?['vehicleMake']]),
      vehicleTypeOrModel: firstText(vehicleTypeOrModel, [
        vehicle?['model'],
        vehicle?['type'],
        insurance?['vehicleModelOrType'],
      ]),
      companyName: firstText(companyName, [insurance?['companyName']]),
      insuranceNumber: firstText(insuranceNumber, [
        insurance?['insuranceNumber'],
        insurance?['contractNumber'],
      ]),
      agency: firstText(agency, [insurance?['agency']]),
      insuranceValidFrom: firstDate(insuranceValidFrom, [
        insurance?['validFrom'],
        insurance?['startDate'],
      ]),
      insuranceValidTo: firstDate(insuranceValidTo, [
        insurance?['validTo'],
        insurance?['endDate'],
      ]),
    );
  }

  OfficialPartyForm copyWith({
    String? driverFirstName,
    String? driverLastName,
    String? driverFullName,
    String? driverAddress,
    String? licenseNumber,
    Object? licenseIssueDate = _unset,
    String? insuredFirstName,
    String? insuredLastName,
    String? insuredAddress,
    String? insuredPhoneNumber,
    String? insuredProfession,
    String? plateNumber,
    String? brand,
    String? vehicleTypeOrModel,
    String? comingFrom,
    String? goingTo,
    String? companyName,
    String? insuranceNumber,
    String? agency,
    Object? insuranceValidFrom = _unset,
    Object? insuranceValidTo = _unset,
    List<String>? circumstanceIds,
    Object? initialImpact = _unset,
    String? apparentDamage,
    String? observations,
    List<FormPoint>? signature,
    Map<String, dynamic>? owner,
  }) => OfficialPartyForm(
    driverFirstName: driverFirstName ?? this.driverFirstName,
    driverLastName: driverLastName ?? this.driverLastName,
    driverFullName: driverFullName ?? this.driverFullName,
    driverAddress: driverAddress ?? this.driverAddress,
    licenseNumber: licenseNumber ?? this.licenseNumber,
    licenseIssueDate: identical(licenseIssueDate, _unset)
        ? this.licenseIssueDate
        : licenseIssueDate as DateTime?,
    insuredFirstName: insuredFirstName ?? this.insuredFirstName,
    insuredLastName: insuredLastName ?? this.insuredLastName,
    insuredAddress: insuredAddress ?? this.insuredAddress,
    insuredPhoneNumber: insuredPhoneNumber ?? this.insuredPhoneNumber,
    insuredProfession: insuredProfession ?? this.insuredProfession,
    plateNumber: plateNumber ?? this.plateNumber,
    brand: brand ?? this.brand,
    vehicleTypeOrModel: vehicleTypeOrModel ?? this.vehicleTypeOrModel,
    comingFrom: comingFrom ?? this.comingFrom,
    goingTo: goingTo ?? this.goingTo,
    companyName: companyName ?? this.companyName,
    insuranceNumber: insuranceNumber ?? this.insuranceNumber,
    agency: agency ?? this.agency,
    insuranceValidFrom: identical(insuranceValidFrom, _unset)
        ? this.insuranceValidFrom
        : insuranceValidFrom as DateTime?,
    insuranceValidTo: identical(insuranceValidTo, _unset)
        ? this.insuranceValidTo
        : insuranceValidTo as DateTime?,
    circumstanceIds: List.unmodifiable(circumstanceIds ?? this.circumstanceIds),
    initialImpact: identical(initialImpact, _unset)
        ? this.initialImpact
        : initialImpact as FormPoint?,
    apparentDamage: apparentDamage ?? this.apparentDamage,
    observations: observations ?? this.observations,
    signature: List.unmodifiable(signature ?? this.signature),
    owner: Map.unmodifiable(owner ?? this.owner),
  );

  factory OfficialPartyForm.fromJson(Map<String, dynamic> json) {
    final rawIds = json['circumstanceIds'] as List<dynamic>? ?? const [];
    final impact = _map(
      json['initialImpact'] ??
          json['impactPoint'] ??
          json['pointOfImpact'] ??
          json['pointDeChoc'],
    );
    return OfficialPartyForm(
      driverFirstName: _text(json['driverFirstName'] ?? json['firstName']),
      driverLastName: _text(json['driverLastName'] ?? json['lastName']),
      driverFullName: _text(json['driverFullName'] ?? json['fullName']),
      driverAddress: _text(json['driverAddress'] ?? json['address']),
      licenseNumber: _text(json['licenseNumber']),
      licenseIssueDate: _date(json['licenseIssueDate']),
      insuredFirstName: _text(json['insuredFirstName']),
      insuredLastName: _text(json['insuredLastName']),
      insuredAddress: _text(json['insuredAddress']),
      insuredPhoneNumber: _text(
        json['insuredPhoneNumber'] ??
            json['insuredPhone'] ??
            json['policyHolderPhone'] ??
            json['contactPhone'] ??
            json['phoneNumber'],
      ),
      insuredProfession: _text(json['insuredProfession']),
      plateNumber: _text(json['plateNumber']),
      brand: _text(json['brand']),
      vehicleTypeOrModel: _text(json['vehicleTypeOrModel'] ?? json['model']),
      comingFrom: _text(json['comingFrom']),
      goingTo: _text(json['goingTo']),
      companyName: _text(json['companyName']),
      insuranceNumber: _text(json['insuranceNumber'] ?? json['contractNumber']),
      agency: _text(json['agency']),
      insuranceValidFrom: _date(
        json['insuranceValidFrom'] ?? json['validFrom'],
      ),
      insuranceValidTo: _date(json['insuranceValidTo'] ?? json['validTo']),
      circumstanceIds: List.unmodifiable(
        rawIds.map((e) => e.toString()).where(officialCircumstanceIds.contains),
      ),
      initialImpact: impact == null ? null : FormPoint.fromJson(impact),
      apparentDamage: _text(json['apparentDamage']),
      observations: _text(json['observations']),
      signature: _points(json['signature']),
      owner: Map.unmodifiable(_map(json['owner']) ?? const {}),
    );
  }

  Map<String, dynamic> toJson() => {
    'driverFirstName': driverFirstName,
    'driverLastName': driverLastName,
    'driverFullName': driverFullName,
    'driverAddress': driverAddress,
    'licenseNumber': licenseNumber,
    'licenseIssueDate': licenseIssueDate?.toIso8601String(),
    'insuredFirstName': insuredFirstName,
    'insuredLastName': insuredLastName,
    'insuredAddress': insuredAddress,
    'insuredPhoneNumber': insuredPhoneNumber,
    'insuredProfession': insuredProfession,
    'plateNumber': plateNumber,
    'brand': brand,
    'vehicleTypeOrModel': vehicleTypeOrModel,
    'model': vehicleTypeOrModel,
    'comingFrom': comingFrom,
    'goingTo': goingTo,
    'companyName': companyName,
    'insuranceNumber': insuranceNumber,
    'contractNumber': insuranceNumber,
    'agency': agency,
    'insuranceValidFrom': insuranceValidFrom?.toIso8601String(),
    'insuranceValidTo': insuranceValidTo?.toIso8601String(),
    'circumstanceIds': List<String>.from(circumstanceIds),
    'initialImpact': initialImpact?.toJson(),
    'apparentDamage': apparentDamage,
    'observations': observations,
    'signature': signature.map((e) => e.toJson()).toList(),
    'owner': Map<String, dynamic>.from(owner),
  };
}

@immutable
class ComplementaryDeclaration {
  const ComplementaryDeclaration({
    this.detailedAccidentCircumstances = '',
    this.injuredPeople = const [],
    this.otherMaterialDamageDetails = '',
    this.policeIntervened = false,
    this.hasGardeNationaleReport = false,
    this.hasPoliceReport = false,
    this.authorityStation = '',
    this.authorityType = '',
    this.reportNumber = '',
    this.isHabitualDriver,
    this.driverDateOfBirth,
    this.isEmployeeOfInsured,
    this.driverCapacity = '',
    this.usualGarage = '',
    this.tripPurpose = '',
    this.expertiseGarage = '',
    this.expertiseAvailableAt,
    this.expertisePhone = '',
    this.isStolenVehicle = false,
    this.isPledgedVehicle = false,
    this.creditorOrganization = '',
    this.isHeavyVehicle = false,
    this.loadedWeight = '',
    this.collidedWithOtherVehicle = false,
    this.otherVehicleRegistration = '',
    this.specialVehicleDetails = '',
    this.specialInsuranceCompany = '',
    this.specialInsurancePolicy = '',
    this.otherDamageOwnerName = '',
    this.otherDamageOwnerAddress = '',
    this.declarationPlace = '',
    this.declarationDate,
    this.insuredSignature = const [],
    this.habitualDriverDetails = const {},
    this.expertiseDetails = const {},
  });
  final String detailedAccidentCircumstances;
  final List<Map<String, dynamic>> injuredPeople;
  final String otherMaterialDamageDetails;
  final bool policeIntervened;
  final bool hasGardeNationaleReport, hasPoliceReport;
  final String authorityStation;
  final String authorityType, reportNumber;
  final bool? isHabitualDriver, isEmployeeOfInsured;
  final DateTime? driverDateOfBirth;
  final String driverCapacity;
  final String usualGarage, tripPurpose, expertiseGarage, expertisePhone;
  final DateTime? expertiseAvailableAt;
  final bool isStolenVehicle, isPledgedVehicle, isHeavyVehicle;
  final bool collidedWithOtherVehicle;
  final String creditorOrganization, loadedWeight, otherVehicleRegistration;
  final String specialVehicleDetails, specialInsuranceCompany;
  final String specialInsurancePolicy;
  final String otherDamageOwnerName, otherDamageOwnerAddress;
  final String declarationPlace;
  final DateTime? declarationDate;
  final List<FormPoint> insuredSignature;
  final Map<String, dynamic> habitualDriverDetails, expertiseDetails;
  factory ComplementaryDeclaration.fromJson(
    Map<String, dynamic> json,
  ) => ComplementaryDeclaration(
    detailedAccidentCircumstances: _text(
      json['detailedAccidentCircumstances'] ?? json['accidentDescription'],
    ),
    injuredPeople: List.unmodifiable(
      (json['injuredPeople'] as List<dynamic>? ?? const [])
          .map(_map)
          .whereType<Map<String, dynamic>>(),
    ),
    otherMaterialDamageDetails: _text(json['otherMaterialDamageDetails']),
    policeIntervened:
        json['policeIntervened'] as bool? ??
        (json['hasGardeNationaleReport'] as bool? ?? false) ||
            (json['hasPoliceReport'] as bool? ?? false),
    hasGardeNationaleReport: json['hasGardeNationaleReport'] as bool? ?? false,
    hasPoliceReport: json['hasPoliceReport'] as bool? ?? false,
    authorityStation: _text(json['authorityStation'] ?? json['authorityType']),
    authorityType: _text(json['authorityType'] ?? json['authorityStation']),
    reportNumber: _text(json['reportNumber']),
    isHabitualDriver: json['isHabitualDriver'] as bool?,
    driverDateOfBirth: _date(json['driverDateOfBirth']),
    isEmployeeOfInsured: json['isEmployeeOfInsured'] as bool?,
    driverCapacity: _text(json['driverCapacity']),
    usualGarage: _text(json['usualGarage']),
    tripPurpose: _text(json['tripPurpose']),
    expertiseGarage: _text(json['expertiseGarage']),
    expertiseAvailableAt: _date(json['expertiseAvailableAt']),
    expertisePhone: _text(json['expertisePhone']),
    isStolenVehicle: json['isStolenVehicle'] as bool? ?? false,
    isPledgedVehicle: json['isPledgedVehicle'] as bool? ?? false,
    creditorOrganization: _text(json['creditorOrganization']),
    isHeavyVehicle: json['isHeavyVehicle'] as bool? ?? false,
    loadedWeight: _text(json['loadedWeight']),
    collidedWithOtherVehicle:
        json['collidedWithOtherVehicle'] as bool? ?? false,
    otherVehicleRegistration: _text(json['otherVehicleRegistration']),
    specialVehicleDetails: _text(json['specialVehicleDetails']),
    specialInsuranceCompany: _text(json['specialInsuranceCompany']),
    specialInsurancePolicy: _text(json['specialInsurancePolicy']),
    otherDamageOwnerName: _text(json['otherDamageOwnerName']),
    otherDamageOwnerAddress: _text(json['otherDamageOwnerAddress']),
    declarationPlace: _text(json['declarationPlace']),
    declarationDate: _date(json['declarationDate']),
    insuredSignature: _points(json['insuredSignature']),
    habitualDriverDetails: Map.unmodifiable(
      _map(json['habitualDriverDetails']) ?? const {},
    ),
    expertiseDetails: Map.unmodifiable(
      _map(json['expertiseDetails']) ?? const {},
    ),
  );
  Map<String, dynamic> toJson() => {
    'detailedAccidentCircumstances': detailedAccidentCircumstances,
    'injuredPeople': injuredPeople.map(Map<String, dynamic>.from).toList(),
    'otherMaterialDamageDetails': otherMaterialDamageDetails,
    'policeIntervened': policeIntervened,
    'hasGardeNationaleReport': hasGardeNationaleReport,
    'hasPoliceReport': hasPoliceReport,
    'authorityStation': authorityStation,
    'authorityType': authorityType,
    'reportNumber': reportNumber,
    'isHabitualDriver': isHabitualDriver,
    'driverDateOfBirth': driverDateOfBirth?.toIso8601String(),
    'isEmployeeOfInsured': isEmployeeOfInsured,
    'driverCapacity': driverCapacity,
    'usualGarage': usualGarage,
    'tripPurpose': tripPurpose,
    'expertiseGarage': expertiseGarage,
    'expertiseAvailableAt': expertiseAvailableAt?.toIso8601String(),
    'expertisePhone': expertisePhone,
    'isStolenVehicle': isStolenVehicle,
    'isPledgedVehicle': isPledgedVehicle,
    'creditorOrganization': creditorOrganization,
    'isHeavyVehicle': isHeavyVehicle,
    'loadedWeight': loadedWeight,
    'collidedWithOtherVehicle': collidedWithOtherVehicle,
    'otherVehicleRegistration': otherVehicleRegistration,
    'specialVehicleDetails': specialVehicleDetails,
    'specialInsuranceCompany': specialInsuranceCompany,
    'specialInsurancePolicy': specialInsurancePolicy,
    'otherDamageOwnerName': otherDamageOwnerName,
    'otherDamageOwnerAddress': otherDamageOwnerAddress,
    'declarationPlace': declarationPlace,
    'declarationDate': declarationDate?.toIso8601String(),
    'insuredSignature': insuredSignature.map((e) => e.toJson()).toList(),
    'habitualDriverDetails': Map<String, dynamic>.from(habitualDriverDetails),
    'expertiseDetails': Map<String, dynamic>.from(expertiseDetails),
  };
}

@immutable
class OfficialConstatForm {
  const OfficialConstatForm({
    this.hasInjuries = false,
    this.hasOtherMaterialDamage = false,
    this.witnesses = const [],
    this.partyA = const OfficialPartyForm(),
    this.partyB = const OfficialPartyForm(),
    this.sketch = const [],
    this.reconstruction,
    this.complementary = const ComplementaryDeclaration(),
    this.schemaVersion = 1,
  });
  final bool hasInjuries, hasOtherMaterialDamage;
  final List<Witness> witnesses;
  final OfficialPartyForm partyA, partyB;
  final List<FormPoint> sketch;
  final ReconstructionScene? reconstruction;

  bool get hasThirdParty =>
      partyB.insuranceNumber.trim().isNotEmpty ||
      partyB.companyName.trim().isNotEmpty ||
      partyB.plateNumber.trim().isNotEmpty;

  String? get reconstructionError {
    final scene = reconstruction;
    if (scene != null) {
      return scene.validationError(withThirdParty: hasThirdParty) ??
          (scene.validated ? null : 'Validez la reconstitution.');
    }
    if (partyA.initialImpact == null || sketch.isEmpty) {
      return 'Ajoutez et validez la reconstitution de l’accident.';
    }
    return null;
  }

  final ComplementaryDeclaration complementary;
  final int schemaVersion;

  List<String> validationErrors({
    DateTime? accidentDateTime,
    String? location,
  }) {
    final errors = <String>[];
    if (accidentDateTime == null) errors.add("Date et heure de l'accident");
    if (accidentDateTime != null &&
        accidentDateTime.isAfter(
          DateTime.now().add(const Duration(minutes: 5)),
        )) {
      errors.add("Date de l'accident dans le futur");
    }
    if (location?.trim().isEmpty ?? true) errors.add("Lieu de l'accident");
    final a = partyA;
    if (a.driverFirstName.trim().isEmpty) errors.add('Prénom conducteur A');
    if (a.driverLastName.trim().isEmpty) errors.add('Nom conducteur A');
    if (a.licenseNumber.trim().isEmpty) errors.add('Permis conducteur A');
    if (a.licenseIssueDate == null) {
      errors.add('Date de délivrance du permis A');
    }
    if (a.insuredFirstName.trim().isEmpty || a.insuredLastName.trim().isEmpty) {
      errors.add('Identité assuré A');
    }
    if (a.insuredPhoneNumber.trim().length < 6) {
      errors.add('Téléphone assuré A');
    }
    if (a.plateNumber.trim().isEmpty) errors.add('Immatriculation A');
    if (a.brand.trim().isEmpty || a.vehicleTypeOrModel.trim().isEmpty) {
      errors.add('Marque/type véhicule A');
    }
    if (a.companyName.trim().isEmpty || a.insuranceNumber.trim().isEmpty) {
      errors.add('Assurance A');
    }
    if (a.insuranceValidFrom == null || a.insuranceValidTo == null) {
      errors.add("Validité de l'assurance A");
    }
    if (a.insuranceValidFrom != null &&
        a.insuranceValidTo != null &&
        a.insuranceValidFrom!.isAfter(a.insuranceValidTo!)) {
      errors.add("Dates d'assurance A invalides");
    }
    if (a.initialImpact == null) errors.add('Point de choc A');
    if (sketch.isEmpty) errors.add("Croquis de l'accident");
    final sceneError = reconstruction == null ? null : reconstructionError;
    if (sceneError != null) errors.add(sceneError);
    if (a.signature.isEmpty) errors.add('Signature A');
    if (hasInjuries && complementary.injuredPeople.isEmpty) {
      errors.add('Détails des blessés');
    }
    if (hasOtherMaterialDamage &&
        complementary.otherMaterialDamageDetails.trim().isEmpty) {
      errors.add('Détails des autres dégâts');
    }
    if (complementary.policeIntervened &&
        (complementary.authorityStation.trim().isEmpty ||
            complementary.reportNumber.trim().isEmpty)) {
      errors.add("Références de l'autorité");
    }
    return errors;
  }

  OfficialConstatForm copyWith({
    bool? hasInjuries,
    bool? hasOtherMaterialDamage,
    List<Witness>? witnesses,
    OfficialPartyForm? partyA,
    OfficialPartyForm? partyB,
    List<FormPoint>? sketch,
    ReconstructionScene? reconstruction,
    ComplementaryDeclaration? complementary,
  }) => OfficialConstatForm(
    hasInjuries: hasInjuries ?? this.hasInjuries,
    hasOtherMaterialDamage:
        hasOtherMaterialDamage ?? this.hasOtherMaterialDamage,
    witnesses: List.unmodifiable(witnesses ?? this.witnesses),
    partyA: partyA ?? this.partyA,
    partyB: partyB ?? this.partyB,
    sketch: List.unmodifiable(sketch ?? this.sketch),
    reconstruction: reconstruction ?? this.reconstruction,
    complementary: complementary ?? this.complementary,
    schemaVersion: schemaVersion,
  );
  factory OfficialConstatForm.fromJson(Map<String, dynamic> json) =>
      OfficialConstatForm(
        hasInjuries: json['hasInjuries'] as bool? ?? false,
        hasOtherMaterialDamage:
            json['hasOtherMaterialDamage'] as bool? ?? false,
        witnesses: List.unmodifiable(
          (json['witnesses'] as List<dynamic>? ?? const [])
              .map(_map)
              .whereType<Map<String, dynamic>>()
              .map(Witness.fromJson),
        ),
        partyA: OfficialPartyForm.fromJson(_map(json['partyA']) ?? const {}),
        partyB: OfficialPartyForm.fromJson(_map(json['partyB']) ?? const {}),
        sketch: _points(json['sketch']),
        reconstruction: ReconstructionScene.tryFromJson(json['reconstruction']),
        complementary: ComplementaryDeclaration.fromJson(
          _map(json['complementary']) ?? const {},
        ),
        schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      );
  Map<String, dynamic> toJson({bool includeReconstruction = true}) => {
    'hasInjuries': hasInjuries,
    'hasOtherMaterialDamage': hasOtherMaterialDamage,
    'witnesses': witnesses.map((e) => e.toJson()).toList(),
    'partyA': partyA.toJson(),
    'partyB': partyB.toJson(),
    'sketch': sketch.map((e) => e.toJson()).toList(),
    if (includeReconstruction && reconstruction != null)
      'reconstruction': reconstruction!.toJson(),
    'complementary': complementary.toJson(),
    'schemaVersion': schemaVersion,
  };
}

const Object _unset = Object();

(String, String) _canonicalNameParts(String value) {
  final parts = value
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length < 2) return (parts.firstOrNull ?? '', '');
  return (parts.sublist(0, parts.length - 1).join(' '), parts.last);
}

String _text(Object? value) => value?.toString().trim() ?? '';
DateTime? _date(Object? value) => value is DateTime
    ? value
    : value == null
    ? null
    : DateTime.tryParse(value.toString());
Map<String, dynamic>? _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;
List<FormPoint> _points(Object? value) => List.unmodifiable(
  (value as List<dynamic>? ?? const [])
      .map(_map)
      .whereType<Map<String, dynamic>>()
      .map(FormPoint.fromJson),
);
