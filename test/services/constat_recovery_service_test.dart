import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/services/constat_recovery_service.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';

void main() {
  final baseTime = DateTime(2026, 8, 13, 10);

  Constat constat({
    ConstatStatus status = ConstatStatus.draft,
    DateTime? updatedAt,
  }) => Constat(
    id: 'constat-1',
    userId: 'user-1',
    referenceNumber: 'CS-1',
    status: status,
    photoScanIds: const [],
    supportingDocumentScanIds: const [],
    isAutoFilled: false,
    createdAt: baseTime,
    updatedAt: updatedAt ?? baseTime,
  );

  LocalConstatDraft local(LocalDraftSyncStatus status) => LocalConstatDraft(
    constat: constat(),
    scans: const [],
    savedAt: baseTime.add(const Duration(minutes: 2)),
    clientRequestId: 'constat-1',
    syncStatus: status,
    retryCount: status == LocalDraftSyncStatus.failed ? 1 : 0,
  );

  group('deterministic remote/local reconciliation', () {
    test('local draft + remote missing resumes local', () {
      expect(
        decideConstatRecovery(
          local: local(LocalDraftSyncStatus.draft),
          remote: const RemoteConstatLookupResult.missing(),
        ),
        ConstatRecoveryDecision.resumeLocal,
      );
    });

    test('local draft + older remote draft resumes local', () {
      expect(
        decideConstatRecovery(
          local: local(LocalDraftSyncStatus.draft),
          remote: RemoteConstatLookupResult.found(constat()),
        ),
        ConstatRecoveryDecision.resumeLocal,
      );
    });

    test(
      'local draft + newer remote draft uses remote without blind write',
      () {
        expect(
          decideConstatRecovery(
            local: local(LocalDraftSyncStatus.draft),
            remote: RemoteConstatLookupResult.found(
              constat(updatedAt: baseTime.add(const Duration(minutes: 3))),
            ),
          ),
          ConstatRecoveryDecision.useRemoteDraft,
        );
      },
    );

    test('local draft + remote submitted makes remote authoritative', () {
      expect(
        decideConstatRecovery(
          local: local(LocalDraftSyncStatus.draft),
          remote: RemoteConstatLookupResult.found(
            constat(status: ConstatStatus.submitted),
          ),
        ),
        ConstatRecoveryDecision.remoteSubmitted,
      );
    });

    test('failed + remote submitted reconciles success without resend', () {
      expect(
        decideConstatRecovery(
          local: local(LocalDraftSyncStatus.failed),
          remote: RemoteConstatLookupResult.found(
            constat(status: ConstatStatus.submitted),
          ),
        ),
        ConstatRecoveryDecision.remoteSubmitted,
      );
    });

    test('failed + remote draft stays retryable', () {
      expect(
        decideConstatRecovery(
          local: local(LocalDraftSyncStatus.failed),
          remote: RemoteConstatLookupResult.found(constat()),
        ),
        ConstatRecoveryDecision.retrySubmission,
      );
    });

    test('cleanupPending + remote submitted performs cleanup only', () {
      expect(
        decideConstatRecovery(
          local: local(LocalDraftSyncStatus.cleanupPending),
          remote: RemoteConstatLookupResult.found(
            constat(status: ConstatStatus.submitted),
          ),
        ),
        ConstatRecoveryDecision.cleanupRemoteSuccess,
      );
    });

    test('cleanupPending + remote missing is preserved as inconsistent', () {
      expect(
        decideConstatRecovery(
          local: local(LocalDraftSyncStatus.cleanupPending),
          remote: const RemoteConstatLookupResult.missing(),
        ),
        ConstatRecoveryDecision.inconsistent,
      );
    });

    test(
      'remote unavailable preserves local without a destructive decision',
      () {
        expect(
          decideConstatRecovery(
            local: local(LocalDraftSyncStatus.failed),
            remote: null,
          ),
          ConstatRecoveryDecision.remoteUnavailable,
        );
      },
    );
  });

  group('multi-scan restoration', () {
    DocumentScan scan(String id, int minute, {String? fileUrl}) => DocumentScan(
      id: id,
      userId: 'user-1',
      scanType: DocumentScanType.vehiclePhoto,
      status: DocumentScanStatus.completed,
      uploadStatus: fileUrl == null
          ? DocumentUploadStatus.local
          : DocumentUploadStatus.uploaded,
      source: 'camera',
      fileUrl: fileUrl,
      createdAt: baseTime,
      updatedAt: baseTime.add(Duration(minutes: minute)),
    );

    test('zero scans remains empty', () {
      expect(
        mergeRecoveredScans(existing: const [], recovered: const []),
        isEmpty,
      );
    });

    test('one Hive-only scan is restored', () {
      final result = mergeRecoveredScans(
        existing: const [],
        recovered: <DocumentScan>[scan('one', 1)],
      );
      expect(result.map((item) => item.id), ['one']);
    });

    test('two Hive-only scans both survive', () {
      final result = mergeRecoveredScans(
        existing: const [],
        recovered: <DocumentScan>[scan('one', 1), scan('two', 2)],
      );
      expect(result.map((item) => item.id).toSet(), {'one', 'two'});
    });

    test('mixed existing and Hive scans all survive', () {
      final result = mergeRecoveredScans(
        existing: <DocumentScan>[scan('remote', 3), scan('shared', 1)],
        recovered: <DocumentScan>[scan('local', 2), scan('shared', 4)],
      );
      expect(result.map((item) => item.id).toSet(), {
        'remote',
        'shared',
        'local',
      });
      expect(result.first.id, 'shared');
    });

    test('duplicate IDs resolve to newest then recovered on exact tie', () {
      final newerRecovered = scan(
        'shared',
        4,
        fileUrl: 'https://example.invalid/recovered.jpg',
      );
      final result = mergeRecoveredScans(
        existing: <DocumentScan>[scan('shared', 3)],
        recovered: <DocumentScan>[
          scan('shared', 2),
          newerRecovered,
          newerRecovered.copyWith(cloudinaryPublicId: 'tie-wins'),
        ],
      );
      expect(result, hasLength(1));
      expect(result.single.fileUrl, isNotEmpty);
      expect(result.single.cloudinaryPublicId, 'tie-wins');
    });
  });

  test('auth generation rejects User A result after switch to User B', () {
    final guard = AuthHydrationGeneration();
    final userAGeneration = guard.begin('user-a');
    expect(guard.isCurrent(uid: 'user-a', generation: userAGeneration), isTrue);

    final userBGeneration = guard.begin('user-b');

    expect(
      guard.isCurrent(uid: 'user-a', generation: userAGeneration),
      isFalse,
    );
    expect(guard.isCurrent(uid: 'user-b', generation: userBGeneration), isTrue);
  });

  group('canonical draft discard', () {
    test('editable local and remote draft are discarded together', () async {
      final remote = _DiscardRemote(
        lookup: RemoteConstatLookupResult.found(constat()),
      );
      final drafts = _DiscardDrafts();

      final result =
          await ConstatDraftDiscardService(
            remote: remote,
            drafts: drafts,
          ).discard(
            currentUid: 'user-1',
            draft: constat(),
            scans: const [],
            clientRequestId: 'constat-1',
          );

      expect(result.result, DraftDiscardResult.success);
      expect(remote.deleteCalls, 1);
      expect(drafts.clearCalls, 1);
    });

    test('remote delete failure preserves local discard intent', () async {
      final remote = _DiscardRemote(
        lookup: RemoteConstatLookupResult.found(constat()),
        deleteError: StateError('offline'),
      );
      final drafts = _DiscardDrafts();

      final result =
          await ConstatDraftDiscardService(
            remote: remote,
            drafts: drafts,
          ).discard(
            currentUid: 'user-1',
            draft: constat(),
            scans: const [],
            clientRequestId: 'constat-1',
          );

      expect(result.result, DraftDiscardResult.remoteUnavailable);
      expect(drafts.clearCalls, 0);
      expect(drafts.statuses.last, LocalDraftSyncStatus.discardPending);
    });

    test('submitted remote is never deleted by local Nouveau', () async {
      final submitted = constat(status: ConstatStatus.submitted);
      final remote = _DiscardRemote(
        lookup: RemoteConstatLookupResult.found(submitted),
      );
      final drafts = _DiscardDrafts();

      final result =
          await ConstatDraftDiscardService(
            remote: remote,
            drafts: drafts,
          ).discard(
            currentUid: 'user-1',
            draft: constat(),
            scans: const [],
            clientRequestId: 'constat-1',
          );

      expect(result.result, DraftDiscardResult.success);
      expect(result.remoteSubmitted, same(submitted));
      expect(remote.deleteCalls, 0);
      expect(drafts.statuses, contains(LocalDraftSyncStatus.synced));
      expect(drafts.clearCalls, 1);
    });

    test('submitted remote cleanup failure becomes cleanupPending', () async {
      final remote = _DiscardRemote(
        lookup: RemoteConstatLookupResult.found(
          constat(status: ConstatStatus.submitted),
        ),
      );
      final drafts = _DiscardDrafts(clearError: StateError('disk'));

      final result =
          await ConstatDraftDiscardService(
            remote: remote,
            drafts: drafts,
            now: () => baseTime,
          ).discard(
            currentUid: 'user-1',
            draft: constat(),
            scans: const [],
            clientRequestId: 'constat-1',
          );

      expect(result.result, DraftDiscardResult.cleanupFailed);
      expect(remote.deleteCalls, 0);
      expect(drafts.statuses.last, LocalDraftSyncStatus.cleanupPending);
    });

    test('User A draft cannot be discarded from User B session', () async {
      final remote = _DiscardRemote(
        lookup: RemoteConstatLookupResult.found(constat()),
      );
      final drafts = _DiscardDrafts();

      final result =
          await ConstatDraftDiscardService(
            remote: remote,
            drafts: drafts,
          ).discard(
            currentUid: 'user-b',
            draft: constat(),
            scans: const [],
            clientRequestId: 'constat-1',
          );

      expect(result.result, DraftDiscardResult.invalidOwner);
      expect(remote.lookupCalls, 0);
      expect(drafts.clearCalls, 0);
    });
  });
}

class _DiscardRemote implements ConstatRemotePersistence {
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

  _DiscardRemote({required this.lookup, this.deleteError});

  final RemoteConstatLookupResult lookup;
  final Object? deleteError;
  int lookupCalls = 0;
  int deleteCalls = 0;

  @override
  Future<RemoteDraftDeleteResult> deleteDraft({
    required String ownerUid,
    required String constatId,
  }) async {
    deleteCalls += 1;
    if (deleteError != null) throw deleteError!;
    return RemoteDraftDeleteResult.deleted;
  }

  @override
  Future<RemoteConstatLookupResult> lookupConstat({
    required String ownerUid,
    required String constatId,
  }) async {
    lookupCalls += 1;
    return lookup;
  }

  @override
  Future<void> saveConstat(Constat constat, {String? clientRequestId}) async {}
}

class _DiscardDrafts implements ConstatDraftPersistence {
  _DiscardDrafts({this.clearError});

  final Object? clearError;
  int clearCalls = 0;
  final List<LocalDraftSyncStatus> statuses = [];

  @override
  Future<void> clearDraft(String userId) async {
    clearCalls += 1;
    if (clearError != null) throw clearError!;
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
    statuses.add(syncStatus);
  }
}
