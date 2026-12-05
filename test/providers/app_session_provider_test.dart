import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/domain/constat/canonical_business_status.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/models/driver_profile.dart';
import 'package:smart_constat/core/models/insurance_profile.dart';
import 'package:smart_constat/core/models/official_constat_form.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/models/vehicle_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/constat_recovery_service.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/constat_evidence_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';

const _partyBFields = <String>['driver', 'vehicle', 'insurance'];

void main() {
  final baseTime = DateTime(2026, 8, 20, 10);

  UserProfile user(String uid) => UserProfile(
    id: uid,
    email: '$uid@example.com',
    isEmailVerified: true,
    createdAt: baseTime,
    updatedAt: baseTime,
  );

  Constat constat({
    String id = 'constat-1',
    String ownerUid = 'party-a',
    String assignedUid = 'party-b',
    ConstatStatus status = ConstatStatus.submitted,
    String approvalStatus = 'pending',
    String? adminReviewStatus,
    DateTime? updatedAt,
    List<String> photoScanIds = const [],
    List<String> supportingDocumentScanIds = const [],
    List<PartyBCorrectionRequest>? correctionRequests,
    String? accidentLocation,
    DateTime? accidentDateTime,
    OfficialConstatForm officialForm = const OfficialConstatForm(),
  }) => Constat(
    id: id,
    userId: ownerUid,
    referenceNumber: 'REF-$id',
    status: status,
    approvalStatus: approvalStatus,
    approvalRequestedToUid: assignedUid,
    adminReviewStatus: adminReviewStatus,
    photoScanIds: photoScanIds,
    supportingDocumentScanIds: supportingDocumentScanIds,
    partyBCorrectionRequests: correctionRequests,
    accidentLocation: accidentLocation,
    accidentDateTime: accidentDateTime,
    officialForm: officialForm,
    isAutoFilled: false,
    createdAt: baseTime,
    updatedAt: updatedAt ?? baseTime,
  );

  Constat signedCandidate({String driverAddress = 'Test address'}) => constat(
    status: ConstatStatus.draft,
    approvalStatus: 'none',
    assignedUid: '',
    accidentLocation: 'Test location',
    accidentDateTime: baseTime,
    officialForm: OfficialConstatForm(
      sketch: const [FormPoint(x: .3, y: .5)],
      partyA: OfficialPartyForm(
        driverFirstName: 'Test',
        driverLastName: 'Driver',
        driverAddress: driverAddress,
        licenseNumber: 'TEST',
        licenseIssueDate: baseTime,
        insuredFirstName: 'Test',
        insuredLastName: 'Driver',
        insuredAddress: 'Test address',
        insuredPhoneNumber: '123456',
        plateNumber: 'TEST',
        brand: 'Test',
        vehicleTypeOrModel: 'Test',
        companyName: 'Test',
        insuranceNumber: 'TEST',
        insuranceValidFrom: baseTime,
        insuranceValidTo: baseTime.add(const Duration(days: 30)),
        initialImpact: const FormPoint(x: .2, y: .4),
        signature: const [FormPoint(x: .1, y: .1)],
      ),
    ),
  ).copyWith(insuranceSnapshot: const {'insuranceNumber': 'TEST'});

  void confirm(AppSessionNotifier notifier) => notifier.saveSignatureDraft(
    signerName: 'Test Driver',
    confirmed: true,
    signature: const [FormPoint(x: .1, y: .1)],
  );

  DocumentScan scan(
    String id, {
    String uid = 'party-a',
    int minute = 0,
    String? note,
  }) => DocumentScan(
    id: id,
    userId: uid,
    scanType: DocumentScanType.vehiclePhoto,
    status: DocumentScanStatus.completed,
    source: 'camera',
    notes: note,
    createdAt: baseTime,
    updatedAt: baseTime.add(Duration(minutes: minute)),
  );

  ProviderContainer containerFor({
    required AppSessionState state,
    _FakeRemotePersistence? remote,
    LocalDraftService? drafts,
    ConstatEvidenceService? evidence,
  }) {
    final container = ProviderContainer(
      overrides: [
        appSessionProvider.overrideWith(() => _TestAppSessionNotifier(state)),
        constatRemotePersistenceProvider.overrideWithValue(
          remote ?? _FakeRemotePersistence(),
        ),
        localDraftServiceProvider.overrideWithValue(
          drafts ?? _FakeDraftService(),
        ),
        if (evidence != null)
          constatEvidenceServiceProvider.overrideWithValue(evidence),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('discard active dashboard draft', () {
    for (final remoteExists in [true, false]) {
      test('clears the active draft when remoteExists=$remoteExists', () async {
        final draft = constat(
          status: ConstatStatus.draft,
          approvalStatus: 'none',
          assignedUid: '',
        );
        final submitted = constat(id: 'submitted-1');
        final drafts = _FakeDraftService();
        final remote = _FakeRemotePersistence(
          lookupResult: remoteExists
              ? RemoteConstatLookupResult.found(draft)
              : const RemoteConstatLookupResult.missing(),
        );
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            activeConstat: draft,
            constats: [draft, submitted],
          ),
          remote: remote,
          drafts: drafts,
        );
        final notifier = container.read(appSessionProvider.notifier);

        expect(await notifier.discardActiveDraft(), DraftDiscardResult.success);

        final state = container.read(appSessionProvider);
        expect(state.activeConstat, isNull);
        expect(state.constats, [submitted]);
        expect(drafts.hasDraft('party-a'), isFalse);
        expect(
          await notifier.discardActiveDraft(),
          DraftDiscardResult.nothingToDiscard,
        );
        expect(remote.lookupCalls, 1);
      });
    }
  });

  group('Part 9 durable capture and submission', () {
    Future<
      ({
        Directory root,
        File image,
        LocalDraftService drafts,
        _MemoryDraftStore store,
      })
    >
    files() async {
      final root = await Directory.systemTemp.createTemp(
        'axiora-provider-evidence-',
      );
      addTearDown(() => root.delete(recursive: true));
      final image = await File(
        '${root.path}/picker.jpg',
      ).writeAsBytes([255, 216, 255, 1, 2, 3]);
      final store = _MemoryDraftStore();
      return (
        root: root,
        image: image,
        store: store,
        drafts: LocalDraftService(
          store,
          files: HiveLocalDraftFileStorage.atRoot(
            Directory('${root.path}/durable'),
          ),
        ),
      );
    }

    test('a driver without an address can be saved and submitted', () async {
      final f = await files();
      final remote = _FakeRemotePersistence();
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('party-a'),
          activeConstat: signedCandidate(driverAddress: ''),
        ),
        drafts: f.drafts,
        remote: remote,
      );
      final notifier = container.read(appSessionProvider.notifier);
      await notifier.saveConstatDriverDraft(
        fullName: 'Prénom Fictif',
        licenseNumber: 'TEST',
        nationalId: '00000000',
        updateOfficialName: true,
      );
      final saved = f.drafts.getDraft('party-a')!.constat;
      expect(saved.officialForm.partyA.driverAddress, isEmpty);
      expect(saved.officialForm.partyA.driverLastName, 'Fictif');
      expect(saved.driverSnapshot?['address'], isNull);

      confirm(notifier);
      expect(await notifier.submitConstat(), ConstatSubmitResult.success);
      expect(
        container.read(appSessionProvider).activeConstat?.officialForm.partyA.driverAddress,
        isEmpty,
      );
    });

    Future<DocumentScan> capture(AppSessionNotifier notifier, File image) =>
        notifier.recordDamagePhotoEvidence(
          label: 'Vehicle',
          source: 'gallery',
          localFilePath: image.path,
          annotatedImageUrl: null,
          damageDetected: false,
          extractedData: const {'analysisStatus': 'pending'},
          scanNote: '',
          evidenceNote: '',
        );
    Constat active() => constat(
      ownerUid: 'party-a',
      status: ConstatStatus.draft,
      approvalStatus: 'none',
      assignedUid: '',
    );
    Map<String, dynamic> uploaded(Map<String, dynamic> data) => {
      'id': data['scanId'],
      'userId': 'party-a',
      'scanType': 'vehicle_photo',
      'source': 'gallery',
      'status': 'completed',
      'uploadStatus': 'uploaded',
      'createdAt': baseTime.toIso8601String(),
      'updatedAt': baseTime.toIso8601String(),
      'evidence': {
        'version': 1,
        'constatId': 'constat-1',
        'storageProvider': 'firebase',
        'storageKey':
            'constat_evidence/v1/party-a/constat-1/${data['scanId']}/original',
        'contentType': 'image/jpeg',
        'sha256': '0' * 64,
        'byteLength': 6,
      },
    };

    test(
      'original and scan survive restart without any successful YOLO analysis',
      () async {
        final f = await files();
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            activeConstat: active(),
          ),
          drafts: f.drafts,
        );
        final original = await capture(
          container.read(appSessionProvider.notifier),
          f.image,
        );
        expect(original.fileUrl, isNull);
        expect(original.localFilePath, isNot(f.image.path));
        await f.image.delete();
        final restarted = LocalDraftService(f.store, files: f.drafts.files);
        final restored = (await restarted.loadDraft('party-a')).draft!;
        expect(restored.constat.photoScanIds, [original.id]);
        expect(await File(restored.scans.single.localFilePath!).readAsBytes(), [
          255,
          216,
          255,
          1,
          2,
          3,
        ]);
        expect(
          restored.scans.single.extractedData?['analysisStatus'],
          'pending',
        );
      },
    );
    test('concurrent captures preserve both ordered scan records', () async {
      final f = await files();
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('party-a'),
          activeConstat: active(),
        ),
        drafts: f.drafts,
      );
      final notifier = container.read(appSessionProvider.notifier);
      final captures = await Future.wait([
        capture(notifier, f.image),
        capture(notifier, f.image),
      ]);
      expect(
        f.drafts.getDraft('party-a')!.constat.photoScanIds,
        captures.map((s) => s.id).toList(),
      );
      expect(f.drafts.getDraft('party-a')!.scans.length, 2);
    });
    test(
      'Firestore failure after upload retains original and retry skips confirmed upload',
      () async {
        final f = await files();
        var uploads = 0;
        final remote = _FakeRemotePersistence(failSubmittedWrites: 1);
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            activeConstat: signedCandidate(),
          ),
          drafts: f.drafts,
          remote: remote,
          evidence: ConstatEvidenceService(
            invoke: (_, data) async {
              uploads++;
              return uploaded(data);
            },
          ),
        );
        final notifier = container.read(appSessionProvider.notifier);
        final original = await capture(notifier, f.image);
        confirm(notifier);
        expect(
          await notifier.submitConstat(),
          ConstatSubmitResult.remoteSaveFailed,
        );
        expect(uploads, 1);
        expect(await File(original.localFilePath!).exists(), isTrue);
        expect(f.drafts.getDraft('party-a')!.scans.single.evidence, isNotNull);
        expect(await notifier.submitConstat(), ConstatSubmitResult.success);
        expect(uploads, 1);
        expect(f.drafts.hasDraft('party-a'), isFalse);
        expect(await File(original.localFilePath!).exists(), isFalse);
      },
    );
    test(
      'backend upload failure is recoverable and duplicate submit shares one upload',
      () async {
        final f = await files();
        var uploads = 0;
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            activeConstat: signedCandidate(),
          ),
          drafts: f.drafts,
          evidence: ConstatEvidenceService(
            invoke: (_, data) async {
              uploads++;
              if (uploads == 1) throw const SocketException('offline');
              return uploaded(data);
            },
          ),
        );
        final notifier = container.read(appSessionProvider.notifier);
        final original = await capture(notifier, f.image);
        confirm(notifier);
        expect(
          await notifier.submitConstat(),
          ConstatSubmitResult.uploadFailed,
        );
        expect(await File(original.localFilePath!).exists(), isTrue);
        final outcomes = await Future.wait([
          notifier.submitConstat(),
          notifier.submitConstat(),
        ]);
        expect(outcomes, everyElement(ConstatSubmitResult.success));
        expect(uploads, 2);
      },
    );
    test(
      'account switch during upload cannot submit or replace new account state',
      () async {
        final f = await files();
        final entered = Completer<void>();
        final response = Completer<Map<String, dynamic>>();
        Map<String, dynamic>? payload;
        final remote = _FakeRemotePersistence();
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            activeConstat: signedCandidate(),
          ),
          drafts: f.drafts,
          remote: remote,
          evidence: ConstatEvidenceService(
            invoke: (_, data) {
              payload = data;
              entered.complete();
              return response.future;
            },
          ),
        );
        final notifier =
            container.read(appSessionProvider.notifier)
                as _TestAppSessionNotifier;
        final original = await capture(notifier, f.image);
        confirm(notifier);
        final result = notifier.submitConstat();
        await entered.future;
        notifier.switchUserForTesting(user('party-b'));
        response.complete(uploaded(payload!));
        expect(await result, ConstatSubmitResult.uploadFailed);
        expect(remote.submittedWrites, 0);
        expect(container.read(appSessionProvider).currentUser.id, 'party-b');
        expect(await File(original.localFilePath!).exists(), isTrue);
      },
    );
  });

  group('Part 9 correction evidence isolation', () {
    test(
      'capture survives restart; failed upload blocks reconfirm; retry preserves paused draft',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'axiora-correction-evidence-',
        );
        addTearDown(() => root.delete(recursive: true));
        final picker = await File(
          '${root.path}/picker.jpg',
        ).writeAsBytes([255, 216, 255]);
        final store = _MemoryDraftStore();
        final drafts = LocalDraftService(
          store,
          files: HiveLocalDraftFileStorage.atRoot(
            Directory('${root.path}/durable'),
          ),
        );
        final paused = constat(
          id: 'paused-draft',
          status: ConstatStatus.draft,
          approvalStatus: 'none',
        );
        await drafts.saveDraft(
          userId: 'party-a',
          constat: paused,
          scans: [],
          clientRequestId: 'paused-request',
        );
        final savedPaused = store.values['party-a'];
        final correction = constat(
          approvalStatus: 'correction',
          correctionRequests: [
            PartyBCorrectionRequest(
              id: 'active',
              requestedByUid: 'party-b',
              requestedAt: baseTime,
              reason: 'More photos',
            ),
          ],
        );
        final first = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            activeConstat: paused,
          ),
          drafts: drafts,
        );
        final firstNotifier = first.read(appSessionProvider.notifier);
        firstNotifier.startCorrectionSession(correction);
        final original = await firstNotifier.recordDamagePhotoEvidence(
          label: 'Detail',
          source: 'gallery',
          localFilePath: picker.path,
          annotatedImageUrl: null,
          damageDetected: false,
          extractedData: const {'analysisStatus': 'pending'},
          scanNote: '',
          evidenceNote: '',
        );
        await picker.delete();
        expect(store.values['party-a'], savedPaused);
        final cachedKey = store.values.keys.singleWhere(
          (key) => key != 'party-a',
        );
        final restarted = LocalDraftService(store, files: drafts.files);
        final remote = _FakeRemotePersistence();
        var uploads = 0;
        final second = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            activeConstat: paused,
          ),
          drafts: restarted,
          remote: remote,
          evidence: ConstatEvidenceService(
            invoke: (_, data) async {
              expect(data['correctionRequestId'], 'active');
              uploads++;
              if (uploads == 1) throw const SocketException('offline');
              return original
                  .copyWith(uploadStatus: DocumentUploadStatus.uploaded)
                  .toJson()
                ..['evidence'] = {
                  'version': 1,
                  'constatId': correction.id,
                  'storageProvider': 'firebase',
                  'storageKey':
                      'constat_evidence/v1/party-a/${correction.id}/${original.id}/original',
                  'contentType': 'image/jpeg',
                  'sha256': '0' * 64,
                  'byteLength': 3,
                };
            },
          ),
        );
        final notifier = second.read(appSessionProvider.notifier);
        notifier.startCorrectionSession(
          correction.copyWith(photoScanIds: [original.id]),
        );
        expect(second.read(appSessionProvider).activeConstat!.photoScanIds, [
          original.id,
        ]);
        expect(
          await File(
            second.read(appSessionProvider).scans.single.localFilePath!,
          ).readAsBytes(),
          [255, 216, 255],
        );
        expect(
          (await notifier.completeCorrectionSession('active')).submitResult,
          ConstatSubmitResult.uploadFailed,
        );
        expect(remote.resolveCalls, 0);
        expect(await File(original.localFilePath!).exists(), isTrue);
        expect(store.values['party-a'], savedPaused);
        expect(
          (await notifier.completeCorrectionSession('active')).isSuccess,
          isTrue,
        );
        expect(uploads, 2);
        expect(remote.resolveCalls, 1);
        expect(second.read(appSessionProvider).activeConstat!.id, paused.id);
        expect(store.values['party-a'], savedPaused);
        expect(store.values.containsKey(cachedKey), isFalse);
        expect(await File(original.localFilePath!).exists(), isFalse);
      },
    );
  });

  group('insurance scan field confidence propagation', () {
    test('non-empty map reaches active scan and preserves scan identity', () {
      final container = containerFor(
        state: AppSessionState(currentUser: user('insurance-user')),
      );
      final notifier = container.read(appSessionProvider.notifier);
      final started = notifier.startAssuranceScan(source: 'gallery');
      const confidence = <String, double>{
        'companyName': 0.25,
        'policyHolderName': 0.45,
        'contractNumber': 0.70,
        'vehicleRegistration': 0.90,
      };

      notifier.completeAssuranceScan(const {
        'contractNumber': 'SYNTHETIC-123',
      }, fieldConfidence: confidence);

      final completed = container.read(appSessionProvider).activeScan!;
      expect(completed.fieldConfidence, confidence);
      expect(completed.id, started.id);
      expect(completed.userId, started.userId);
      expect(completed.source, started.source);
      expect(completed.createdAt, started.createdAt);
    });

    test('provided empty map remains empty', () {
      final container = containerFor(
        state: AppSessionState(currentUser: user('insurance-user')),
      );
      final notifier = container.read(appSessionProvider.notifier);
      notifier.startAssuranceScan();

      notifier.completeAssuranceScan(const {
        'contractNumber': 'SYNTHETIC-123',
      }, fieldConfidence: const {});

      expect(
        container.read(appSessionProvider).activeScan!.fieldConfidence,
        isEmpty,
      );
    });

    test('null map produces a safe empty map', () {
      final container = containerFor(
        state: AppSessionState(currentUser: user('insurance-user')),
      );
      final notifier = container.read(appSessionProvider.notifier);
      notifier.startAssuranceScan();

      notifier.completeAssuranceScan(const {'contractNumber': 'SYNTHETIC-123'});

      expect(
        container.read(appSessionProvider).activeScan!.fieldConfidence,
        isEmpty,
      );
    });
  });

  group('cross-user constat lookup isolation', () {
    test('owner normal history lookup still works', () {
      final owned = constat(id: 'owned', ownerUid: 'party-a');
      final container = containerFor(
        state: AppSessionState(currentUser: user('party-a'), constats: [owned]),
      );

      expect(
        container.read(appSessionProvider.notifier).getConstatById('owned'),
        same(owned),
      );
    });

    test('assigned Party B can resolve an isolated cross-user review', () {
      final review = constat(id: 'shared');
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: review,
          crossUserReviewOwnerUid: 'party-a',
        ),
      );

      final notifier = container.read(appSessionProvider.notifier);
      expect(notifier.getConstatById('shared'), same(review));
      expect(container.read(appSessionProvider).constats, isEmpty);
    });

    test('a different ID cannot expose the cross-user review', () {
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(id: 'shared'),
          crossUserReviewOwnerUid: 'party-a',
        ),
      );

      expect(
        container.read(appSessionProvider.notifier).getConstatById('different'),
        isNull,
      );
    });

    test('clearing cross-user review makes it unreachable', () {
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(id: 'shared'),
          crossUserReviewOwnerUid: 'party-a',
        ),
      );
      final notifier = container.read(appSessionProvider.notifier);

      expect(notifier.getConstatById('shared'), isNotNull);
      notifier.clearCrossUserReviewState();
      expect(notifier.getConstatById('shared'), isNull);
    });

    test('stale previous-account review cannot be returned', () {
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('new-party-b'),
          crossUserReviewConstat: constat(
            id: 'shared',
            assignedUid: 'old-party-b',
          ),
          crossUserReviewOwnerUid: 'party-a',
        ),
      );

      expect(
        container.read(appSessionProvider.notifier).getConstatById('shared'),
        isNull,
      );
    });
  });

  group('Party B edit authorization and canonical state guard', () {
    for (final field in _partyBFields) {
      test('$field allows assigned Party B in waitingPartyB', () async {
        final remote = _FakeRemotePersistence();
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-b'),
            crossUserReviewConstat: constat(),
            crossUserReviewOwnerUid: 'party-a',
          ),
          remote: remote,
        );

        final saved = await _saveField(
          container.read(appSessionProvider.notifier),
          field,
        );

        expect(saved, isTrue);
        expect(remote.patchCalls, 1);
        final review = container
            .read(appSessionProvider)
            .crossUserReviewConstat;
        expect(_snapshotForField(review!, field), isNotNull);
      });

      final deniedCases = <String, AppSessionState>{
        'Party A': AppSessionState(
          currentUser: user('party-a'),
          crossUserReviewConstat: constat(assignedUid: 'party-a'),
          crossUserReviewOwnerUid: 'party-a',
        ),
        'outsider without review': AppSessionState(
          currentUser: user('outsider'),
        ),
        'wrong Party B': AppSessionState(
          currentUser: user('wrong-party-b'),
          crossUserReviewConstat: constat(),
          crossUserReviewOwnerUid: 'party-a',
        ),
        'accepted state': AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(approvalStatus: 'accepted'),
          crossUserReviewOwnerUid: 'party-a',
        ),
        'correction state': AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(approvalStatus: 'correction'),
          crossUserReviewOwnerUid: 'party-a',
        ),
        'rejected state': AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(approvalStatus: 'rejected'),
          crossUserReviewOwnerUid: 'party-a',
        ),
        'draft document': AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(status: ConstatStatus.draft),
          crossUserReviewOwnerUid: 'party-a',
        ),
        'admin-final state': AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(
            approvalStatus: 'accepted',
            adminReviewStatus: 'approved',
          ),
          crossUserReviewOwnerUid: 'party-a',
        ),
      };

      for (final deniedCase in deniedCases.entries) {
        test('$field denies ${deniedCase.key}', () async {
          final remote = _FakeRemotePersistence();
          final container = containerFor(
            state: deniedCase.value,
            remote: remote,
          );

          expect(
            await _saveField(
              container.read(appSessionProvider.notifier),
              field,
            ),
            isFalse,
          );
          expect(remote.patchCalls, 0);
        });
      }
    }

    test('driver write persists the complete canonical Party B side', () async {
      final remote = _FakeRemotePersistence();
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('party-b'),
          crossUserReviewConstat: constat(),
          crossUserReviewOwnerUid: 'party-a',
        ),
        remote: remote,
      );
      const signature = [FormPoint(x: .2, y: .3, startsStroke: true)];
      final officialParty = OfficialPartyForm(
        driverFirstName: 'Driver',
        driverLastName: 'Remote',
        insuredFirstName: 'Insured',
        insuredLastName: 'Different',
        plateNumber: 'PLATE-B',
        companyName: 'Insurer B',
        circumstanceIds: const ['PARKED'],
        initialImpact: const FormPoint(x: .4, y: .5),
        apparentDamage: 'Door',
        observations: 'Remote observation',
        signature: signature,
      );

      final saved = await container
          .read(appSessionProvider.notifier)
          .savePartyBDriverInfo(
            constatId: 'constat-1',
            fullName: 'Driver Remote',
            licenseNumber: 'LIC-B',
            nationalId: '',
            phoneNumber: '20000000',
            signature: signature,
            officialParty: officialParty,
          );

      expect(saved, isTrue);
      final review = container.read(appSessionProvider).crossUserReviewConstat!;
      expect(review.officialForm.partyB.insuredFirstName, 'Insured');
      expect(review.officialForm.partyB.circumstanceIds, ['PARKED']);
      expect(review.partyBDriverSnapshot?['officialParty'], isA<Map>());
      expect(remote.lastPatches?['partyBDriverSnapshot'], isA<Map>());
    });
  });

  group('correction request and explicit Party A reconfirmation', () {
    PartyBCorrectionRequest request(String id, {DateTime? resolvedAt}) =>
        PartyBCorrectionRequest(
          id: id,
          requestedByUid: 'party-b',
          requestedAt: baseTime,
          reason: 'Fix the location',
          resolvedAt: resolvedAt,
          resolvedByUid: resolvedAt == null ? null : 'party-a',
        );

    test(
      'new Party B correction request writes the canonical legacy value',
      () async {
        final remote = _FakeRemotePersistence();
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-b'),
            crossUserReviewConstat: constat(),
            crossUserReviewOwnerUid: 'party-a',
          ),
          remote: remote,
        );

        expect(
          await container
              .read(appSessionProvider.notifier)
              .requestCorrectionByPartyB('constat-1', 'Fix the location'),
          isTrue,
        );
        expect(remote.transitionCalls, 1);
        expect(remote.lastTransitionPatches?['approvalStatus'], 'correction');
        expect(
          remote.lastTransitionTarget,
          CanonicalBusinessStatus.correctionRequestedByPartyB,
        );
      },
    );

    AppSessionState correctionState() {
      final correction = constat(
        approvalStatus: 'correction',
        correctionRequests: [
          request('resolved', resolvedAt: baseTime),
          request('active'),
        ],
        accidentLocation: 'old location',
      );
      final pausedDraft = constat(
        id: 'paused-draft',
        status: ConstatStatus.draft,
        approvalStatus: 'none',
        assignedUid: '',
      );
      return AppSessionState(
        currentUser: user('party-a'),
        constats: [correction, pausedDraft],
        correctionSessionConstat: correction,
        activeConstat: correction.copyWith(
          status: ConstatStatus.draft,
          accidentLocation: 'fixed location',
        ),
        pausedDraftConstat: pausedDraft,
        pausedDraftScans: [scan('paused-scan')],
        scans: [scan('correction-scan')],
      );
    }

    test(
      'waitingPartyB -> correction -> exact reconfirm -> waitingPartyB restores paused state',
      () async {
        final remote = _FakeRemotePersistence();
        final container = containerFor(
          state: correctionState(),
          remote: remote,
        );
        final notifier = container.read(appSessionProvider.notifier);

        final completion = await notifier.completeCorrectionSession('active');

        expect(completion.isSuccess, isTrue);
        expect(remote.events, ['patch', 'resolve']);
        expect(remote.resolvedRequestId, 'active');
        expect(remote.lastResolvePatches?['approvalStatus'], 'pending');
        final state = container.read(appSessionProvider);
        expect(state.correctionSessionConstat, isNull);
        expect(state.activeConstat?.id, 'paused-draft');
        expect(state.scans.map((item) => item.id), ['paused-scan']);
        final corrected = notifier.getConstatById('constat-1');
        expect(corrected?.approvalStatus, 'pending');
        expect(corrected?.accidentLocation, 'fixed location');
        expect(
          corrected?.partyBCorrectionRequests?.last.resolvedByUid,
          'party-a',
        );
      },
    );

    test('failed correction save never calls reconfirm', () async {
      final remote = _FakeRemotePersistence(
        patchError: StateError('save failed'),
      );
      final container = containerFor(state: correctionState(), remote: remote);

      final completion = await container
          .read(appSessionProvider.notifier)
          .completeCorrectionSession('active');

      expect(completion.submitResult, ConstatSubmitResult.remoteSaveFailed);
      expect(completion.reconfirmed, isFalse);
      expect(remote.resolveCalls, 0);
      expect(
        container.read(appSessionProvider).correctionSessionConstat,
        isNotNull,
      );
    });

    test('failed reconfirm cannot report correction success', () async {
      final remote = _FakeRemotePersistence(
        resolveError: StateError('resolve failed'),
      );
      final container = containerFor(state: correctionState(), remote: remote);

      final completion = await container
          .read(appSessionProvider.notifier)
          .completeCorrectionSession('active');

      expect(completion.submitResult, ConstatSubmitResult.success);
      expect(completion.reconfirmed, isFalse);
      expect(completion.isSuccess, isFalse);
      expect(remote.resolveCalls, 1);
      expect(
        container.read(appSessionProvider).correctionSessionConstat,
        isNotNull,
      );
      expect(container.read(appSessionProvider).activeConstat?.id, 'constat-1');
    });

    test(
      'mismatched expected request ID performs no save or reconfirm',
      () async {
        final remote = _FakeRemotePersistence();
        final container = containerFor(
          state: correctionState(),
          remote: remote,
        );

        final completion = await container
            .read(appSessionProvider.notifier)
            .completeCorrectionSession('resolved');

        expect(completion.submitResult, ConstatSubmitResult.invalidDraft);
        expect(completion.reconfirmed, isFalse);
        expect(remote.patchCalls, 0);
        expect(remote.resolveCalls, 0);
      },
    );

    test('active correction lookup accepts only the strict valid shapes', () {
      final histories = <List<PartyBCorrectionRequest>>[
        const [],
        [request('resolved-a', resolvedAt: baseTime)],
        [request('resolved-a', resolvedAt: baseTime), request('active-b')],
        [
          request('resolved-a', resolvedAt: baseTime),
          request('resolved-b', resolvedAt: baseTime),
          request('active-c'),
        ],
      ];
      final expectedActiveIds = <String?>[null, null, 'active-b', 'active-c'];

      for (var index = 0; index < histories.length; index++) {
        final correction = constat(
          approvalStatus: 'correction',
          correctionRequests: histories[index],
        );
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            correctionSessionConstat: correction,
          ),
        );
        final notifier = container.read(appSessionProvider.notifier);

        expect(notifier.correctionHistoryInspection.isConsistent, isTrue);
        expect(notifier.activeCorrectionRequestId, expectedActiveIds[index]);
      }
    });

    test(
      'malformed correction histories expose a controlled inconsistent state',
      () async {
        final malformedHistories = <List<PartyBCorrectionRequest>>[
          [request('open-a'), request('resolved-b', resolvedAt: baseTime)],
          [request('open-a'), request('open-b')],
          [
            request('resolved-a', resolvedAt: baseTime),
            request('open-b'),
            request('resolved-c', resolvedAt: baseTime),
          ],
        ];

        for (final history in malformedHistories) {
          final correction = constat(
            approvalStatus: 'correction',
            correctionRequests: history,
          );
          final remote = _FakeRemotePersistence();
          final container = containerFor(
            state: AppSessionState(
              currentUser: user('party-a'),
              correctionSessionConstat: correction,
              activeConstat: correction.copyWith(status: ConstatStatus.draft),
            ),
            remote: remote,
          );
          final notifier = container.read(appSessionProvider.notifier);

          expect(notifier.correctionHistoryInspection.isConsistent, isFalse);
          expect(notifier.activeCorrectionRequestId, isNull);
          final completion = await notifier.completeCorrectionSession(
            history.first.id,
          );
          expect(completion.submitResult, ConstatSubmitResult.invalidDraft);
          expect(remote.patchCalls, 0);
          expect(remote.resolveCalls, 0);
        }
      },
    );
  });

  group('provider recovery integration', () {
    LocalConstatDraft localDraft(
      Constat value, {
      List<DocumentScan> scans = const [],
      DateTime? savedAt,
      String? clientRequestId,
      LocalDraftSyncStatus syncStatus = LocalDraftSyncStatus.draft,
    }) => LocalConstatDraft(
      constat: value,
      scans: scans,
      savedAt: savedAt ?? baseTime,
      clientRequestId: clientRequestId ?? value.id,
      syncStatus: syncStatus,
      retryCount: 0,
    );

    test(
      'restore brings back linked scans once and preserves unrelated current scans',
      () {
        final draft = constat(
          id: 'draft-x',
          status: ConstatStatus.draft,
          approvalStatus: 'none',
          assignedUid: '',
          photoScanIds: const ['x1'],
          supportingDocumentScanIds: const ['x2'],
        );
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a'),
            scans: [
              scan('x1', minute: 1, note: 'older'),
              scan('unrelated', minute: 4),
              scan('old-account', uid: 'previous-user', minute: 5),
            ],
            recovery: ConstatRecoveryState(
              status: ConstatRecoveryStatus.editableDraft,
              draft: draft,
              scans: [
                scan('x1', minute: 2, note: 'newer'),
                scan('x1', minute: 2, note: 'newer'),
                scan('x2', minute: 3),
                scan('not-linked', minute: 6),
                scan('foreign', uid: 'previous-user', minute: 7),
              ],
            ),
          ),
        );

        container.read(appSessionProvider.notifier).restoreLocalDraft();

        final state = container.read(appSessionProvider);
        expect(state.activeConstat?.id, 'draft-x');
        expect(state.scans.map((item) => item.id).toSet(), {
          'x1',
          'x2',
          'unrelated',
        });
        expect(state.scans.where((item) => item.id == 'x1'), hasLength(1));
        expect(
          state.scans.singleWhere((item) => item.id == 'x1').notes,
          'newer',
        );
        expect(state.scans.every((item) => item.userId == 'party-a'), isTrue);
      },
    );

    test('newer remote draft is the restored authoritative draft', () async {
      final local = constat(
        id: 'draft-x',
        status: ConstatStatus.draft,
        approvalStatus: 'none',
        assignedUid: '',
        updatedAt: baseTime,
        accidentLocation: 'local',
      );
      final remoteDraft = local.copyWith(
        updatedAt: baseTime.add(const Duration(minutes: 3)),
        accidentLocation: 'remote',
      );
      final drafts = _FakeDraftService(
        currentDraft: localDraft(
          local,
          savedAt: baseTime.add(const Duration(minutes: 1)),
        ),
      );
      final remote = _FakeRemotePersistence(
        lookupResult: RemoteConstatLookupResult.found(remoteDraft),
      );
      final container = containerFor(
        state: AppSessionState(currentUser: user('party-a')),
        drafts: drafts,
        remote: remote,
      );
      final notifier = container.read(appSessionProvider.notifier);

      await notifier.recoverLocalDraftForTesting('party-a');
      expect(
        container.read(appSessionProvider).recovery.draft?.accidentLocation,
        'remote',
      );
      notifier.restoreLocalDraft();
      expect(
        container.read(appSessionProvider).activeConstat,
        same(remoteDraft),
      );
    });

    test('newer local draft remains authoritative', () async {
      final local = constat(
        id: 'draft-x',
        status: ConstatStatus.draft,
        approvalStatus: 'none',
        assignedUid: '',
        updatedAt: baseTime.add(const Duration(minutes: 4)),
        accidentLocation: 'local',
      );
      final remoteDraft = local.copyWith(
        updatedAt: baseTime,
        accidentLocation: 'remote',
      );
      final drafts = _FakeDraftService(
        currentDraft: localDraft(local, savedAt: baseTime),
      );
      final remote = _FakeRemotePersistence(
        lookupResult: RemoteConstatLookupResult.found(remoteDraft),
      );
      final container = containerFor(
        state: AppSessionState(currentUser: user('party-a')),
        drafts: drafts,
        remote: remote,
      );

      await container
          .read(appSessionProvider.notifier)
          .recoverLocalDraftForTesting('party-a');

      expect(
        container.read(appSessionProvider).recovery.draft?.accidentLocation,
        'local',
      );
    });

    test('remote submitted is never restored as an editable draft', () async {
      final local = constat(
        id: 'draft-x',
        status: ConstatStatus.draft,
        approvalStatus: 'none',
        assignedUid: '',
      );
      final submitted = local.copyWith(status: ConstatStatus.submitted);
      final drafts = _FakeDraftService(currentDraft: localDraft(local));
      final remote = _FakeRemotePersistence(
        lookupResult: RemoteConstatLookupResult.found(submitted),
      );
      final container = containerFor(
        state: AppSessionState(currentUser: user('party-a')),
        drafts: drafts,
        remote: remote,
      );
      final notifier = container.read(appSessionProvider.notifier);

      await notifier.recoverLocalDraftForTesting('party-a');
      expect(
        container.read(appSessionProvider).recovery.status,
        ConstatRecoveryStatus.recoveredSubmitted,
      );
      expect(notifier.hasResumableLocalDraft(), isFalse);
      notifier.restoreLocalDraft();
      expect(container.read(appSessionProvider).activeConstat, isNull);
    });

    test('confirmed failed submission retries with the same request ID', () async {
      final draft = signedCandidate();
      final drafts = _FakeDraftService(
        currentDraft: localDraft(draft, clientRequestId: 'stable-request'),
      );
      final remote = _FakeRemotePersistence(failSubmittedWrites: 1);
      final container = containerFor(
        state: AppSessionState(currentUser: user('party-a'), activeConstat: draft),
        drafts: drafts,
        remote: remote,
      );
      final notifier = container.read(appSessionProvider.notifier);
      confirm(notifier);
      expect(await notifier.submitConstat(), ConstatSubmitResult.remoteSaveFailed);
      await notifier.recoverLocalDraftForTesting('party-a');
      expect(await notifier.retryRecoveredSubmission(), ConstatSubmitResult.success);
      expect(remote.submittedWrites, 2);
      expect(remote.clientRequestIds.whereType<String>(), ['stable-request']);
      expect(drafts.savedClientRequestIds, everyElement('stable-request'));
    });

    for (final validForm in [true, false]) {
      test('failed recovery requires Signature (valid form: $validForm)', () async {
        final draft = validForm
            ? signedCandidate()
            : signedCandidate().copyWith(accidentLocation: null);
        final local = localDraft(
          draft,
          clientRequestId: 'stable-request',
          syncStatus: LocalDraftSyncStatus.failed,
        );
        final drafts = _FakeDraftService(currentDraft: local);
        final remote = _FakeRemotePersistence();
        final container = containerFor(
          state: AppSessionState(currentUser: user('party-a')),
          drafts: drafts,
          remote: remote,
        );
        final notifier = container.read(appSessionProvider.notifier);
        await notifier.recoverLocalDraftForTesting('party-a');
        if (!validForm) {
          notifier.restoreLocalDraft();
          confirm(notifier);
          // Refresh the failed envelope to exercise retry with confirmation
          // present but an invalid form.
          drafts.currentDraft = localDraft(
            container.read(appSessionProvider).activeConstat!,
            clientRequestId: 'stable-request',
            syncStatus: LocalDraftSyncStatus.failed,
          );
          await notifier.recoverLocalDraftForTesting('party-a');
        }
        expect(await notifier.retryRecoveredSubmission(), ConstatSubmitResult.signatureRequired);
        expect(remote.submittedWrites, 0);
        expect(container.read(appSessionProvider).activeConstat?.id, draft.id);
        expect(drafts.currentDraft?.clientRequestId, 'stable-request');
      });
    }

    for (final scenario in ['verify', 'inconsistent', 'cleanup', 'discard']) {
      test('recovery action $scenario never submits or uploads', () async {
        final photos = scenario == 'cleanup' ? <DocumentScan>[] : [scan('photo')];
        final draft = signedCandidate().copyWith(
          photoScanIds: photos.map((photo) => photo.id).toList(),
        );
        final syncStatus = switch (scenario) {
          'cleanup' || 'inconsistent' => LocalDraftSyncStatus.cleanupPending,
          'discard' => LocalDraftSyncStatus.discardPending,
          _ => LocalDraftSyncStatus.draft,
        };
        final local = localDraft(draft, scans: photos, syncStatus: syncStatus);
        final drafts = _FakeDraftService(currentDraft: local);
        final remote = _FakeRemotePersistence(
          lookupResult: scenario == 'cleanup'
              ? RemoteConstatLookupResult.found(draft.copyWith(status: ConstatStatus.submitted))
              : RemoteConstatLookupResult.found(draft),
        )..failLookup = scenario == 'verify';
        var uploads = 0;
        final container = containerFor(
          state: AppSessionState(currentUser: user('party-a')),
          drafts: drafts,
          remote: remote,
          evidence: ConstatEvidenceService(invoke: (_, _) async {
            uploads++;
            throw StateError('Unexpected evidence upload');
          }),
        );
        final notifier = container.read(appSessionProvider.notifier);
        await notifier.recoverLocalDraftForTesting('party-a');
        expect(await notifier.retryRecoveredSubmission(), ConstatSubmitResult.recoveryUnavailable);
        if (scenario == 'verify' || scenario == 'inconsistent') {
          await notifier.retryRecoveryCheck();
          expect(drafts.currentDraft, same(local));
          expect(drafts.savedClientRequestIds, isEmpty);
        } else {
          if (scenario == 'cleanup') {
            final submitted = remote.lookupResult;
            remote.lookupResult = RemoteConstatLookupResult.found(draft);
            await notifier.retryRecoveryMaintenance();
            expect(drafts.currentDraft, same(local));
            remote.lookupResult = submitted;
          }
          await notifier.retryRecoveryMaintenance();
          expect(drafts.currentDraft, isNull);
        }
        expect(remote.deleteCalls, scenario == 'discard' ? 1 : 0);
        expect(remote.saveCalls, 0);
        expect(remote.submittedWrites, 0);
        expect(uploads, 0);
      });
    }

    test('account switch cannot retry the previous user request ID', () async {
      final previousUserDraft = constat(
        id: 'constat-A',
        status: ConstatStatus.draft,
        approvalStatus: 'none',
        assignedUid: '',
      );
      final remote = _FakeRemotePersistence();
      final drafts = _FakeDraftService();
      final container = containerFor(
        state: AppSessionState(
          currentUser: user('party-a'),
          recovery: ConstatRecoveryState(
            status: ConstatRecoveryStatus.failedSubmission,
            draft: previousUserDraft,
            clientRequestId: 'request-user-a',
          ),
        ),
        drafts: drafts,
        remote: remote,
      );
      final notifier = container.read(appSessionProvider.notifier);
      (notifier as _TestAppSessionNotifier).switchUserForTesting(
        user('party-b'),
      );

      expect(
        await notifier.retryRecoveredSubmission(),
        ConstatSubmitResult.invalidOwner,
      );
      expect(remote.lookupCalls, 0);
      expect(remote.saveCalls, 0);
      expect(drafts.savedClientRequestIds, isEmpty);
    });

  });

  group('official draft assembly and durable persistence', () {
    test(
      'confirmed Party A sources reach the canonical recovered draft',
      () async {
        final now = baseTime;
        final driver = DriverProfile(
          id: 'driver-a',
          userId: 'party-a',
          fullName: 'Mohamed Ayedi',
          licenseNumber: 'LIC-A',
          licenseIssueDate: DateTime(2020, 2, 3),
          address: 'Driver address',
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.confirmed,
          createdAt: now,
          updatedAt: now,
        );
        final vehicle = VehicleProfile(
          id: 'vehicle-a',
          userId: 'party-a',
          plateNumber: '123 TU 4567',
          brand: 'Peugeot',
          model: '208',
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.confirmed,
          createdAt: now,
          updatedAt: now,
        );
        final insurance = InsuranceProfile(
          id: 'insurance-a',
          userId: 'party-a',
          contractNumber: 'POL-A',
          companyName: 'STAR',
          insuredFullName: 'Mohamed Ayedi',
          insuredAddress: 'Insured address',
          startDate: DateTime(2026, 1, 1),
          endDate: DateTime(2026, 12, 31),
          agency: 'Tunis Centre',
          isPrimary: true,
          verificationStatus: ProfileVerificationStatus.confirmed,
          createdAt: now,
          updatedAt: now,
        );
        final drafts = _FakeDraftService();
        final container = containerFor(
          state: AppSessionState(
            currentUser: user('party-a').copyWith(
              phoneNumber: '20111222',
              mainDriverProfileId: driver.id,
              mainVehicleProfileId: vehicle.id,
              mainInsuranceProfileId: insurance.id,
            ),
            driverProfiles: [driver],
            vehicleProfiles: [vehicle],
            insuranceProfiles: [insurance],
            activeConstat: constat(
              status: ConstatStatus.draft,
              approvalStatus: 'none',
              assignedUid: '',
            ),
          ),
          drafts: drafts,
        );
        final notifier = container.read(appSessionProvider.notifier);

        await notifier.saveAccidentDetails(
          dateTime: DateTime(2026, 8, 20, 9, 30),
          location: 'Tunis',
          description: 'Collision',
          notes: 'Clear weather',
          extractedEntities: null,
        );
        await notifier.saveConstatDriverDraft(
          fullName: driver.fullName,
          licenseNumber: driver.licenseNumber!,
          nationalId: 'CIN-A',
        );
        await notifier.saveConstatVehicleDraft(
          plateNumber: vehicle.plateNumber,
          brand: vehicle.brand!,
          manufacturerType: '204',
          vin: 'VF1ABCD3141592650',
        );
        await notifier.saveConfirmedConstatPartyAInsurance(
          insurance.copyWith(
            vehicleSerialNumber: 'VF1ABCD3141592651',
          ),
        );
        await notifier.saveConstatInsuranceDraft(
          insuranceNumber: insurance.contractNumber,
          companyName: insurance.companyName,
          policyHolderName: insurance.insuredFullName!,
          insuredAddress: 'Edited insured address',
          startDate: '02/01/2026',
          endDate: '30/12/2026',
          policyType: 'standard',
        );
        final assembled = container.read(appSessionProvider).activeConstat!;
        await notifier.saveOfficialForm(
          assembled.officialForm.copyWith(
            witnesses: const [Witness(name: 'Witness One')],
            partyA: assembled.officialForm.partyA.copyWith(
              initialImpact: const FormPoint(x: .2, y: .4),
              circumstanceIds: const ['PARKED'],
              observations: 'Observation A',
              apparentDamage: 'Door',
              signature: const [FormPoint(x: .1, y: .1)],
            ),
            sketch: const [FormPoint(x: .3, y: .5)],
            complementary: const ComplementaryDeclaration(
              detailedAccidentCircumstances: 'Page 2 details',
            ),
          ),
        );

        final recovered = drafts.currentDraft!.constat;
        final a = recovered.officialForm.partyA;
        expect(recovered.accidentDateTime, DateTime(2026, 8, 20, 9, 30));
        expect(recovered.accidentLocation, 'Tunis');
        expect(a.driverFirstName, 'Mohamed');
        expect(a.driverLastName, 'Ayedi');
        expect(a.driverFullName, 'Mohamed Ayedi');
        expect(a.driverAddress, 'Driver address');
        expect(a.licenseNumber, 'LIC-A');
        expect(a.licenseIssueDate, DateTime(2020, 2, 3));
        expect(a.insuredFirstName, 'Mohamed');
        expect(a.insuredLastName, 'Ayedi');
        expect(a.insuredAddress, 'Edited insured address');
        expect(a.insuredPhoneNumber, '20111222');
        expect(a.plateNumber, '123 TU 4567');
        expect(a.brand, 'Peugeot');
        expect(a.vehicleTypeOrModel, '204');
        expect(recovered.vehicleSnapshot?['vin'], 'VF1ABCD3141592650');
        expect(recovered.insuranceSnapshot?['vehicleSerialNumber'], 'VF1ABCD3141592651');
        expect(recovered.partyAInsuranceSnapshot?['vehicleSerialNumber'], 'VF1ABCD3141592651');
        expect(recovered.vehicleSnapshot?['model'], '208');
        expect(a.companyName, 'STAR');
        expect(a.insuranceNumber, 'POL-A');
        expect(a.insuranceValidFrom, DateTime(2026, 1, 2));
        expect(a.insuranceValidTo, DateTime(2026, 12, 30));
        expect(recovered.officialForm.witnesses, hasLength(1));
        expect(recovered.officialForm.sketch, hasLength(1));
        expect(a.initialImpact, isNotNull);
        expect(a.circumstanceIds, ['PARKED']);
        expect(a.observations, 'Observation A');
        expect(
          recovered.officialForm.complementary.detailedAccidentCircumstances,
          'Page 2 details',
        );
        expect(
          recovered.officialForm.validationErrors(
            accidentDateTime: recovered.accidentDateTime,
            location: recovered.accidentLocation,
          ),
          isEmpty,
        );
      },
    );
  });
}

class _TestAppSessionNotifier extends AppSessionNotifier {
  _TestAppSessionNotifier(this.initialState);

  final AppSessionState initialState;

  @override
  AppSessionState build() => initialState;

  void switchUserForTesting(UserProfile profile) {
    state = state.copyWith(currentUser: profile);
  }
}

Future<bool> _saveField(AppSessionNotifier notifier, String field) {
  return switch (field) {
    'driver' => notifier.savePartyBDriverInfo(
      constatId: 'constat-1',
      fullName: 'Driver B',
      licenseNumber: 'LIC-B',
      nationalId: 'NID-B',
      phoneNumber: '20000000',
    ),
    'vehicle' => notifier.savePartyBVehicleInfo(
      constatId: 'constat-1',
      brand: 'Brand',
      model: 'Model',
      plateNumber: 'PLATE-B',
      vin: 'VIN-B',
    ),
    'insurance' => notifier.savePartyBInsuranceInfo(
      constatId: 'constat-1',
      companyName: 'Insurer B',
      insuranceNumber: 'INS-B',
      policyHolderName: 'Driver B',
      policyType: 'standard',
    ),
    _ => throw ArgumentError.value(field),
  };
}

Map<String, dynamic>? _snapshotForField(Constat constat, String field) {
  return switch (field) {
    'driver' => constat.partyBDriverSnapshot,
    'vehicle' => constat.partyBVehicleSnapshot,
    'insurance' => constat.partyBInsuranceSnapshot,
    _ => throw ArgumentError.value(field),
  };
}

class _FakeRemotePersistence implements ConstatRemotePersistence {
  _FakeRemotePersistence({
    this.patchError,
    this.resolveError,
    this.lookupResult = const RemoteConstatLookupResult.missing(),
    this.failSubmittedWrites = 0,
  });

  final Object? patchError;
  final Object? resolveError;
  RemoteConstatLookupResult lookupResult;
  int failSubmittedWrites;
  int submittedWrites = 0;
  int patchCalls = 0;
  int transitionCalls = 0;
  int resolveCalls = 0;
  int lookupCalls = 0;
  int deleteCalls = 0;
  bool failLookup = false;
  int saveCalls = 0;
  final List<String> events = [];
  final List<String> savedConstatIds = [];
  final List<String?> clientRequestIds = [];
  Map<String, dynamic>? lastTransitionPatches;
  Map<String, dynamic>? lastPatches;
  CanonicalBusinessStatus? lastTransitionTarget;
  String? resolvedRequestId;
  Map<String, dynamic>? lastResolvePatches;

  @override
  Future<void> patchConstatFields({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> patches,
  }) async {
    patchCalls += 1;
    lastPatches = patches;
    events.add('patch');
    if (patchError != null) throw patchError!;
  }

  @override
  Future<void> executePartyBTransition({
    required String ownerUid,
    required String constatId,
    required String actorUid,
    required CanonicalBusinessStatus expectedState,
    required CanonicalBusinessStatus targetState,
    required Map<String, dynamic> patches,
    Map<String, dynamic>? newCorrectionRequest,
  }) async {
    transitionCalls += 1;
    lastTransitionPatches = patches;
    lastTransitionTarget = targetState;
  }

  @override
  Future<void> resolveActiveCorrectionRequest({
    required String ownerUid,
    required String constatId,
    required String actorUid,
    required String requestId,
    required CanonicalBusinessStatus expectedState,
    required CanonicalBusinessStatus targetState,
    required Map<String, dynamic> additionalPatches,
  }) async {
    resolveCalls += 1;
    events.add('resolve');
    resolvedRequestId = requestId;
    lastResolvePatches = additionalPatches;
    if (resolveError != null) throw resolveError!;
  }

  @override
  Future<RemoteConstatLookupResult> lookupConstat({
    required String ownerUid,
    required String constatId,
  }) async {
    lookupCalls += 1;
    if (failLookup) throw StateError('synthetic lookup failure');
    return lookupResult;
  }

  @override
  Future<void> saveConstat(Constat constat, {String? clientRequestId}) async {
    if (constat.status == ConstatStatus.submitted) {
      submittedWrites++;
      if (failSubmittedWrites > 0) {
        failSubmittedWrites--;
        throw StateError('synthetic submitted save failure');
      }
    }
    saveCalls += 1;
    savedConstatIds.add(constat.id);
    clientRequestIds.add(clientRequestId);
  }

  @override
  Future<RemoteDraftDeleteResult> deleteDraft({
    required String ownerUid,
    required String constatId,
  }) async {
    deleteCalls++;
    return RemoteDraftDeleteResult.deleted;
  }

  @override
  Future<void> appendCorrectionHistory({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> newRequest,
    required Map<String, dynamic> additionalPatches,
  }) async {}
}

class _MemoryDraftStore implements LocalDraftStore {
  final values = <String, String>{};
  @override
  String? read(String userId) => values[userId];
  @override
  bool contains(String userId) => values.containsKey(userId);
  @override
  Future<void> write(String userId, String value) async {
    values[userId] = value;
  }

  @override
  Future<void> delete(String userId) async {
    values.remove(userId);
  }
}

class _FakeDraftService implements LocalDraftService {
  _FakeDraftService({this.currentDraft});

  LocalConstatDraft? currentDraft;
  final List<String?> savedClientRequestIds = [];

  @override
  LocalDraftFileStorage get files => throw UnimplementedError();

  @override
  LocalConstatDraft? getDraft(String userId) => currentDraft;

  @override
  bool hasDraft(String userId) => currentDraft != null;

  @override
  LocalDraftLoadResult inspectDraft(String userId) => currentDraft == null
      ? const LocalDraftLoadResult.none()
      : LocalDraftLoadResult.available(currentDraft!);

  @override
  Future<LocalDraftLoadResult> loadDraft(String userId) async {
    return inspectDraft(userId);
  }

  @override
  Future<void> saveDraft({
    required String userId,
    required Constat constat,
    required List<DocumentScan> scans,
    LocalDraftSyncStatus syncStatus = LocalDraftSyncStatus.draft,
    bool incrementRetry = false,
    DateTime? attemptAt,
    LocalDraftErrorCode? errorCode,
    DateTime? errorAt,
    bool clearError = false,
    String? clientRequestId,
  }) async {
    savedClientRequestIds.add(clientRequestId);
    currentDraft = LocalConstatDraft(
      constat: constat,
      scans: scans,
      savedAt: DateTime.now(),
      clientRequestId: clientRequestId ?? constat.id,
      syncStatus: syncStatus,
      retryCount: currentDraft?.retryCount ?? 0,
    );
  }

  @override
  Future<void> clearDraft(String userId) async {
    currentDraft = null;
  }

  @override
  void logLoadFailure(LocalDraftLoadStatus status) {}
}
