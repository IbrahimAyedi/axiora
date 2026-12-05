import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/models/photo_evidence.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';

void main() {
  final createdAt = DateTime(2026, 8, 13, 10);

  Constat draft({
    String userId = 'user-1',
    List<String> photoScanIds = const [],
  }) => Constat(
    id: 'constat-stable-id',
    userId: userId,
    referenceNumber: 'CS-TEST-1',
    status: ConstatStatus.draft,
    photoScanIds: photoScanIds,
    supportingDocumentScanIds: photoScanIds,
    isAutoFilled: false,
    createdAt: createdAt,
    updatedAt: createdAt,
  );

  Constat submitted(Constat source) => source.copyWith(
    status: ConstatStatus.submitted,
    submittedAt: createdAt.add(const Duration(minutes: 5)),
    updatedAt: createdAt.add(const Duration(minutes: 5)),
  );

  DocumentScan uploadedScan(String id) => DocumentScan(
    id: id,
    userId: 'user-1',
    scanType: DocumentScanType.vehiclePhoto,
    status: DocumentScanStatus.completed,
    uploadStatus: DocumentUploadStatus.uploaded,
    source: 'camera',
    fileUrl: 'https://example.invalid/$id.jpg',
    cloudinaryPublicId: 'public-$id',
    evidence: PhotoEvidence(constatId: 'constat-stable-id',
      storageKey: 'constat_evidence/v1/user-1/constat-stable-id/$id/original',
      contentType: 'image/png', sha256: '0' * 64, byteLength: 12),
    createdAt: createdAt,
    updatedAt: createdAt,
  );

  test('pre-upload draft update preserves request identity and ignores trusted snapshot', () {
    final current = {'id': 'same', 'clientRequestId': 'stable', 'photoScanIds': ['photo'], 'updatedAt': 'before'};
    expect(draftWritePayload({...current, 'clientRequestId': 'wrong', 'updatedAt': 'after', 'photoScansSnapshot': []}, current),
      {'id': 'same', 'photoScanIds': ['photo'], 'updatedAt': 'after'});
    expect(draftWritePayload(current, current), isNull);
    final withoutRequest = Map<String, dynamic>.from(current)..remove('clientRequestId');
    expect(draftWritePayload(current, withoutRequest), isNull);
    expect(draftWritePayload(current, null)?['clientRequestId'], 'stable');
  });

  group('ConstatSubmissionService Phase 1B invariants', () {
    test(
      'remote failure keeps the draft and does not commit submitted state',
      () async {
        final events = <String>[];
        final local = _FakeDraftPersistence(events: events);
        final remote = _FakeRemotePersistence(
          events: events,
          saveError: StateError('remote write failed'),
        );
        final service = ConstatSubmissionService(
          remote: remote,
          drafts: local,
          now: () => createdAt,
        );
        final original = draft();
        var stateConstat = original;

        final result = await service.submit(
          draft: original,
          submitted: submitted(original),
          currentScans: () => const <DocumentScan>[],
          prepare: () async => true,
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (value) => stateConstat = value,
        );

        expect(result, ConstatSubmissionPersistenceResult.remoteSaveFailed);
        expect(local.hasStoredDraft, isTrue);
        expect(local.clearCalls, 0);
        expect(local.syncStatuses, <LocalDraftSyncStatus>[
          LocalDraftSyncStatus.pending,
          LocalDraftSyncStatus.uploading,
          LocalDraftSyncStatus.submitting,
          LocalDraftSyncStatus.failed,
        ]);
        expect(local.lastErrorCode, LocalDraftErrorCode.remoteSaveFailed);
        expect(stateConstat.status, ConstatStatus.draft);
      },
    );

    test('invalid owner fails before local or remote work', () async {
      final events = <String>[];
      final local = _FakeDraftPersistence(events: events);
      final remote = _FakeRemotePersistence(events: events);
      final service = ConstatSubmissionService(remote: remote, drafts: local);
      final original = draft(userId: '');

      final result = await service.submit(
        draft: original,
        submitted: submitted(original),
        currentScans: () => const <DocumentScan>[],
        prepare: () async => true,
        isSubmissionStillCurrent: () => true,
        onRemoteConfirmed: (_) => fail('must not commit invalid submission'),
      );

      expect(result, ConstatSubmissionPersistenceResult.invalidOwner);
      expect(local.saveCalls, 0);
      expect(remote.lookupCalls, 0);
      expect(remote.saveCalls, 0);
    });

    test(
      'success confirms remotely before clearing the recovery record',
      () async {
        final events = <String>[];
        final local = _FakeDraftPersistence(events: events);
        final remote = _FakeRemotePersistence(events: events);
        final service = ConstatSubmissionService(remote: remote, drafts: local);
        final original = draft();
        var stateConstat = original;

        final result = await service.submit(
          draft: original,
          submitted: submitted(original),
          currentScans: () => const <DocumentScan>[],
          prepare: () async => true,
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (value) {
            events.add('commitState');
            stateConstat = value;
          },
        );

        expect(result, ConstatSubmissionPersistenceResult.success);
        expect(remote.saveCalls, 1);
        expect(stateConstat.status, ConstatStatus.submitted);
        expect(local.hasStoredDraft, isFalse);
        expect(
          events.indexOf('remoteSave'),
          lessThan(events.indexOf('clearDraft')),
        );
        expect(
          events.indexOf('commitState'),
          lessThan(events.indexOf('clearDraft')),
        );
      },
    );

    test('fresh submission defaults request identity to constat ID', () async {
      final events = <String>[];
      final local = _FakeDraftPersistence(events: events);
      final remote = _FakeRemotePersistence(events: events);
      final service = ConstatSubmissionService(remote: remote, drafts: local);
      final original = draft();

      expect(
        await service.submit(
          draft: original,
          submitted: submitted(original),
          currentScans: () => const <DocumentScan>[],
          prepare: () async => true,
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (_) {},
        ),
        ConstatSubmissionPersistenceResult.success,
      );
      expect(remote.clientRequestIds, [original.id]);
      expect(local.clientRequestId, original.id);
    });

    test(
      'local clear failure persists cleanupPending and never resends',
      () async {
        final events = <String>[];
        final local = _FakeDraftPersistence(
          events: events,
          clearError: StateError('Hive clear failed'),
        );
        final remote = _FakeRemotePersistence(events: events);
        final service = ConstatSubmissionService(remote: remote, drafts: local);
        final original = draft();

        final result = await service.submit(
          draft: original,
          submitted: submitted(original),
          currentScans: () => const <DocumentScan>[],
          prepare: () async => true,
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (_) {},
        );

        expect(result, ConstatSubmissionPersistenceResult.localCleanupFailed);
        expect(remote.saveCalls, 1);
        expect(local.hasStoredDraft, isTrue);
        expect(local.syncStatuses, <LocalDraftSyncStatus>[
          LocalDraftSyncStatus.pending,
          LocalDraftSyncStatus.uploading,
          LocalDraftSyncStatus.submitting,
          LocalDraftSyncStatus.synced,
          LocalDraftSyncStatus.cleanupPending,
        ]);
        expect(local.lastErrorCode, LocalDraftErrorCode.cleanupFailed);
      },
    );

    test('local safety-save failure aborts before lookup or uploads', () async {
      final events = <String>[];
      final local = _FakeDraftPersistence(
        events: events,
        saveError: StateError('Hive save failed'),
      );
      final remote = _FakeRemotePersistence(events: events);
      final service = ConstatSubmissionService(remote: remote, drafts: local);
      var prepareCalled = false;
      final original = draft();

      final result = await service.submit(
        draft: original,
        submitted: submitted(original),
        currentScans: () => const <DocumentScan>[],
        prepare: () async {
          prepareCalled = true;
          return true;
        },
        isSubmissionStillCurrent: () => true,
        onRemoteConfirmed: (_) => fail('must not commit'),
      );

      expect(result, ConstatSubmissionPersistenceResult.localDraftSaveFailed);
      expect(prepareCalled, isFalse);
      expect(remote.lookupCalls, 0);
      expect(remote.saveCalls, 0);
      expect(local.clearCalls, 0);
    });
  });

  group('Phase 1C retry, transitions, and scan integrity', () {
    test('persists the successful state transition sequence', () async {
      final local = _FakeDraftPersistence(events: <String>[]);
      final remote = _FakeRemotePersistence(events: <String>[]);
      final service = ConstatSubmissionService(
        remote: remote,
        drafts: local,
        now: () => createdAt,
      );
      final original = draft(photoScanIds: const ['scan-1']);
      final scans = <DocumentScan>[uploadedScan('scan-1')];

      await service.submit(
        draft: original,
        submitted: submitted(original),
        currentScans: () => scans,
        prepare: () async => true,
        isSubmissionStillCurrent: () => true,
        onRemoteConfirmed: (_) {},
      );

      expect(local.syncStatuses, <LocalDraftSyncStatus>[
        LocalDraftSyncStatus.pending,
        LocalDraftSyncStatus.uploading,
        LocalDraftSyncStatus.submitting,
        LocalDraftSyncStatus.synced,
      ]);
      expect(local.retryCount, 1);
      expect(local.lastAttemptAt, createdAt);
    });

    test(
      'missing linked scan blocks submission and preserves recovery',
      () async {
        final local = _FakeDraftPersistence(events: <String>[]);
        final remote = _FakeRemotePersistence(events: <String>[]);
        final service = ConstatSubmissionService(remote: remote, drafts: local);
        final original = draft(photoScanIds: const ['missing-scan']);

        final result = await service.submit(
          draft: original,
          submitted: submitted(original),
          currentScans: () => const <DocumentScan>[],
          prepare: () async => true,
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (_) => fail('must not commit'),
        );

        expect(result, ConstatSubmissionPersistenceResult.missingLinkedScan);
        expect(remote.saveCalls, 0);
        expect(local.hasStoredDraft, isTrue);
        expect(local.lastErrorCode, LocalDraftErrorCode.missingScan);
      },
    );

    test(
      'remote submitted wins before upload and is never written again',
      () async {
        final events = <String>[];
        final original = draft();
        final remoteSubmitted = submitted(original);
        final local = _FakeDraftPersistence(events: events);
        final remote = _FakeRemotePersistence(
          events: events,
          lookupResult: RemoteConstatLookupResult.found(remoteSubmitted),
        );
        final service = ConstatSubmissionService(remote: remote, drafts: local);
        var prepareCalled = false;
        Constat? confirmed;

        final result = await service.submit(
          draft: original,
          submitted: remoteSubmitted,
          currentScans: () => const <DocumentScan>[],
          prepare: () async {
            prepareCalled = true;
            return true;
          },
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (value) => confirmed = value,
        );

        expect(result, ConstatSubmissionPersistenceResult.alreadySubmitted);
        expect(prepareCalled, isFalse);
        expect(remote.saveCalls, 0);
        expect(confirmed?.status, ConstatStatus.submitted);
        expect(local.hasStoredDraft, isFalse);
      },
    );

    test(
      'remote unavailable records a retryable failure without deletion',
      () async {
        final local = _FakeDraftPersistence(events: <String>[]);
        final remote = _FakeRemotePersistence(
          events: <String>[],
          lookupError: TimeoutException('offline'),
        );
        final service = ConstatSubmissionService(remote: remote, drafts: local);
        final original = draft();

        final result = await service.submit(
          draft: original,
          submitted: submitted(original),
          currentScans: () => const <DocumentScan>[],
          prepare: () async => true,
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (_) {},
        );

        expect(result, ConstatSubmissionPersistenceResult.remoteCheckFailed);
        expect(local.hasStoredDraft, isTrue);
        expect(
          local.lastErrorCode,
          LocalDraftErrorCode.reconciliationUnavailable,
        );
        expect(remote.saveCalls, 0);
      },
    );

    test(
      'retry uses the same identities, skips uploaded scans, and increments',
      () async {
        final local = _FakeDraftPersistence(events: <String>[]);
        final remote = _FakeRemotePersistence(
          events: <String>[],
          remainingSaveFailures: 1,
        );
        final service = ConstatSubmissionService(remote: remote, drafts: local);
        final original = draft(photoScanIds: const ['scan-1']);
        final scans = <DocumentScan>[uploadedScan('scan-1')];
        var uploadCalls = 0;

        Future<ConstatSubmissionPersistenceResult> attempt() => service.submit(
          draft: original,
          submitted: submitted(original),
          clientRequestId: original.id,
          currentScans: () => scans,
          prepare: () async {
            if (scans.any(
              (scan) => scan.uploadStatus != DocumentUploadStatus.uploaded,
            )) {
              uploadCalls += 1;
            }
            return true;
          },
          isSubmissionStillCurrent: () => true,
          onRemoteConfirmed: (_) {},
        );

        expect(
          await attempt(),
          ConstatSubmissionPersistenceResult.remoteSaveFailed,
        );
        expect(await attempt(), ConstatSubmissionPersistenceResult.success);
        expect(remote.savedConstatIds, everyElement(original.id));
        expect(remote.clientRequestIds, everyElement(original.id));
        expect(local.clientRequestId, original.id);
        expect(local.retryCount, 2);
        expect(uploadCalls, 0);
      },
    );
  });

  test('SingleFlight runs simultaneous submit invocations only once', () async {
    final gate = Completer<ConstatSubmissionPersistenceResult>();
    final singleFlight = SingleFlight<ConstatSubmissionPersistenceResult>();
    var workflowCalls = 0;

    Future<ConstatSubmissionPersistenceResult> workflow() {
      workflowCalls += 1;
      return gate.future;
    }

    final first = singleFlight.run(workflow);
    final second = singleFlight.run(workflow);

    expect(identical(first, second), isTrue);
    expect(workflowCalls, 1);

    gate.complete(ConstatSubmissionPersistenceResult.success);
    expect(await first, ConstatSubmissionPersistenceResult.success);
    expect(await second, ConstatSubmissionPersistenceResult.success);
  });

  test('a delayed background draft cannot regress remote submitted status', () {
    expect(
      mayPersistDraftOverRemoteStatus(ConstatStatus.submitted.value),
      isFalse,
    );
    expect(mayPersistDraftOverRemoteStatus(ConstatStatus.draft.value), isTrue);
    expect(mayPersistDraftOverRemoteStatus(null), isTrue);
  });

  group('strict correction history invariant', () {
    Map<String, dynamic> correctionRequest(
      String id, {
      bool resolved = false,
      String requester = 'party-b',
      String reason = 'Fix location',
    }) => <String, dynamic>{
      'id': id,
      'requestedByUid': requester,
      'requestedAt': createdAt.toIso8601String(),
      'reason': reason,
      if (resolved) 'resolvedAt': createdAt.toIso8601String(),
      if (resolved) 'resolvedByUid': 'user-1',
    };

    test('inspection recognizes all valid zero-or-one-active shapes', () {
      final cases = <List<dynamic>>[
        const [],
        [correctionRequest('resolved-a', resolved: true)],
        [
          correctionRequest('resolved-a', resolved: true),
          correctionRequest('active-b'),
        ],
        [
          correctionRequest('resolved-a', resolved: true),
          correctionRequest('resolved-b', resolved: true),
          correctionRequest('active-c'),
        ],
      ];
      final expectedActiveIds = <String?>[null, null, 'active-b', 'active-c'];

      for (var index = 0; index < cases.length; index++) {
        final inspection = inspectCorrectionHistory(cases[index]);
        expect(inspection.isConsistent, isTrue);
        expect(inspection.activeRequestId, expectedActiveIds[index]);
      }
    });

    test('resolution changes only the exact final unresolved request', () {
      final resolvedAt = DateTime(2026, 8, 20, 12);
      final original = <dynamic>[
        correctionRequest(
          'resolved-a',
          resolved: true,
          requester: 'party-b-a',
          reason: 'Original reason A',
        ),
        correctionRequest(
          'resolved-b',
          resolved: true,
          requester: 'party-b-b',
          reason: 'Original reason B',
        ),
        correctionRequest(
          'active-c',
          requester: 'party-b-c',
          reason: 'Original reason C',
        ),
      ];
      final before = original
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();

      final updated = resolveActiveCorrectionHistory(
        history: original,
        requestId: 'active-c',
        actorUid: 'user-1',
        resolvedAt: resolvedAt,
      );

      expect(updated, hasLength(before.length), reason: 'no history deletion');
      expect(
        updated.map((item) => item['id']),
        before.map((item) => item['id']),
        reason: 'no history reorder or final ID mutation',
      );
      expect(updated[0], before[0], reason: 'earlier reason/requester unchanged');
      expect(updated[1], before[1], reason: 'earlier request unchanged');
      expect(updated.last['id'], before.last['id']);
      expect(updated.last['reason'], before.last['reason']);
      expect(updated.last['requestedByUid'], before.last['requestedByUid']);
      expect(updated.last['resolvedAt'], resolvedAt.toIso8601String());
      expect(updated.last['resolvedByUid'], 'user-1');
      expect(original, before, reason: 'input history is not mutated');
    });

    test('rejects unresolved request followed by a resolved request', () {
      final inspection = inspectCorrectionHistory([
        correctionRequest('open-a'),
        correctionRequest('resolved-b', resolved: true),
      ]);
      expect(inspection.isConsistent, isFalse);
      expect(inspection.activeRequestId, isNull);
    });

    test('rejects multiple unresolved requests', () {
      final inspection = inspectCorrectionHistory([
        correctionRequest('open-a'),
        correctionRequest('open-b'),
      ]);
      expect(inspection.isConsistent, isFalse);
      expect(inspection.activeRequestId, isNull);
    });

    test('rejects resolved-open-resolved history', () {
      final inspection = inspectCorrectionHistory([
        correctionRequest('resolved-a', resolved: true),
        correctionRequest('open-b'),
        correctionRequest('resolved-c', resolved: true),
      ]);
      expect(inspection.isConsistent, isFalse);
      expect(inspection.activeRequestId, isNull);
    });

    test('resolution rejects a wrong expected request ID', () {
      expect(
        () => resolveActiveCorrectionHistory(
          history: [correctionRequest('active')],
          requestId: 'wrong',
          actorUid: 'user-1',
          resolvedAt: createdAt,
        ),
        throwsA(isA<RemoteConstatConfirmationException>()),
      );
    });

    test('resolution rejects an already resolved final request', () {
      expect(
        () => resolveActiveCorrectionHistory(
          history: [correctionRequest('resolved', resolved: true)],
          requestId: 'resolved',
          actorUid: 'user-1',
          resolvedAt: createdAt,
        ),
        throwsA(isA<RemoteConstatConfirmationException>()),
      );
    });

    test('append preserves resolved history and creates one final active', () {
      final history = <dynamic>[
        correctionRequest('resolved-a', resolved: true),
      ];
      final updated = appendActiveCorrectionHistory(
        history: history,
        newRequest: correctionRequest('active-b'),
      );

      expect(updated, hasLength(2));
      expect(updated.first, history.first);
      expect(inspectCorrectionHistory(updated).activeRequestId, 'active-b');
    });

    test('append rejects an existing unresolved request', () {
      expect(
        () => appendActiveCorrectionHistory(
          history: [correctionRequest('active-a')],
          newRequest: correctionRequest('active-b'),
        ),
        throwsA(isA<RemoteConstatConfirmationException>()),
      );
    });
  });
}

class _FakeRemotePersistence implements ConstatRemotePersistence {
  @override
  Future<void> executePartyBTransition({
    required String ownerUid,
    required String constatId,
    required String actorUid,
    required dynamic expectedState,
    required dynamic targetState,
    required Map<String, dynamic> patches,
    Map<String, dynamic>? newCorrectionRequest,
  }) async {}

  @override
  Future<void> resolveActiveCorrectionRequest({
    required String ownerUid,
    required String constatId,
    required String actorUid,
    required String requestId,
    required dynamic expectedState,
    required dynamic targetState,
    required Map<String, dynamic> additionalPatches,
  }) async {}

  @override
  Future<void> patchConstatFields({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> patches,
  }) async {}

  @override
  Future<void> appendCorrectionHistory({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> newRequest,
    required Map<String, dynamic> additionalPatches,
  }) async {}

  _FakeRemotePersistence({
    required this.events,
    this.saveError,
    this.lookupError,
    this.lookupResult = const RemoteConstatLookupResult.missing(),
    this.remainingSaveFailures = 0,
  });

  final List<String> events;
  final Object? saveError;
  final Object? lookupError;
  final RemoteConstatLookupResult lookupResult;
  int remainingSaveFailures;
  int saveCalls = 0;
  int lookupCalls = 0;
  final List<String> savedConstatIds = <String>[];
  final List<String?> clientRequestIds = <String?>[];

  @override
  Future<RemoteConstatLookupResult> lookupConstat({
    required String ownerUid,
    required String constatId,
  }) async {
    lookupCalls += 1;
    events.add('remoteLookup');
    if (lookupError != null) throw lookupError!;
    return lookupResult;
  }

  @override
  Future<void> saveConstat(Constat constat, {String? clientRequestId}) async {
    saveCalls += 1;
    events.add('remoteSave');
    savedConstatIds.add(constat.id);
    clientRequestIds.add(clientRequestId);
    if (remainingSaveFailures > 0) {
      remainingSaveFailures -= 1;
      throw StateError('remote write failed');
    }
    if (saveError != null) throw saveError!;
  }

  @override
  Future<RemoteDraftDeleteResult> deleteDraft({
    required String ownerUid,
    required String constatId,
  }) async => RemoteDraftDeleteResult.deleted;
}

class _FakeDraftPersistence implements ConstatDraftPersistence {
  _FakeDraftPersistence({
    required this.events,
    this.saveError,
    this.clearError,
  });

  final List<String> events;
  final Object? saveError;
  final Object? clearError;
  bool hasStoredDraft = true;
  int saveCalls = 0;
  int clearCalls = 0;
  int retryCount = 0;
  DateTime? lastAttemptAt;
  LocalDraftErrorCode? lastErrorCode;
  String? clientRequestId;
  final List<LocalDraftSyncStatus> syncStatuses = <LocalDraftSyncStatus>[];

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
    saveCalls += 1;
    events.add('save:${syncStatus.name}');
    if (saveError != null) throw saveError!;
    hasStoredDraft = true;
    syncStatuses.add(syncStatus);
    if (incrementRetry) retryCount += 1;
    lastAttemptAt = attemptAt ?? lastAttemptAt;
    lastErrorCode = clearError ? null : errorCode ?? lastErrorCode;
    this.clientRequestId = clientRequestId ?? this.clientRequestId;
  }

  @override
  Future<void> clearDraft(String userId) async {
    clearCalls += 1;
    events.add('clearDraft');
    if (clearError != null) throw clearError!;
    hasStoredDraft = false;
  }
}
