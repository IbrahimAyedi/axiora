import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _section(String source, String start, String end) {
  final startIndex = source.indexOf(start);
  expect(startIndex, isNonNegative, reason: 'Missing start marker: $start');
  final endIndex = source.indexOf(end, startIndex + start.length);
  expect(endIndex, isNonNegative, reason: 'Missing end marker: $end');
  return source.substring(startIndex, endIndex);
}

void main() {
  const visibleKeys = <String>[
    'contractNumber',
    'companyName',
    'insuredFullName',
    'startDate',
    'endDate',
  ];
  const hiddenKeys = <String>[
    'insuredAddress',
    'attestationNumber',
    'companyCode',
    'intermediaryNumber',
    'classNumber',
    'issueDate',
    'issueTime',
    'issuePlace',
    'agency',
    'fiscalPower',
    'engineCapacity',
    'usage',
    'assistanceName',
    'assistancePhone',
    'assistanceWhatsapp',
    'remarks',
    'contractType',
    'vehicleMake',
    'vehicleModelOrType',
    'vehicleRegistration',
  ];

  test('scan verification renders five focused policy fields', () {
    final source = File(
      'lib/features/assurance/presentation/screens/assurance_result_screen.dart',
    ).readAsStringSync();
    final form = _section(
      source,
      "title: 'Informations principales'",
      "title: 'Comparaison avec la carte grise'",
    );

    for (final key in visibleKeys) {
      expect(form, contains("'$key'"), reason: '$key must stay visible');
    }
    for (final key in hiddenKeys) {
      expect(form, isNot(contains("'$key'")), reason: '$key must stay hidden');
    }
    expect(RegExp(r'\b_input\(').allMatches(form), hasLength(5));
  });

  test('vehicle fields remain in OCR review state for persistence', () {
    final resultSource = File(
      'lib/features/assurance/presentation/screens/assurance_result_screen.dart',
    ).readAsStringSync();
    final mapperSource = File(
      'lib/core/services/insurance_confirmation_mapper.dart',
    ).readAsStringSync();

    for (final key in const <String>[
      'vehicleMake',
      'vehicleModelOrType',
      'vehicleRegistration',
    ]) {
      expect(resultSource, contains("'$key'"));
      expect(mapperSource, contains("value('$key')"));
    }
    expect(resultSource, contains("_vinKey = 'vehicleSerialNumber'"));
    expect(mapperSource, contains("value('vehicleSerialNumber')"));
  });

  test('constat insurance omits the address while keeping it in storage', () {
    final profile = File(
      'lib/features/profile/presentation/screens/insurance_profile_screen.dart',
    ).readAsStringSync();
    final profileForm = _section(
      profile,
      "title: 'Profil assurance'",
      'label: _saving',
    );
    expect(profile, isNot(contains('_insuredAddressController')));
    expect(profile, isNot(contains("'insuredAddress':")));
    expect(profileForm, contains('_startDateController'));
    expect(profileForm, contains('_endDateController'));
    expect(profileForm, isNot(contains('_agencyController')));
    expect(profileForm, isNot(contains('_contractTypeController')));
    expect(profileForm, isNot(contains('_usageController')));

    final constat = File(
      'lib/features/constat/presentation/screens/insurance_info_screen.dart',
    ).readAsStringSync();
    final constatForm = _section(
      constat,
      "title: 'Mon assurance'",
      "title: 'Actions'",
    );
    for (final controller in const <String>[
      '_insuranceNumberController',
      '_companyNameController',
      '_policyHolderNameController',
      '_startDateController',
      '_endDateController',
      '_partyBInsuranceNumberController',
      '_partyBCompanyNameController',
      '_partyBPolicyHolderNameController',
      '_partyBStartDateController',
      '_partyBEndDateController',
    ]) {
      expect(constatForm, contains(controller));
    }
    expect(constatForm, isNot(contains('_policyTypeController')));
    expect(constatForm, isNot(contains('_partyBPolicyTypeController')));
    expect(constatForm, isNot(contains('InsuredAddressController')));
    expect(constatForm, isNot(contains('_insuredAddressController')));
    expect(
      constat,
      contains('insuredAddress: _insuredAddressController.text.trim()'),
    );
  });

  test('agency is hidden while insured phone remains in official flows', () {
    final partyB = File(
      'lib/features/history/presentation/screens/party_b_info_screen.dart',
    ).readAsStringSync();
    final partyBInsurance = _section(
      partyB,
      "title: 'Informations d’assurance'",
      "title: 'Circonstances du véhicule B'",
    );
    expect(partyBInsurance, isNot(contains("label: 'Agency'")));
    expect(partyBInsurance, isNot(contains("label: 'Insured address'")));
    expect(partyB, contains("label: 'Téléphone de l’assuré'"));

    final official = File(
      'lib/features/constat/presentation/screens/official_form_screen.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final officialInsurance = _section(
      official,
      "title: const Text('Véhicule et assurance')",
      "title: Text('Circonstances (",
    );
    expect(officialInsurance, isNot(contains("_field(c.agency, 'Agence')")));
    expect(official, contains('_field(\n                c.insuredPhone,'));
    expect(official, contains('insuredPhoneNumber: insuredPhone.text.trim()'));
  });
}
