import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/models/models.dart';
import 'package:smart_constat/core/models/ocr_result.dart';
import 'package:smart_constat/core/providers/notifications_provider.dart';
import 'package:smart_constat/core/services/local_backend.dart';
import 'package:smart_constat/core/services/constat_recovery_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';
import 'package:smart_constat/features/notifications/presentation/screens/notifications_screen.dart';
import 'support/local_backend_fixtures.dart';

void main() {
  test(
    'malformed draft mapping has its own error, without a conflict status',
    () {
      expect(
        () => decodeDraft({
          ...rawDraft(),
          'official_form': <int, String>{1: 'invalid'},
        }, 'owner'),
        throwsA(
          isA<LocalBackendException>()
              .having((error) => error.status, 'status', isNull)
              .having((error) => error.message, 'message', contains('Format')),
        ),
      );
    },
  );

  group(
    'local session without any Firebase initialization',
    skip: !LocalBackendConfig.enabled,
    () {
      late Directory directory;
      late Box<String> box;
      late LocalDraftService drafts;
      late Transport transport;
      late LocalBackend backend;
      late ProviderContainer container;
      Future<void> settle() => pumpEventQueue(times: 30);
      setUp(() async {
        directory = await Directory.systemTemp.createTemp(
          'axiora-session-unit-',
        );
        Hive.init(directory.path);
        box = await Hive.openBox<String>('dev');
        drafts = LocalDraftService(
          HiveLocalDraftStore(box),
          files: HiveLocalDraftFileStorage(box),
        );
        transport = Transport()
          ..target = {
            'mode': LocalBackendConfig.environment,
            'database': LocalBackendConfig.database,
            'databasePort': LocalBackendConfig.databasePort,
            'httpPort': LocalBackendConfig.httpPort,
          };
        backend = LocalBackend(
          Dio(BaseOptions(baseUrl: LocalBackendConfig.baseUrl))
            ..httpClientAdapter = transport,
          box,
        )..owner = 'owner';
        transport.handler = (o) async {
          if (o.path == '/profiles/primary') {
            return (
              200,
              <String, dynamic>{
                'primary': {
                  for (final kind in ['driver', 'vehicle', 'insurance'])
                    kind: {'id': null, 'profile': null},
                },
              },
              '"primary"',
            );
          }
          if (o.method == 'POST') {
            return (201, <String, dynamic>{'constat': rawDraft()}, '"draft-1"');
          }
          return (200, <String, dynamic>{'constats': <dynamic>[]}, null);
        };
        container = ProviderContainer(
          overrides: [
            localBackendProvider.overrideWithValue(backend),
            localDraftServiceProvider.overrideWithValue(drafts),
          ],
        );
        container.read(localAuthProvider.notifier).state = {
          'uid': 'owner',
          'email': 'test@axiora.invalid',
        };
        container.listen(appSessionProvider, (_, _) {});
        await settle();
      });
      tearDown(() async {
        container.dispose();
        await box.close();
        await directory.delete(recursive: true);
      });
      test(
        'authenticated local session hydrates without Firebase or false verification',
        () {
          expect(container.read(appSessionProvider).currentUser.id, 'owner');
          expect(
            container.read(appSessionProvider).currentUser.isEmailVerified,
            false,
          );
          expect(container.read(notificationsProvider).notifications, isEmpty);
          expect(
            transport.calls.any((o) => o.path == '/profiles/primary'),
            true,
          );
        },
      );
      test(
        'creation persists server identity locally before continuing',
        () async {
          await container.read(appSessionProvider.notifier).startDraftConstat();
          expect(
            container.read(appSessionProvider).activeConstat!.id,
            'draft_1',
          );
          expect(drafts.getDraft('owner')!.constat.id, 'draft_1');
          expect(backend.journal('/constats/draft_1')!['etag'], '"draft-1"');
        },
      );
      test(
        'a server-discarded cached draft does not resume or count on refresh',
        () async {
          final notifier = container.read(appSessionProvider.notifier);
          await notifier.startDraftConstat();
          final previous = transport.handler!;
          transport.handler = (request) async {
            if (request.method == 'GET' &&
                request.path == '/constats/draft_1') {
              return (410, <String, dynamic>{'error': 'Draft discarded'}, null);
            }
            return previous(request);
          };
          await notifier.refreshLocalBackend();
          expect(container.read(appSessionProvider).activeConstat, isNull);
          expect(container.read(appSessionProvider).constats, isEmpty);
          expect(drafts.getDraft('owner'), isNull);
        },
      );

      test(
        'discard keeps the active draft until the server confirms',
        () async {
          final notifier = container.read(appSessionProvider.notifier);
          await notifier.startDraftConstat();
          final previous = transport.handler!;
          final entered = Completer<void>();
          final response = Completer<(int, Json, String?)>();
          var attempts = 0;
          transport.handler = (request) async {
            if (request.method != 'DELETE') return previous(request);
            expect(request.path, '/constats/draft_1');
            if (++attempts == 1) return (409, {'error': 'conflict'}, null);
            entered.complete();
            return response.future;
          };
          expect(
            await notifier.discardActiveDraft(),
            DraftDiscardResult.remoteUnavailable,
          );
          expect(drafts.getDraft('owner')?.constat.id, 'draft_1');
          final discard = notifier.discardActiveDraft();
          await entered.future;
          expect(
            container.read(appSessionProvider).activeConstat?.id,
            'draft_1',
          );
          expect(drafts.getDraft('owner')?.constat.id, 'draft_1');
          response.complete((204, <String, dynamic>{}, null));
          expect(await discard, DraftDiscardResult.success);
          expect(container.read(appSessionProvider).activeConstat, isNull);
          expect(container.read(appSessionProvider).constats, isEmpty);
          expect(drafts.getDraft('owner'), isNull);
          expect(backend.journal('/constats/draft_1'), isNull);
        },
        timeout: const Timeout(Duration(seconds: 15)),
      );
      test(
        '412 keeps edits in durable cache before network and after refresh',
        () async {
          final notifier = container.read(appSessionProvider.notifier);
          await notifier.startDraftConstat();
          var attempts = 0;
          final previous = transport.handler!;
          transport.handler = (o) async {
            if (o.method == 'PATCH') {
              attempts++;
              expect(drafts.getDraft('owner')!.constat.notes, 'pending');
              return (412, <String, dynamic>{'error': 'conflict'}, null);
            }
            return previous(o);
          };
          await notifier.saveAccidentDetails(
            dateTime: null,
            location: 'TEST',
            description: 'TEST',
            notes: 'pending',
            extractedEntities: null,
          );
          expect(attempts, 1);
          expect(
            container.read(localBackendNoticeProvider),
            contains('Conflit'),
          );
          await notifier.refreshLocalBackend();
          expect(
            container.read(appSessionProvider).activeConstat!.notes,
            'pending',
          );
          expect(drafts.getDraft('owner')!.constat.notes, 'pending');
          expect(backend.journal('/constats/draft_1')!['etag'], '"draft-1"');
          expect(attempts, 1);
        },
      );
      test(
        'permit corrections and scan survive 412 recapture and draft restart',
        () async {
          final notifier = container.read(appSessionProvider.notifier);
          await notifier.startDraftConstat();
          final previous = transport.handler!;
          Json? savedDriver;
          var selectedDriver = false;
          transport.handler = (request) async {
            if (request.path == '/constats/draft_1/recapture') {
              expect(request.headers['if-match'], '"draft-1"');
              expect(
                drafts.getDraft('owner')?.constat.driverSnapshot?['lastName'],
                'NOM-CORRIGÉ',
              );
              return (412, {'error': 'conflict'}, null);
            }
            if (request.path.startsWith('/profiles/driver/')) {
              if (request.method == 'GET') {
                return savedDriver == null
                    ? (404, <String, dynamic>{}, null)
                    : (
                        200,
                        {
                          'profile': {
                            ...savedDriver!,
                            'isPrimary': selectedDriver,
                          },
                        },
                        '"driver-selected"',
                      );
              }
              if (request.method == 'PUT') {
                savedDriver = {
                  ...Map<String, dynamic>.from(request.data as Map),
                  'id': request.path.split('/').last,
                  'isPrimary': false,
                };
              }
              if (request.path.endsWith('/confirm')) {
                expect(request.data, containsPair('scanId', isA<String>()));
              }
              return (200, {'profile': savedDriver!}, '"driver"');
            }
            if (request.method == 'PATCH' &&
                request.path == '/profiles/primary') {
              selectedDriver = true;
              return (200, <String, dynamic>{}, '"primary-2"');
            }
            return previous(request);
          };
          notifier.startPermisScan(source: 'gallery');
          notifier.completePermisScan(DriverLicenseData(lastName: 'NOM-LU'));
          await notifier.saveConstatDriverDraft(
            fullName: 'NOM-CORRIGÉ PRÉNOM-FICTIF',
            firstName: 'PRÉNOM-FICTIF',
            lastName: 'NOM-CORRIGÉ',
            licenseNumber: '01/999999',
            nationalId: '00009876',
            birthPlace: 'VILLE FICTIVE',
            dateOfBirth: '01/02/1992',
            issueDate: '23/06/2020',
            expiryDate: '23/06/2030',
            category: 'BE',
            reviewedPermit: true,
          );
          expect(
            container.read(localBackendNoticeProvider),
            contains('Conflit'),
          );
          expect(backend.journal('/constats/draft_1')?['etag'], '"draft-1"');
          expect(
            transport.calls.where(
              (request) => request.path.endsWith('/recapture'),
            ),
            hasLength(1),
          );
          expect(
            transport.calls.where(
              (request) =>
                  request.method == 'PATCH' &&
                  request.path == '/constats/draft_1',
            ),
            isEmpty,
          );

          final stale = decodeDraft(rawDraft(), 'owner');
          await notifier.openLocalBackendDraft(stale);
          expect(
            container
                .read(appSessionProvider)
                .activeConstat
                ?.driverSnapshot?['lastName'],
            'NOM-CORRIGÉ',
          );

          final resumed = ProviderContainer(
            overrides: [
              localBackendProvider.overrideWithValue(backend),
              localDraftServiceProvider.overrideWithValue(drafts),
            ],
          );
          addTearDown(resumed.dispose);
          resumed.read(localAuthProvider.notifier).state = {
            'uid': 'owner',
            'email': 'test@axiora.invalid',
          };
          resumed.listen(appSessionProvider, (_, _) {});
          await settle();
          final state = resumed.read(appSessionProvider);
          expect(
            state.activeConstat?.driverSnapshot?['lastName'],
            'NOM-CORRIGÉ',
          );
          expect(state.activeConstat?.driverSnapshot?['licenseCategory'], 'BE');
          expect(
            state.activeConstat?.driverSnapshot?['licenseExpiryDate'],
            startsWith('2030-06-23'),
          );
          expect(state.scans.single.extractedData?['lastName'], 'NOM-CORRIGÉ');
          expect(state.scans.single.extractedData?['nationalId'], '00009876');
          await resumed
              .read(appSessionProvider.notifier)
              .saveConstatDriverDraft(
                fullName: 'NOM-CORRIGÉ PRÉNOM-FICTIF',
                licenseNumber: '01/999999',
                nationalId: '00009876',
                officialAddress: 'Adresse fictive',
                issueDate: '23/06/2020',
              );
          final persisted = drafts.getDraft('owner')!.constat;
          expect(persisted.driverSnapshot?['licenseCategory'], 'BE');
          expect(persisted.driverSnapshot?['birthPlace'], 'VILLE FICTIVE');
          expect(persisted.officialForm.partyA.driverLastName, 'NOM-CORRIGÉ');
        },
      );
      test(
        'cache prevents a second creation and discard preserves original',
        () async {
          final notifier = container.read(appSessionProvider.notifier);
          await notifier.startDraftConstat();
          await notifier.startDraftConstat();
          expect(transport.calls.where((o) => o.method == 'POST').length, 1);
          await notifier.discardActiveDraft();
          expect(drafts.getDraft('owner')!.constat.id, 'draft_1');
          expect(
            container.read(appSessionProvider).activeConstat!.id,
            'draft_1',
          );
        },
      );
      test('changing local accounts replaces the notification inbox', () async {
        final previous = transport.handler!;
        transport.handler = (request) async {
          if (request.path != '/notifications') return previous(request);
          final owner = backend.owner!;
          return (
            200,
            <String, dynamic>{
              'notifications': [
                {
                  'id': 'notification-$owner',
                  'owner_uid': 'party-a',
                  'constat_id': 'draft_1',
                  'type': 'constat_approval_requested',
                  'title': 'Demande de constat',
                  'body': 'Un constat est disponible.',
                  'created_at': '2026-11-09T10:00:00Z',
                },
              ],
            },
            null,
          );
        };
        container.listen(notificationsProvider, (_, _) {});
        await settle();
        expect(
          container.read(notificationsProvider).notifications.single.userId,
          'owner',
        );
        backend.owner = 'other-owner';
        container.read(localAuthProvider.notifier).state = {
          'uid': 'other-owner',
        };
        expect(container.read(notificationsProvider).notifications, isEmpty);
        await settle();
        expect(
          container.read(notificationsProvider).notifications.single.id,
          'notification-other-owner',
        );
      });
      test(
        'B review loads through Fastify with no Firebase initialization',
        () async {
          final previous = transport.handler!;
          transport.handler = (o) async => !o.path.endsWith('/party-view')
              ? previous(o)
              : (
                  200,
                  <String, dynamic>{
                    ...rawDraft(),
                    'status': 'submitted',
                    'approval_status': 'pending',
                    'submitted_at': '2026-11-09T10:00:00Z',
                    'party_b_uid': 'owner',
                    'current_revision': 1,
                    'version': 2,
                    'party_b_profiles': {
                      'driver_snapshot': {
                        'fullName': 'B',
                        'signature': [
                          {'x': 0.1, 'y': 0.2},
                        ],
                      },
                    },
                  },
                  null,
                );
          await container
              .read(appSessionProvider.notifier)
              .loadCrossUserConstatIntoState('party-a', 'draft_1');
          final review = container
              .read(appSessionProvider)
              .crossUserReviewConstat!;
          expect(review.userId, 'party-a');
          expect(review.approvalRequestedToUid, 'owner');
          expect(review.partyBDriverSnapshot!['fullName'], 'B');
          expect(
            transport.calls.any(
              (o) => o.path == '/constats/party-a/draft_1/party-view',
            ),
            true,
          );
        },
      );
      test(
        'local correction requires new confirmation and completes without Firebase',
        () async {
          final raw = <String, dynamic>{
            ...rawDraft(),
            'status': 'submitted',
            'approval_status': 'correction',
            'submitted_at': '2026-01-01T00:00:00Z',
            'current_revision': 1,
            'accident_at': '2026-01-01T00:00:00Z',
            'accident_location': 'TEST',
            'party_a_profiles': {
              'insurance_snapshot': {
                'insuranceNumber': 'SYNTHETIC',
                'companyName': 'TEST',
              },
            },
            'corrections': [
              {
                'id': 'request-1',
                'cycle': 1,
                'reason': 'TEST',
                'requested_at': '2026-01-01T00:00:00Z',
                'requested_by': 'party-b',
              },
            ],
            'official_form': {
              'schema_version': 1,
              'has_injuries': false,
              'has_other_material_damage': false,
              'sketch': [
                {'x': 0.1, 'y': 0.1},
              ],
              'witnesses': [],
              'complementary': {},
              'party_a': {
                'driver_first_name': 'SYN',
                'driver_last_name': 'A',
                'driver_address': 'TEST',
                'license_number': 'SYN',
                'license_issue_date': '2020-01-01',
                'insured_first_name': 'SYN',
                'insured_last_name': 'A',
                'insured_address': 'TEST',
                'insured_phone_number': '123456',
                'plate_number': 'SYN',
                'brand': 'TEST',
                'vehicle_type_or_model': 'TEST',
                'company_name': 'TEST',
                'insurance_number': 'SYNTHETIC',
                'insurance_valid_from': '2026-01-01',
                'insurance_valid_to': '2027-01-01',
                'initial_impact_x': 0.1,
                'initial_impact_y': 0.2,
                'signature': [
                  {'x': 0.2, 'y': 0.2},
                ],
              },
              'party_b': {'signature': []},
            },
          };
          transport.handler = (o) async {
            if (o.method == 'GET') {
              return (
                200,
                <String, dynamic>{'constat': raw},
                '"correction-base"',
              );
            }
            expect(o.path, '/constats/draft_1/correction-resubmit');
            return (
              200,
              <String, dynamic>{
                'constat': {
                  ...raw,
                  'approval_status': 'pending',
                  'current_revision': 2,
                },
              },
              '"revision-2"',
            );
          };
          await backend.read('/constats/draft_1');
          final notifier = container.read(appSessionProvider.notifier);
          notifier.startCorrectionSession(decodeDraft(raw, 'owner'));
          expect(
            await notifier.submitCorrectionSession(),
            ConstatSubmitResult.signatureRequired,
          );
          notifier.saveSignatureDraft(
            signerName: 'SYN A',
            confirmed: true,
            signature: [const FormPoint(x: 0.3, y: 0.4)],
          );
          await settle();
          final result = await notifier.completeCorrectionSession('request-1');
          expect(result.submitResult, ConstatSubmitResult.success);
          expect(result.reconfirmed, true);
          expect(
            transport.calls.where(
              (o) => o.path.endsWith('/correction-resubmit'),
            ),
            hasLength(1),
          );
        },
      );
      test(
        'submission requires fresh confirmation and missing profiles never call Firebase',
        () async {
          final notifier = container.read(appSessionProvider.notifier);
          await notifier.startDraftConstat();
          transport.calls.clear();
          await settle();
          expect(
            await notifier.submitConstat(),
            ConstatSubmitResult.signatureRequired,
          );
          await expectLater(
            notifier.saveConfirmedDriverProfile(),
            throwsA(isA<StateError>()),
          );
          await settle();
          expect(
            transport.calls.where((c) => c.path.endsWith('/submit')),
            isEmpty,
          );
        },
      );
      testWidgets('successful invitation refreshes the existing B session', (
        tester,
      ) async {
        var claimed = false;
        transport.handler = (request) async {
          if (request.path == '/constat-invitations/claim') {
            expect(request.data, {'invitation': 'a' * 43});
            claimed = true;
            return (200, {'id': 'original-constat'}, null);
          }
          expect(request.path, '/notifications');
          return (
            200,
            {
              'notifications': [
                if (claimed)
                  {
                    'id': 'invitation-notification',
                    'owner_uid': 'party-a',
                    'constat_id': 'original-constat',
                    'type': 'constat_request',
                    'title': 'Nouveau constat à confirmer',
                    'body': 'Consultez le constat.',
                    'created_at': '2026-12-04T12:00:00Z',
                  },
              ],
            },
            null,
          );
        };
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: NotificationsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Aucune notification'), findsOneWidget);
        await tester.tap(find.text('Rejoindre un constat'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'a' * 43);
        await tester.tap(find.widgetWithText(FilledButton, 'Rejoindre'));
        await tester.pumpAndSettle();
        final notification = container
            .read(notificationsProvider)
            .notifications
            .single;
        expect(notification.ownerUid, 'party-a');
        expect(notification.constatId, 'original-constat');
        expect(notification.read, isFalse);
        expect(find.text('Nouveau constat à confirmer'), findsOneWidget);
        expect(
          transport.calls.where((request) => request.path == '/auth/login'),
          isEmpty,
        );
      });
    },
  );
}
