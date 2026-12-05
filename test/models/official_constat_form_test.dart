import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';

void main() {
  final now = DateTime(2026, 10, 20, 10);

  Constat constat({OfficialConstatForm form = const OfficialConstatForm()}) =>
      Constat(
        id: 'c1',
        userId: 'u1',
        referenceNumber: 'AX-1',
        status: ConstatStatus.draft,
        photoScanIds: const [],
        supportingDocumentScanIds: const [],
        isAutoFilled: false,
        createdAt: now,
        updatedAt: now,
        officialForm: form,
      );

  OfficialPartyForm party(String suffix) => OfficialPartyForm(
    driverFirstName: 'First$suffix',
    driverLastName: 'Last$suffix',
    driverFullName: 'Legacy $suffix',
    driverAddress: 'Address $suffix',
    licenseNumber: 'LIC$suffix',
    licenseIssueDate: DateTime(2020, 1, 1),
    insuredFirstName: 'InsuredFirst$suffix',
    insuredLastName: 'InsuredLast$suffix',
    insuredAddress: 'Insured address $suffix',
    insuredPhoneNumber: '22123456$suffix',
    insuredProfession: 'Engineer',
    plateNumber: 'PLATE$suffix',
    brand: 'Brand$suffix',
    vehicleTypeOrModel: 'Model$suffix',
    comingFrom: 'North',
    goingTo: 'South',
    companyName: 'Insurer$suffix',
    insuranceNumber: 'POL$suffix',
    agency: 'Agency$suffix',
    insuranceValidFrom: DateTime(2026, 1, 1),
    insuranceValidTo: DateTime(2026, 12, 31),
    circumstanceIds: const ['PARKED', 'TURNING_LEFT'],
    initialImpact: const FormPoint(x: .2, y: .7),
    apparentDamage: 'Door $suffix',
    observations: 'Observation $suffix',
    signature: const [FormPoint(x: .1, y: .1, startsStroke: true)],
    owner: {'fullName': 'Owner $suffix'},
  );

  test('legacy Constat JSON loads with safe official defaults', () {
    final legacy = constat().toJson()..remove('officialForm');
    final loaded = Constat.fromJson(legacy);
    expect(loaded.officialForm.witnesses, isEmpty);
    expect(loaded.officialForm.partyA.signature, isEmpty);
  });

  test('new Constat JSON round-trips every official section', () {
    final form = OfficialConstatForm(
      hasInjuries: true,
      hasOtherMaterialDamage: true,
      witnesses: const [
        Witness(
          name: 'Witness',
          address: 'Tunis',
          phoneNumber: '20111222',
          passengerOf: 'A',
        ),
      ],
      partyA: party('A'),
      partyB: party('B'),
      sketch: const [FormPoint(x: .3, y: .4, startsStroke: true)],
      complementary: const ComplementaryDeclaration(
        detailedAccidentCircumstances: 'Detailed account',
        injuredPeople: [
          {'name': 'Person'},
        ],
        otherMaterialDamageDetails: 'Fence',
        policeIntervened: true,
        authorityType: 'Police',
        reportNumber: 'PV-7',
        habitualDriverDetails: {'name': 'Habitual'},
        expertiseDetails: {'place': 'Garage'},
      ),
    );
    final loaded = Constat.fromJson(constat(form: form).toJson()).officialForm;
    expect(loaded.hasInjuries, isTrue);
    expect(loaded.hasOtherMaterialDamage, isTrue);
    expect(loaded.witnesses.single.passengerOf, 'A');
    expect(loaded.partyA.insuredPhoneNumber, '22123456A');
    expect(loaded.partyB.owner['fullName'], 'Owner B');
    expect(loaded.sketch, hasLength(1));
    expect(loaded.complementary.reportNumber, 'PV-7');
    expect(loaded.complementary.habitualDriverDetails, isNotEmpty);
    expect(loaded.complementary.expertiseDetails, isNotEmpty);
  });

  test('legacy driver fullName renders without destructive split', () {
    final value = OfficialPartyForm.fromJson({'fullName': 'One Legacy Name'});
    expect(value.displayDriverName, 'One Legacy Name');
    expect(value.driverFirstName, isEmpty);
    expect(value.driverLastName, isEmpty);
  });

  test('new firstName and lastName persist and drive display name', () {
    final loaded = OfficialPartyForm.fromJson(party('A').toJson());
    expect(loaded.driverFirstName, 'FirstA');
    expect(loaded.driverLastName, 'LastA');
    expect(loaded.displayDriverName, 'FirstA LastA');
  });

  test('permis-shaped driver data does not populate insured phone', () {
    final value = OfficialPartyForm.fromJson({
      'fullName': 'Driver',
      'licenseNumber': 'L1',
      'nationalId': 'CIN1',
    });
    expect(value.insuredPhoneNumber, isEmpty);
  });

  test('legacy driver phone reads only as compatibility fallback', () {
    final value = OfficialPartyForm.fromJson({'phoneNumber': '22000000'});
    expect(value.insuredPhoneNumber, '22000000');
  });

  test('insured phone aliases hydrate only through insured sources', () {
    final value = const OfficialPartyForm().mergeConfirmedSources(
      driver: {'phoneNumber': 'PERMIS-NOT-A-PHONE-SOURCE'},
      insurance: {'policyHolderPhone': '22123456'},
    );
    expect(value.insuredPhoneNumber, '22123456');
  });

  test('legacy official aliases migrate date phone and Party A impact', () {
    final json = constat().toJson()
      ..remove('accidentDateTime')
      ..['dateTime'] = '2026-10-20T10:00:00.000'
      ..['driverSnapshot'] = {'phoneNumber': '20111222'}
      ..['officialForm'] = {
        'partyA': {
          'impactPoint': {'x': .25, 'y': .75},
        },
        'partyB': {
          'pointDeChoc': {'x': .8, 'y': .2},
        },
      };
    final loaded = Constat.fromJson(json);
    expect(loaded.accidentDateTime, DateTime(2026, 10, 20, 10));
    expect(loaded.officialForm.partyA.insuredPhoneNumber, '20111222');
    expect(loaded.officialForm.partyA.initialImpact!.x, .25);
    expect(loaded.officialForm.partyB.initialImpact!.x, .8);
  });

  test('submission payload retains the three official blocker values', () {
    final value = constat(
      form: OfficialConstatForm(
        partyA: const OfficialPartyForm(
          insuredPhoneNumber: '20111222',
          initialImpact: FormPoint(x: .3, y: .6),
        ),
      ),
    ).copyWith(accidentDateTime: now, accidentLocation: 'Tunis');
    final payload = value.toJson();
    expect(payload['accidentDateTime'], now.toIso8601String());
    final official = payload['officialForm'] as Map<String, dynamic>;
    final partyAJson = official['partyA'] as Map<String, dynamic>;
    expect(partyAJson['insuredPhoneNumber'], '20111222');
    expect(partyAJson['initialImpact'], {
      'x': .3,
      'y': .6,
      'startsStroke': false,
    });
    final errors = value.officialForm.validationErrors(
      accidentDateTime: value.accidentDateTime,
      location: value.accidentLocation,
    );
    expect(errors, isNot(contains("Date et heure de l'accident")));
    expect(errors, isNot(contains('T\u00e9l\u00e9phone assur\u00e9 A')));
    expect(errors, isNot(contains('Point de choc A')));
  });

  test('driver insured and owner identities remain independent', () {
    final value = party('A');
    expect(value.displayDriverName, isNot(contains('Insured')));
    expect(value.owner['fullName'], isNot(value.displayDriverName));
    expect(value.insuredFirstName, isNot(value.driverFirstName));
  });

  test('insurance aliases and vehicle model alias round-trip', () {
    final value = OfficialPartyForm.fromJson({
      'contractNumber': 'CN-1',
      'model': 'Sedan',
      'validFrom': '2026-01-01',
      'validTo': '2026-12-31',
      'agency': 'A1',
    });
    expect(value.insuranceNumber, 'CN-1');
    expect(value.vehicleTypeOrModel, 'Sedan');
    expect(value.agency, 'A1');
    expect(value.insuranceValidFrom, DateTime(2026, 1, 1));
    expect(value.toJson()['contractNumber'], 'CN-1');
  });

  test('Party A and Party B values and mutable selections are isolated', () {
    final a = party('A');
    final b = party('B');
    final form = OfficialConstatForm(partyA: a, partyB: b);
    final changedA = form.copyWith(
      partyA: a.copyWith(circumstanceIds: const ['REVERSING']),
    );
    expect(changedA.partyA.plateNumber, 'PLATEA');
    expect(changedA.partyB.plateNumber, 'PLATEB');
    expect(changedA.partyA.circumstanceIds, ['REVERSING']);
    expect(changedA.partyB.circumstanceIds, ['PARKED', 'TURNING_LEFT']);
  });

  test('all 17 official circumstance IDs serialize in stable order', () {
    final value = party('A').copyWith(circumstanceIds: officialCircumstanceIds);
    final loaded = OfficialPartyForm.fromJson(value.toJson());
    expect(loaded.circumstanceIds, officialCircumstanceIds);
    expect(loaded.circumstanceIds, hasLength(17));
  });

  test('unknown circumstance IDs are discarded safely', () {
    final value = OfficialPartyForm.fromJson({
      'circumstanceIds': ['PARKED', 'NOT_OFFICIAL'],
    });
    expect(value.circumstanceIds, ['PARKED']);
  });

  test(
    'impact damage observations sketch and signatures persist separately',
    () {
      final form = OfficialConstatForm(
        partyA: party('A'),
        partyB: party('B'),
        sketch: const [FormPoint(x: .5, y: .5)],
      );
      final loaded = OfficialConstatForm.fromJson(form.toJson());
      expect(loaded.partyA.initialImpact!.x, .2);
      expect(loaded.partyB.initialImpact!.x, .2);
      expect(loaded.partyA.apparentDamage, 'Door A');
      expect(loaded.partyB.observations, 'Observation B');
      expect(loaded.partyA.signature, hasLength(1));
      expect(loaded.partyB.signature, hasLength(1));
      expect(loaded.sketch, hasLength(1));
    },
  );

  test('Party B legacy signature snapshot bridges into canonical form', () {
    final json = constat().toJson()
      ..['partyBDriverSnapshot'] = {
        'fullName': 'Party B',
        'signature': [
          {'x': .4, 'y': .6, 'startsStroke': true},
        ],
      };
    final loaded = Constat.fromJson(json);
    expect(loaded.officialForm.partyB.signature, hasLength(1));
  });

  test('Party B remote canonical snapshot restores every side field', () {
    final json = constat(form: OfficialConstatForm(partyA: party('A'))).toJson()
      ..['partyBDriverSnapshot'] = {
        'fullName': 'Legacy Party B',
        'officialParty': party('B').toJson(),
      };
    final loaded = Constat.fromJson(json);
    expect(loaded.officialForm.partyA.plateNumber, 'PLATEA');
    expect(loaded.officialForm.partyB.displayDriverName, 'FirstB LastB');
    expect(loaded.officialForm.partyB.insuredFirstName, 'InsuredFirstB');
    expect(loaded.officialForm.partyB.insuredProfession, 'Engineer');
    expect(loaded.officialForm.partyB.plateNumber, 'PLATEB');
    expect(loaded.officialForm.partyB.companyName, 'InsurerB');
    expect(loaded.officialForm.partyB.circumstanceIds, hasLength(2));
    expect(loaded.officialForm.partyB.initialImpact, isNotNull);
    expect(loaded.officialForm.partyB.apparentDamage, 'Door B');
    expect(loaded.officialForm.partyB.observations, 'Observation B');
    expect(loaded.officialForm.partyB.signature, hasLength(1));
  });

  test('structured page-2 declaration safely round-trips', () {
    final declaration = ComplementaryDeclaration(
      detailedAccidentCircumstances: 'Wet road at junction',
      injuredPeople: const [
        {
          'firstName': 'Injured',
          'lastName': 'Person',
          'age': '34',
          'address': 'Tunis',
          'profession': 'Teacher',
          'relationshipToInsured': 'Passenger',
          'isEmployeeOfInsured': false,
          'injuryDetails': 'Arm',
          'position': 'Front passenger',
          'careFacility': 'Hospital',
        },
      ],
      otherMaterialDamageDetails: 'Wall',
      policeIntervened: true,
      hasPoliceReport: true,
      authorityStation: 'Central station',
      reportNumber: 'PV-42',
      isHabitualDriver: false,
      driverDateOfBirth: DateTime(1990, 2, 3),
      isEmployeeOfInsured: true,
      driverCapacity: 'Employee',
      usualGarage: 'Garage One',
      tripPurpose: 'Work',
      expertiseGarage: 'Expert Garage',
      expertiseAvailableAt: DateTime(2026, 10, 22),
      expertisePhone: '20111222',
      otherDamageOwnerName: 'Owner Name',
      otherDamageOwnerAddress: 'Owner Address',
      declarationPlace: 'Tunis',
      declarationDate: DateTime(2026, 10, 20),
      insuredSignature: const [FormPoint(x: .4, y: .5, startsStroke: true)],
    );
    final loaded = ComplementaryDeclaration.fromJson(declaration.toJson());
    expect(loaded.injuredPeople.single['profession'], 'Teacher');
    expect(loaded.hasPoliceReport, isTrue);
    expect(loaded.authorityStation, 'Central station');
    expect(loaded.driverDateOfBirth, DateTime(1990, 2, 3));
    expect(loaded.isEmployeeOfInsured, isTrue);
    expect(loaded.expertiseGarage, 'Expert Garage');
    expect(loaded.otherDamageOwnerName, 'Owner Name');
    expect(loaded.declarationDate, DateTime(2026, 10, 20));
    expect(loaded.insuredSignature, hasLength(1));
  });

  test('required page-1 values and conditional details block submission', () {
    final errors = const OfficialConstatForm(
      hasInjuries: true,
      hasOtherMaterialDamage: true,
    ).validationErrors();
    expect(errors, contains('Détails des blessés'));
    expect(errors, contains('Détails des autres dégâts'));
    expect(errors, contains('Immatriculation A'));
  });

  test('supporting VIN policy type national ID and owner are not blockers', () {
    final form = OfficialConstatForm(
      partyA: party('A'),
      sketch: const [FormPoint(x: .1, y: .1)],
    );
    final errors = form.validationErrors(
      accidentDateTime: now,
      location: 'Tunis',
    );
    expect(errors, isEmpty);
  });

  test('future accident and reversed insurance validity are rejected', () {
    final a = party('A').copyWith(
      insuranceValidFrom: DateTime(2027),
      insuranceValidTo: DateTime(2026),
    );
    final errors =
        OfficialConstatForm(
          partyA: a,
          sketch: const [FormPoint(x: .1, y: .1)],
        ).validationErrors(
          accidentDateTime: DateTime.now().add(const Duration(days: 1)),
          location: 'Tunis',
        );
    expect(errors, contains("Date de l'accident dans le futur"));
    expect(errors, contains("Dates d'assurance A invalides"));
  });

  test('draft codec restores every new official field', () {
    final draft = LocalConstatDraft(
      constat: constat(
        form: OfficialConstatForm(
          hasInjuries: true,
          witnesses: const [Witness(name: 'W')],
          partyA: party('A'),
          partyB: party('B'),
          sketch: const [FormPoint(x: .2, y: .2)],
          complementary: ComplementaryDeclaration(
            injuredPeople: const [
              {'firstName': 'Draft', 'lastName': 'Injured'},
            ],
            hasGardeNationaleReport: true,
            authorityStation: 'Draft brigade',
            driverDateOfBirth: DateTime(1988, 1, 2),
            expertiseGarage: 'Draft garage',
            declarationPlace: 'Draft place',
            declarationDate: DateTime(2026, 10, 20),
            insuredSignature: const [FormPoint(x: .6, y: .7)],
          ),
        ),
      ),
      scans: const [],
      savedAt: now,
      clientRequestId: 'request-1',
      syncStatus: LocalDraftSyncStatus.draft,
      retryCount: 0,
    );
    final codec = const LocalDraftCodec();
    final loaded = codec.decode(codec.encode(draft)).draft!;
    expect(loaded.constat.officialForm.hasInjuries, isTrue);
    expect(loaded.constat.officialForm.witnesses.single.name, 'W');
    expect(loaded.constat.officialForm.partyB.plateNumber, 'PLATEB');
    expect(loaded.constat.officialForm.sketch, hasLength(1));
    expect(
      loaded.constat.officialForm.complementary.authorityStation,
      'Draft brigade',
    );
    expect(
      loaded.constat.officialForm.complementary.expertiseGarage,
      'Draft garage',
    );
    expect(
      loaded.constat.officialForm.complementary.insuredSignature,
      hasLength(1),
    );
  });
}
