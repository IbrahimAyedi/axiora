import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/domain/constat/canonical_business_status.dart';
import '../../support/local_backend_fixtures.dart';
import 'package:smart_constat/core/services/ocr_service.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/services/insurance_ocr_adapter.dart';
import 'package:smart_constat/core/services/insurance_confirmation_mapper.dart';
import 'package:smart_constat/core/services/insurance_constat_snapshot_mapper.dart';
import 'package:smart_constat/core/models/insurance_scan_origin.dart';

void main() {
  test(
    'legacy insurance aliases normalize without losing an explicit null',
    () {
      expect(
        profilePayload('insurance', {
          'insuranceNumber': 'C',
          'policyHolderName': null,
        }),
        {'contractNumber': 'C', 'insuredFullName': null},
      );
    },
  );
  test('conflicting insurance aliases fail explicitly', () {
    expect(
      () => profilePayload('insurance', {
        'contractNumber': 'A',
        'insuranceNumber': 'B',
      }),
      throwsA(isA<LocalBackendException>()),
    );
  });
  late Directory directory;
  late Box<String> box;
  late Transport transport;
  late LocalBackend backend;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('axiora-local-unit-');
    Hive.init(directory.path);
    box = await Hive.openBox<String>('dev');
    transport = Transport();
    backend = LocalBackend(
      Dio(BaseOptions(baseUrl: 'http://127.0.0.1:3301'))
        ..httpClientAdapter = transport,
      box,
    );
    transport.handler = (o) async => (
      200,
      {
        'user': {'uid': 'owner', 'email': 'test@axiora.invalid'},
        'token': 'unit-only',
      },
      null,
    );
    await backend.login('test@axiora.invalid', 'unit-only');
    transport.calls.clear();
  });
  tearDown(() async {
    await box.close();
    await directory.delete(recursive: true);
  });
  Future<Constat> loaded() async {
    transport.handler = (_) async =>
        (200, {'constat': rawDraft()}, '"version-1"');
    return backend.getDraft('draft_1');
  }

  test('Firebase remains default and local caches use a distinct box', () {
    expect(LocalBackendConfig.enabled, false);
    expect(LocalBackendConfig.boxName, isNot('constat_drafts'));
  });
  test('credentials and bearer token are never persisted', () {
    expect(box.values.join(), isNot(contains('unit-only')));
    expect(backend.owner, 'owner');
  });
  for (final change in <Json>[
    {'database': 'DBAXIORA'},
    {'databasePort': 5432},
    {'httpPort': 3000},
    {'mode': 'production'},
  ]) {
    test('unsafe target refused before business request $change', () async {
      transport.target.addAll(change);
      await expectLater(
        backend.read('/profiles/primary'),
        throwsA(isA<LocalBackendException>()),
      );
      expect(transport.calls.map((c) => c.path), ['/dev/target']);
    });
  }
  test('target is rechecked before each operation', () async {
    await loaded();
    await loaded();
    expect(transport.calls.map((c) => c.path), [
      '/dev/target',
      '/constats/draft_1',
      '/dev/target',
      '/constats/draft_1',
    ]);
  });
  test('evidence bytes use the session bearer and recheck target', () async {
    transport.handler = (request) async {
      expect(request.path, '/constats/draft_1/evidence/photo_1');
      expect(request.headers['authorization'], 'Bearer unit-only');
      expect(request.responseType, ResponseType.bytes);
      return (200, <String, dynamic>{'synthetic': true}, null);
    };
    final response = await backend.readEvidence(
      constatId: 'draft_1',
      scanId: 'photo_1',
    );
    expect(response.data, isNotEmpty);
    expect(transport.calls.map((request) => request.path), [
      '/dev/target',
      '/constats/draft_1/evidence/photo_1',
    ]);
  });
  for (final concurrentEdit in [false, true]) {
    test(
      'evidence refresh preserves concurrent edits: $concurrentEdit',
      () async {
        final original = rawDraft()
          ..['version'] = 1
          ..['official_form'] = <String, dynamic>{
            'party_a': <String, dynamic>{
              'signature': [
                {'x': .1, 'y': .2},
              ],
            },
          };
        transport.handler = (_) async =>
            (200, <String, dynamic>{'constat': original}, '"version-1"');
        await backend.getDraft('draft_1');
        transport.handler = (request) async {
          if (request.method == 'POST') {
            return (201, <String, dynamic>{'evidence': {}}, null);
          }
          return (
            200,
            <String, dynamic>{
              'constat': {
                ...original,
                'version': 2,
                'updated_at': '2026-11-09T10:00:00Z',
                if (concurrentEdit) 'notes': 'changed independently',
                'official_form': {
                  'party_a': {'signature': []},
                },
              },
            },
            '"version-2"',
          );
        };
        final upload = backend.uploadEvidence(
          constatId: 'draft_1',
          scanId: 'photo_1',
          scanType: 'vehicle_photo',
          purpose: 'photo',
          position: 0,
          contentType: 'image/png',
          base64: 'synthetic',
        );
        if (concurrentEdit) {
          await expectLater(
            upload,
            throwsA(
              isA<LocalBackendException>().having(
                (error) => error.status,
                'status',
                412,
              ),
            ),
          );
        } else {
          await upload;
        }
        expect(
          backend.journal('/constats/draft_1')!['etag'],
          concurrentEdit ? '"version-1"' : '"version-2"',
        );
      },
    );
  }
  test('profile PUT uses If-None-Match and exact returned ETag', () async {
    transport.handler = (o) async {
      expect(o.method, 'PUT');
      expect(o.headers['if-none-match'], '*');
      return (
        201,
        {
          'profile': {'id': 'p', 'fullName': 'TEST'},
        },
        '"profile-1"',
      );
    };
    await backend.createProfile('driver', 'p', {'fullName': 'TEST'});
    expect(backend.journal('/profiles/driver/p')!['etag'], '"profile-1"');
  });
  test('unknown profile kind fails before HTTP', () async {
    await expectLater(
      backend.createProfile('admin', 'p', {}),
      throwsA(isA<LocalBackendException>()),
    );
    expect(transport.calls, isEmpty);
  });
  test(
    'PATCH uses saved ETag, sends only changes and adopts response ETag',
    () async {
      final draft = await loaded();
      transport.handler = (o) async {
        expect(o.method, 'PATCH');
        expect(o.headers['if-match'], '"version-1"');
        expect(o.data, {'notes': 'changed'});
        return (200, {'constat': rawDraft(notes: 'changed')}, '"version-2"');
      };
      await backend.saveDraft(draft.copyWith(notes: 'changed'));
      expect(backend.journal('/constats/draft_1')!['etag'], '"version-2"');
    },
  );
  test('no changes cause no PATCH or implicit capture', () async {
    final draft = await loaded();
    transport.calls.clear();
    await backend.saveDraft(draft);
    expect(transport.calls, isEmpty);
  });
  test(
    'synthetic OCR correction confirmation recapture and draft sync',
    () async {
      final draft = await loaded();
      final lines = [
        'Contrat N° : SYN-0042',
        "Entreprise d'Assurance : CTAMA",
        'Nom et Prénom : PERSONNE SYNTHETIQUE',
        'Adresse : 42 RUE FICTIVE',
        'N° de châssis : VF1ABCD3141592650',
        'Du : 01/02/2026',
        'Au : 31/01/2027',
      ];
      final fields = InsuranceOcrAdapter.localFields(
        OcrService().parseInsuranceDocument(
          OcrTextResult(
            rawText: lines.join('\n'),
            lines: lines,
            processedAt: DateTime(2026),
          ),
        ),
      );
      final reviewed = InsuranceConfirmationMapper.fromReviewedFields(
        fields: {
          for (final e in fields.entries) e.key: e.value?.toString() ?? '',
          'insuredFullName': 'PERSONNE CORRIGEE',
        },
        id: 'insurance-synthetic',
        userId: 'owner',
        now: DateTime(2026),
      );
      final proposed = InsuranceConstatSnapshotMapper.applyConfirmed(
        draft: draft,
        origin: InsuranceScanOrigin.constatPartyA,
        insurance: reviewed,
        now: DateTime(2026),
      );
      Json? profile;
      var server = rawDraft();
      var revision = 1;
      transport.handler = (o) async {
        if (o.path == '/profiles/primary') {
          if (o.method == 'PATCH') profile = {...profile!, 'isPrimary': true};
          return (200, {'primary': {}}, '"primary"');
        }
        if (o.path.startsWith('/profiles/insurance/')) {
          if (o.method == 'GET' && profile == null) {
            return (404, <String, dynamic>{}, null);
          }
          if (o.method == 'PUT') {
            expect(o.data['vehicleSerialNumber'], 'VF1ABCD3141592650');
            profile = {...reviewed.toJson(), 'isPrimary': false};
          }
          return (
            200,
            {'profile': profile},
            profile?['isPrimary'] == true ? '"selected"' : '"profile"',
          );
        }
        if (o.path.endsWith('/recapture')) {
          expect(o.headers['if-match'], '"version-1"');
          server = {
            ...server,
            'is_auto_filled': true,
            'party_a_profiles': {
              'insurance_profile_id': reviewed.id,
              'insurance_snapshot': profile,
            },
          };
          revision++;
        } else if (o.method == 'PATCH') {
          expect(o.headers['if-match'], '"version-$revision"');
          server = {...server, ...requireLocalJson(o.data)};
          revision++;
        }
        return (200, {'constat': server}, '"version-$revision"');
      };
      await backend.saveConfirmedProfile(
        'insurance',
        reviewed.id,
        reviewed.toJson(),
      );
      final captured = await backend.recapture(draft.id, 'insurance');
      await backend.saveDraft(
        captured.copyWith(
          officialForm: proposed.officialForm,
          notes: 'Correction synthétique confirmée',
        ),
      );
      final resumed = await backend.getDraft(draft.id);
      expect(resumed.officialForm.partyA.insuranceNumber, 'SYN-0042');
      expect(
        resumed.insuranceSnapshot?['insuredFullName'],
        'PERSONNE CORRIGEE',
      );
      expect(resumed.insuranceSnapshot?['insuredAddress'], '42 RUE FICTIVE');
      expect(
        resumed.insuranceSnapshot?['vehicleSerialNumber'],
        'VF1ABCD3141592650',
      );
      expect(backend.journal('/constats/${draft.id}')!['etag'], '"version-3"');
    },
  );
  for (final otherEdit in [false, true]) {
    test(
      'legacy profile ETag repair preserves other edits: $otherEdit',
      () async {
        const path = '/profiles/driver/driver-1';
        var profile = <String, dynamic>{
          'id': 'driver-1',
          'userId': 'owner',
          'fullName': 'PERSONNE SYNTHETIQUE',
          'isPrimary': false,
          'verificationStatus': 'confirmed',
        };
        transport.handler = (_) async =>
            (200, {'profile': profile}, '"before-selection"');
        await backend.read(path);
        profile = {
          ...profile,
          'isPrimary': true,
          if (otherEdit) 'fullName': 'MODIFICATION DISTANTE',
        };
        var revision = 2;
        transport.calls.clear();
        transport.handler = (o) async {
          if (o.path == '/profiles/primary') {
            return (200, {'primary': {}}, '"primary"');
          }
          if (o.method == 'GET') {
            return (200, {'profile': profile}, '"p$revision"');
          }
          expect(o.headers['if-match'], '"p$revision"');
          if (o.method == 'PATCH') {
            profile = {...profile, ...o.data as Map<String, dynamic>};
          }
          revision++;
          return (200, {'profile': profile}, '"p$revision"');
        };
        final operation = backend.saveConfirmedProfile('driver', 'driver-1', {
          'fullName': 'SAISIE LOCALE',
        });
        if (otherEdit) {
          await expectLater(
            operation,
            throwsA(
              isA<LocalBackendException>().having(
                (e) => e.status,
                'conflict',
                412,
              ),
            ),
          );
          expect(transport.calls.where((o) => o.method != 'GET'), isEmpty);
          expect(backend.journal(path)!['etag'], '"before-selection"');
        } else {
          await operation;
          expect(backend.journal(path)!['etag'], '"p4"');
          // A subsequent save uses the new baseline, including after a restart.
          final resumed = LocalBackend(backend.http, box)..owner = 'owner';
          await resumed.saveConfirmedProfile('driver', 'driver-1', {
            'fullName': 'SECONDE SAISIE',
          });
          expect(profile['fullName'], 'SECONDE SAISIE');
          expect(resumed.journal(path)!['etag'], '"p6"');
          await Future.wait([
            resumed.saveConfirmedProfile('driver', 'driver-1', {
              'fullName': 'TROISIEME SAISIE',
            }),
            resumed.saveConfirmedProfile('driver', 'driver-1', {
              'fullName': 'QUATRIEME SAISIE',
            }),
          ]);
          expect(profile['fullName'], 'QUATRIEME SAISIE');
          expect(resumed.journal(path)!['etag'], '"p10"');
        }
      },
    );
  }
  for (final status in [401, 409, 412, 500]) {
    test('$status retains original baseline and never retries', () async {
      final draft = await loaded();
      final baseline = backend.journal('/constats/draft_1');
      transport.calls.clear();
      transport.handler = (_) async =>
          (status, {'error': 'private body not exposed'}, null);
      await expectLater(
        backend.saveDraft(draft.copyWith(notes: 'pending')),
        throwsA(
          isA<LocalBackendException>().having(
            (e) => e.toString(),
            'safe message',
            isNot(contains('private body')),
          ),
        ),
      );
      expect(backend.journal('/constats/draft_1'), baseline);
      expect(transport.calls.where((c) => c.method == 'PATCH').length, 1);
    });
  }
  test('GET with remember false cannot replace a pending baseline', () async {
    await loaded();
    transport.handler = (_) async =>
        (200, {'constat': rawDraft(notes: 'remote edit')}, '"version-2"');
    final remote = await backend.getDraft('draft_1', remember: false);
    expect(remote.notes, 'remote edit');
    expect(backend.journal('/constats/draft_1')!['etag'], '"version-1"');
  });
  test(
    'real draft 412 exposes three versions without adopting remote ETag',
    () async {
      final original = await loaded();
      final baseline = backend.journal('/constats/draft_1');
      transport.handler = (o) async => o.method == 'PATCH'
          ? (412, <String, dynamic>{}, null)
          : (
              200,
              {'constat': rawDraft(notes: 'MODIFICATION DISTANTE')},
              '"remote-version"',
            );
      await expectLater(
        backend.saveDraft(original.copyWith(notes: 'SAISIE LOCALE')),
        throwsA(
          isA<LocalSyncConflict>()
              .having((e) => e.local['notes'], 'local', 'SAISIE LOCALE')
              .having(
                (e) => e.remote['notes'],
                'remote',
                'MODIFICATION DISTANTE',
              ),
        ),
      );
      expect(backend.journal('/constats/draft_1'), baseline);
      expect(transport.calls.where((o) => o.method == 'PATCH').length, 1);
    },
  );
  test(
    'primary partial PATCH preserves explicit null and conditional header',
    () async {
      transport.handler = (_) async => (200, {'primary': {}}, '"primary-1"');
      await backend.read('/profiles/primary');
      transport.handler = (o) async {
        expect(o.data, {'driver': null});
        expect(o.headers['if-match'], '"primary-1"');
        return (200, {'primary': {}}, '"primary-2"');
      };
      await backend.update('/profiles/primary', {'driver': null});
    },
  );
  test('client cannot update without a saved baseline', () async {
    await expectLater(
      backend.update('/profiles/driver/p', {'fullName': 'TEST'}),
      throwsA(isA<LocalBackendException>()),
    );
    expect(transport.calls, isEmpty);
  });
  test('snapshot or owner-details mutation is explicitly refused', () async {
    final draft = await loaded();
    transport.calls.clear();
    await expectLater(
      backend.saveDraft(draft.copyWith(driverSnapshot: {'forged': true})),
      throwsA(isA<LocalBackendException>()),
    );
    await expectLater(
      backend.saveDraft(
        draft.copyWith(
          officialForm: draft.officialForm.copyWith(
            partyA: draft.officialForm.partyA.copyWith(
              owner: {'unsupported': 'kept locally'},
            ),
          ),
        ),
      ),
      throwsA(isA<LocalBackendException>()),
    );
    expect(transport.calls, isEmpty);
  });
  test(
    'ambiguous POST is recorded durably and never retried automatically',
    () async {
      transport.handler = (_) async => (500, <String, dynamic>{}, null);
      await expectLater(
        backend.createDraft(),
        throwsA(isA<LocalBackendException>()),
      );
      await expectLater(
        backend.createDraft(),
        throwsA(isA<LocalBackendException>()),
      );
      expect(transport.calls.where((c) => c.method == 'POST').length, 1);
      expect(box.get(backend.key('pending-creation')), 'pending');
    },
  );
  test(
    'creation stores server identity and initial ETag without sending snapshots',
    () async {
      transport.handler = (o) async {
        expect(o.data, {});
        return (201, {'constat': rawDraft()}, '"revision-zero"');
      };
      final draft = await backend.createDraft();
      expect(draft.id, 'draft_1');
      expect(draft.isAutoFilled, false);
      expect(backend.journal('/constats/draft_1')!['etag'], '"revision-zero"');
      expect(box.containsKey(backend.key('pending-creation')), false);
    },
  );
  test(
    'preflight failure leaves no ambiguous creation and permits safe retry',
    () async {
      transport.target['database'] = 'wrong';
      await expectLater(
        backend.createDraft(),
        throwsA(isA<LocalBackendException>()),
      );
      expect(box.containsKey(backend.key('pending-creation')), false);
      expect(transport.calls.where((c) => c.method == 'POST'), isEmpty);
      transport.target['database'] = 'axiora_constats_it';
      transport.handler = (_) async =>
          (201, {'constat': rawDraft()}, '"created"');
      expect((await backend.createDraft()).id, 'draft_1');
      expect(transport.calls.where((c) => c.method == 'POST').length, 1);
    },
  );
  test(
    'server media manifest restores evidence without a previous Hive scan',
    () {
      final draft = decodeDraft({
        ...rawDraft(),
        'media': [
          {
            'id': 'scan',
            'userId': 'owner',
            'scanType': 'vehicle_photo',
            'purpose': 'photo',
            'status': 'completed',
            'uploadStatus': 'uploaded',
            'evidence': {
              'version': 1,
              'constatId': 'draft_1',
              'storageProvider': 'local',
              'storageKey': 'constat_evidence/v1/owner/draft_1/scan/original',
              'contentType': 'image/png',
              'sha256': 'a' * 64,
              'byteLength': 8,
            },
          },
        ],
      }, 'owner');
      expect(draft.photoScanIds, ['scan']);
      final scan = DocumentScan.fromJson(draft.photoScansSnapshot!.single);
      expect(scan.userId, 'owner');
      expect(scan.evidence!.storageProvider, 'local');
      expect(scan.evidence!.constatId, 'draft_1');
    },
  );
  test(
    'own evidence upload adopts only the confirmed media addition and refreshed ETag',
    () async {
      final raw = {
        ...rawDraft(),
        'official_form': {
          'party_a': {'signature': <dynamic>[]},
        },
      };
      transport.handler = (_) async =>
          (200, {'constat': raw}, '"before-evidence"');
      final draft = await backend.getDraft('draft_1');
      final evidence = {
        'version': 1,
        'constatId': draft.id,
        'storageProvider': 'local',
        'storageKey': 'constat_evidence/v1/owner/draft_1/scan/original',
        'contentType': 'image/png',
        'sha256': 'a' * 64,
        'byteLength': 8,
      };
      transport.handler = (request) async => request.method == 'POST'
          ? (201, {'evidence': evidence}, null)
          : (
              200,
              {
                'constat': {
                  ...raw,
                  'version': 2,
                  'media': [
                    {
                      'id': 'scan',
                      'scanType': 'vehicle_photo',
                      'purpose': 'photo',
                      'userId': 'owner',
                      'evidence': evidence,
                    },
                  ],
                },
              },
              '"after-evidence"',
            );
      await backend.uploadEvidence(
        constatId: draft.id,
        scanId: 'scan',
        scanType: 'vehicle_photo',
        purpose: 'photo',
        position: 0,
        contentType: 'image/png',
        base64: 'iVBORw0KGgo=',
      );
      expect(
        backend.journal('/constats/${draft.id}')!['etag'],
        '"after-evidence"',
      );
    },
  );
  test('civil dates remain calendar dates and insurance aliases collapse', () {
    final payload = profilePayload('insurance', {
      'userId': 'forged',
      'verificationStatus': 'confirmed',
      'contractNumber': 'C',
      'insuranceNumber': 'C',
      'startDate': '2026-11-08T00:00:00.000',
      'companyName': 'TEST',
    });
    expect(payload, {
      'contractNumber': 'C',
      'startDate': '2026-11-08',
      'companyName': 'TEST',
    });
  });
  test(
    'official form mapping preserves dates, impact, witnesses and manual priority',
    () {
      final draft = decodeDraft({
        ...rawDraft(),
        'party_a_profiles': {
          'driver_snapshot': {'fullName': 'PROFILE'},
          'driver_profile_id': 'p',
        },
        'official_form': {
          'party_a': {
            'driver_full_name': 'MANUAL',
            'license_issue_date': '2020-02-29',
            'initial_impact_x': 0.25,
            'initial_impact_y': 0.5,
          },
          'witnesses': [
            {'name': 'TEST', 'phone_number': '123', 'passenger_of': 'A'},
          ],
        },
      }, 'owner');
      expect(draft.driverSnapshot!['fullName'], 'PROFILE');
      expect(
        draft.officialForm.partyA
            .mergeConfirmedSources(driver: draft.driverSnapshot)
            .driverFullName,
        'MANUAL',
      );
      final form = draftPayload(draft)['official_form'] as Map;
      expect(form['party_a']['license_issue_date'], '2020-02-29');
      expect(form['party_a']['initial_impact_x'], 0.25);
      expect(form['witnesses'][0]['phone_number'], '123');
      expect(form['party_a'].containsKey('owner'), false);
    },
  );
  test('vehicle type round-trips through the official draft field', () async {
    const legacyVehicle = {
      'id': 'vehicle-1',
      'plateNumber': '123 TU 4567',
      'brand': 'PEUGEOT',
      'model': '208',
      'vin': 'VF1ABCD3141592650',
    };
    var server = {
      ...rawDraft(),
      'party_a_profiles': {
        'vehicle_profile_id': 'vehicle-1',
        'vehicle_snapshot': legacyVehicle,
      },
      'official_form': {
        'party_a': {'vehicle_type_or_model': null},
      },
    };
    var revision = 1;
    transport.handler = (request) async {
      if (request.method == 'PATCH') {
        expect(request.headers['if-match'], '"v1"');
        expect(request.data, {
          'official_form': {
            'party_a': {'vehicle_type_or_model': '204'},
          },
        });
        server = {...server, ...requireLocalJson(request.data)};
        revision++;
      }
      return (200, {'constat': server}, '"v$revision"');
    };
    final draft = await backend.getDraft('draft_1');
    expect(draft.officialForm.partyA.vehicleTypeOrModel, isEmpty);
    await backend.saveDraft(
      draft.copyWith(
        officialForm: draft.officialForm.copyWith(
          partyA: draft.officialForm.partyA.copyWith(vehicleTypeOrModel: '204'),
        ),
      ),
    );
    final reopened = await backend.getDraft(draft.id);
    expect(
      reopened.officialForm.partyA.plateNumber,
      legacyVehicle['plateNumber'],
    );
    expect(reopened.officialForm.partyA.brand, legacyVehicle['brand']);
    expect(reopened.officialForm.partyA.vehicleTypeOrModel, '204');
    expect(reopened.vehicleSnapshot, legacyVehicle);
  });
  test('journal is owner scoped across logout/login and restart', () async {
    await loaded();
    final next = LocalBackend(backend.http, box)..owner = 'different';
    expect(next.journal('/constats/draft_1'), null);
    next.owner = 'owner';
    expect(next.journal('/constats/draft_1')!['etag'], '"version-1"');
  });
  test(
    'B signature and response carry owner separately from the session actor',
    () async {
      transport.handler = (_) async =>
          (200, <String, dynamic>{'recorded': true}, null);
      await backend.recordConstatSignature(
        ownerUid: 'party-a',
        constatId: 'c1',
        side: 'B',
        points: [
          {'x': 0.1, 'y': 0.2},
        ],
        revision: 1,
      );
      expect(transport.calls.last.path, '/constats/party-a/c1/signature');
      await backend.respondToConstat(
        ownerUid: 'party-a',
        constatId: 'c1',
        decision: 'rejected',
        reason: 'incorrect',
      );
      expect(transport.calls.last.path, '/constats/party-a/c1/response');
      expect((transport.calls.last.data as Map)['reason'], 'incorrect');
      expect(
        (transport.calls.last.data as Map)['idempotencyKey'],
        hasLength(64),
      );
    },
  );
  test(
    'response journal survives failure and restart; changed payload is refused',
    () async {
      final keys = <String>[];
      transport.handler = (o) async {
        keys.add((o.data as Map)['idempotencyKey'] as String);
        return (503, <String, dynamic>{'error': 'unavailable'}, null);
      };
      await expectLater(
        backend.respondToConstat(
          ownerUid: 'party-a',
          constatId: 'c1',
          decision: 'rejected',
          reason: 'original',
        ),
        throwsA(isA<LocalBackendException>()),
      );
      final restarted = LocalBackend(backend.http, box)..owner = 'owner';
      await expectLater(
        restarted.respondToConstat(
          ownerUid: 'party-a',
          constatId: 'c1',
          decision: 'rejected',
          reason: 'changed',
        ),
        throwsA(isA<LocalBackendException>()),
      );
      expect(keys, hasLength(1));
      transport.handler = (o) async {
        keys.add((o.data as Map)['idempotencyKey'] as String);
        return (200, <String, dynamic>{'approval_status': 'rejected'}, null);
      };
      await restarted.respondToConstat(
        ownerUid: 'party-a',
        constatId: 'c1',
        decision: 'rejected',
        reason: 'original',
      );
      expect(keys, [keys.first, keys.first]);
      expect(box.get('response:owner:/constats/party-a/c1/response'), null);
    },
  );
  test('A cannot send a B response to its own constat', () async {
    await expectLater(
      backend.respondToConstat(
        ownerUid: 'owner',
        constatId: 'c1',
        decision: 'accepted',
      ),
      throwsA(isA<LocalBackendException>()),
    );
    expect(transport.calls, isEmpty);
  });
  test(
    'B snapshots use their dedicated route and retain the optimistic version baseline',
    () async {
      var version = 7;
      transport.handler = (o) async {
        if (o.method == 'GET') {
          return (
            200,
            <String, dynamic>{'current_revision': 1, 'version': version},
            null,
          );
        }
        expect(o.path, '/constats/party-a/c1/party-data');
        final body = o.data as Map;
        expect(body['version'], version);
        expect((body['snapshot'] as Map).containsKey('officialParty'), false);
        return (
          200,
          <String, dynamic>{'revision': 1, 'version': ++version},
          null,
        );
      };
      await backend.savePartyBSnapshot('party-a', 'c1', 'driver', {
        'fullName': 'B',
        'officialParty': {'unexpected': true},
      });
      await backend.savePartyBSnapshot('party-a', 'c1', 'vehicle', {
        'plateNumber': 'TEST',
      });
      final patches = transport.calls
          .where((o) => o.method == 'PATCH')
          .toList();
      expect(patches.map((o) => (o.data as Map)['version']), [7, 8]);
    },
  );
  test(
    'local B acceptance records signature before response; rejection forwards its reason',
    () async {
      transport.handler = (o) async {
        if (o.method == 'GET') {
          return (
            200,
            <String, dynamic>{
              'current_revision': 1,
              'version': 2,
              'approval_status': 'pending',
              'party_b_profiles': {
                'driver_snapshot': {
                  'signature': [
                    {'x': 0.1, 'y': 0.2},
                  ],
                },
              },
            },
            null,
          );
        }
        return (200, <String, dynamic>{'recorded': true}, null);
      };
      final remote = LocalConstatRemotePersistence(backend);
      await remote.executePartyBTransition(
        ownerUid: 'party-a',
        constatId: 'c1',
        actorUid: 'owner',
        expectedState: CanonicalBusinessStatus.waitingPartyB,
        targetState: CanonicalBusinessStatus.waitingAdmin,
        patches: {},
      );
      final posts = transport.calls.where((o) => o.method == 'POST').toList();
      expect(posts.map((o) => o.path), [
        '/constats/party-a/c1/signature',
        '/constats/party-a/c1/response',
      ]);
      transport.calls.clear();
      await remote.executePartyBTransition(
        ownerUid: 'party-a',
        constatId: 'c2',
        actorUid: 'owner',
        expectedState: CanonicalBusinessStatus.waitingPartyB,
        targetState: CanonicalBusinessStatus.rejectedByPartyB,
        patches: {'partyBRejectionReason': 'wrong information'},
      );
      expect((transport.calls.last.data as Map)['reason'], 'wrong information');
    },
  );
  test(
    'concurrent identical B responses share one operation and reject a competing payload',
    () async {
      final entered = Completer<void>();
      final finish = Completer<void>();
      var posts = 0;
      transport.handler = (o) async {
        posts++;
        entered.complete();
        await finish.future;
        return (200, <String, dynamic>{'approval_status': 'accepted'}, null);
      };
      final first = backend.respondToConstat(
        ownerUid: 'party-a',
        constatId: 'c1',
        decision: 'accepted',
      );
      await entered.future;
      final same = backend.respondToConstat(
        ownerUid: 'party-a',
        constatId: 'c1',
        decision: 'accepted',
      );
      await expectLater(
        backend.respondToConstat(
          ownerUid: 'party-a',
          constatId: 'c1',
          decision: 'rejected',
          reason: 'changed',
        ),
        throwsA(isA<LocalBackendException>()),
      );
      finish.complete();
      expect(await first, await same);
      expect(posts, 1);
    },
  );
  test(
    'confirmation uses a closed profile DTO and ETags before selecting primary',
    () async {
      final steps = <String>[];
      transport.handler = (o) async {
        steps.add('${o.method} ${o.path}');
        if (o.method == 'GET' && o.path == '/profiles/primary') {
          return (200, <String, dynamic>{'primary': {}}, '"primary"');
        }
        if (o.method == 'GET' &&
            steps.where((s) => s == 'PATCH /profiles/primary').isNotEmpty) {
          return (
            200,
            <String, dynamic>{
              'profile': {'verificationStatus': 'confirmed', 'isPrimary': true},
            },
            '"profile-selected"',
          );
        }
        if (o.method == 'GET') {
          return (404, <String, dynamic>{'error': 'missing'}, null);
        }
        if (o.method == 'PUT') {
          expect((o.data as Map).containsKey('verificationStatus'), false);
          expect((o.data as Map).containsKey('driverDocumentScanId'), false);
          return (
            201,
            <String, dynamic>{
              'profile': {'id': 'driver-1'},
            },
            '"created"',
          );
        }
        if (o.path.endsWith('/confirm')) {
          expect(o.headers['if-match'], '"created"');
          expect((o.data as Map)['scanId'], 'scan-1');
          return (
            200,
            <String, dynamic>{
              'profile': {'verificationStatus': 'confirmed'},
            },
            '"confirmed"',
          );
        }
        expect(o.headers['if-match'], '"primary"');
        return (200, <String, dynamic>{'primary': {}}, '"selected"');
      };
      await backend.saveConfirmedProfile('driver', 'driver-1', {
        'id': 'driver-1',
        'fullName': 'Synthetic',
        'driverDocumentScanId': 'scan-1',
        'verificationStatus': 'confirmed',
      }, scanId: 'scan-1');
      expect(steps, [
        'GET /profiles/driver/driver-1',
        'PUT /profiles/driver/driver-1',
        'POST /profiles/driver/driver-1/confirm',
        'GET /profiles/primary',
        'PATCH /profiles/primary',
        'GET /profiles/driver/driver-1',
      ]);
    },
  );
  test(
    'correction persists exact signed operation across failure and refuses changed retry',
    () async {
      final source = await loaded();
      final draft = source.copyWith(
        officialForm: source.officialForm.copyWith(
          partyA: source.officialForm.partyA.copyWith(
            signature: [const FormPoint(x: 0.1, y: 0.2)],
          ),
        ),
      );
      await box.put(
        backend.key('/constats/draft_1'),
        jsonEncode({
          'etag': '"correction-base"',
          'resource': {
            'constat': {
              ...rawDraft(),
              'status': 'submitted',
              'approval_status': 'correction',
              'current_revision': 1,
            },
          },
        }),
      );
      await backend.prepareCorrection(draft, 'request-1');
      final keys = <String>[];
      transport.handler = (o) async {
        keys.add((o.data as Map)['idempotencyKey'] as String);
        expect(o.headers['if-match'], '"correction-base"');
        expect(
          ((o.data as Map)['payload']['official_form'] as Map).containsKey(
            'party_b',
          ),
          false,
        );
        return (503, <String, dynamic>{}, null);
      };
      await expectLater(
        backend.sendPreparedCorrection('draft_1', 'request-1'),
        throwsA(isA<LocalBackendException>()),
      );
      await expectLater(
        backend.prepareCorrection(
          draft.copyWith(notes: 'changed'),
          'request-1',
        ),
        throwsA(isA<LocalBackendException>()),
      );
      final restarted = LocalBackend(backend.http, box)..owner = 'owner';
      transport.handler = (o) async {
        keys.add((o.data as Map)['idempotencyKey'] as String);
        return (
          200,
          <String, dynamic>{
            'constat': {
              ...rawDraft(),
              'status': 'submitted',
              'approval_status': 'pending',
              'current_revision': 2,
            },
          },
          '"revision-2"',
        );
      };
      await restarted.sendPreparedCorrection('draft_1', 'request-1');
      expect(keys, [keys.first, keys.first]);
      expect(restarted.journal('/constats/draft_1')!['etag'], '"revision-2"');
    },
  );
  test(
    'correction recapture pins the confirmed server profile version',
    () async {
      final source = await loaded();
      final draft = source.copyWith(
        driverProfileId: 'driver-new',
        driverSnapshot: {
          'id': 'driver-new',
          'fullName': 'REVIEWED',
          'verificationStatus': 'confirmed',
        },
        officialForm: source.officialForm.copyWith(
          partyA: source.officialForm.partyA.copyWith(
            signature: [const FormPoint(x: 0.1, y: 0.2)],
          ),
        ),
      );
      await box.put(
        backend.key('/constats/draft_1'),
        jsonEncode({
          'etag': '"base"',
          'resource': {
            'constat': {...rawDraft(), 'current_revision': 1},
          },
        }),
      );
      final primary = <String, dynamic>{
        'primary': {
          'driver': {
            'id': 'driver-new',
            'profile': {
              'id': 'driver-new',
              'fullName': 'REVIEWED',
              'verificationStatus': 'confirmed',
              'updatedAt': '2026-11-09T10:00:00.123Z',
            },
          },
        },
      };
      var selected = false;
      transport.handler = (o) async {
        if (o.path == '/profiles/primary' && o.method == 'PATCH') {
          selected = true;
        }
        if (o.method == 'GET' &&
            o.path == '/profiles/driver/driver-new' &&
            selected) {
          return (
            200,
            <String, dynamic>{
              'profile': {'isPrimary': true},
            },
            '"profile-selected"',
          );
        }
        if (o.path == '/profiles/primary') return (200, primary, '"primary"');
        if (o.method == 'GET') return (404, <String, dynamic>{}, null);
        if (o.method == 'PUT') {
          return (201, <String, dynamic>{'profile': {}}, '"created"');
        }
        if (o.path.endsWith('/confirm')) {
          return (200, <String, dynamic>{'profile': {}}, '"confirmed"');
        }
        expect((o.data as Map)['recapture'], [
          {
            'kind': 'driver',
            'id': 'driver-new',
            'updatedAt': '2026-11-09T10:00:00.123Z',
          },
        ]);
        return (
          200,
          <String, dynamic>{
            'constat': {...rawDraft(), 'current_revision': 2},
          },
          '"new-revision"',
        );
      };
      await backend.prepareCorrection(draft, 'request-1');
      await backend.sendPreparedCorrection('draft_1', 'request-1');
    },
  );
}
