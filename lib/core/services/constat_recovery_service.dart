import '../models/models.dart';
import 'constat_submission_service.dart';
import 'local_draft_service.dart';

enum ConstatRecoveryDecision {
  resumeLocal,
  useRemoteDraft,
  retrySubmission,
  remoteSubmitted,
  cleanupRemoteSuccess,
  completeDiscard,
  retryDiscard,
  inconsistent,
  remoteUnavailable,
}

ConstatRecoveryDecision decideConstatRecovery({
  required LocalConstatDraft local,
  required RemoteConstatLookupResult? remote,
}) {
  if (remote == null) return ConstatRecoveryDecision.remoteUnavailable;

  if (remote.state == RemoteConstatState.submitted) {
    return local.syncStatus.isRemoteAuthoritative
        ? ConstatRecoveryDecision.cleanupRemoteSuccess
        : ConstatRecoveryDecision.remoteSubmitted;
  }

  if (local.syncStatus == LocalDraftSyncStatus.discardPending) {
    return remote.state == RemoteConstatState.missing
        ? ConstatRecoveryDecision.completeDiscard
        : ConstatRecoveryDecision.retryDiscard;
  }

  if (local.syncStatus.isRemoteAuthoritative) {
    return ConstatRecoveryDecision.inconsistent;
  }

  if (local.syncStatus != LocalDraftSyncStatus.draft) {
    return ConstatRecoveryDecision.retrySubmission;
  }

  if (remote.state == RemoteConstatState.missing || remote.constat == null) {
    return ConstatRecoveryDecision.resumeLocal;
  }

  final remoteDraft = remote.constat!;
  final localChangedAt = local.constat.updatedAt.isAfter(local.savedAt)
      ? local.constat.updatedAt
      : local.savedAt;
  return remoteDraft.updatedAt.isAfter(localChangedAt)
      ? ConstatRecoveryDecision.useRemoteDraft
      : ConstatRecoveryDecision.resumeLocal;
}

/// Merges by stable scan ID. The newest scan wins; an exact timestamp tie
/// favors the recovered copy because it may contain upload metadata written
/// immediately before a crash. Output ordering is deterministic.
List<DocumentScan> mergeRecoveredScans({
  required List<DocumentScan> existing,
  required List<DocumentScan> recovered,
}) {
  final merged = <String, DocumentScan>{};
  for (final scan in existing) {
    if (scan.id.isNotEmpty) merged[scan.id] = scan;
  }
  for (final scan in recovered) {
    if (scan.id.isEmpty) continue;
    final current = merged[scan.id];
    if (current == null || !current.updatedAt.isAfter(scan.updatedAt)) {
      merged[scan.id] = scan;
    }
  }
  final result = merged.values.toList()
    ..sort((left, right) {
      final byUpdatedAt = right.updatedAt.compareTo(left.updatedAt);
      return byUpdatedAt != 0 ? byUpdatedAt : left.id.compareTo(right.id);
    });
  return List<DocumentScan>.unmodifiable(result);
}

/// Lightweight UID/generation token used to reject detached async results
/// after an authentication change.
class AuthHydrationGeneration {
  int _generation = 0;
  String? _uid;

  int begin(String? uid) {
    _uid = uid;
    return ++_generation;
  }

  int get current => _generation;

  bool isCurrent({required String uid, required int generation}) {
    return _uid == uid && _generation == generation;
  }

  bool isCurrentGeneration(int generation) {
    return _generation == generation;
  }
}

enum DraftDiscardResult {
  success,
  nothingToDiscard,
  invalidOwner,
  remoteUnavailable,
  cleanupFailed,
}

class DraftDiscardResolution {
  const DraftDiscardResolution(this.result, {this.remoteSubmitted});

  final DraftDiscardResult result;
  final Constat? remoteSubmitted;
}

class ConstatDraftDiscardService {
  ConstatDraftDiscardService({
    required this.remote,
    required this.drafts,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ConstatRemotePersistence remote;
  final ConstatDraftPersistence drafts;
  final DateTime Function() _now;

  Future<DraftDiscardResolution> retryCleanup({
    required String currentUid,
    required String constatId,
    required bool Function() isCurrent,
  }) async {
    RemoteConstatLookupResult lookup;
    try {
      lookup = await remote
          .lookupConstat(ownerUid: currentUid, constatId: constatId)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      return const DraftDiscardResolution(DraftDiscardResult.remoteUnavailable);
    }

    final submitted = lookup.constat;
    if (!isCurrent() ||
        lookup.state != RemoteConstatState.submitted ||
        submitted == null ||
        submitted.userId != currentUid ||
        submitted.id != constatId) {
      return const DraftDiscardResolution(DraftDiscardResult.remoteUnavailable);
    }

    final evidence = (submitted.photoScansSnapshot ?? const [])
        .map(DocumentScan.tryFromJson)
        .whereType<DocumentScan>()
        .toList();
    if (!validateLinkedScans(
      constat: submitted.copyWith(supportingDocumentScanIds: const []),
      scans: evidence,
      requireRemotePhotos: true,
    ).isValid) {
      return const DraftDiscardResolution(DraftDiscardResult.remoteUnavailable);
    }

    try {
      await drafts.clearDraft(currentUid);
    } catch (_) {
      return DraftDiscardResolution(
        DraftDiscardResult.cleanupFailed,
        remoteSubmitted: submitted,
      );
    }
    return DraftDiscardResolution(
      DraftDiscardResult.success,
      remoteSubmitted: submitted,
    );
  }

  Future<DraftDiscardResolution> discard({
    required String currentUid,
    required Constat draft,
    required List<DocumentScan> scans,
    required String clientRequestId,
    bool Function()? isCurrent,
  }) async {
    if (currentUid.isEmpty ||
        draft.userId != currentUid ||
        draft.status != ConstatStatus.draft) {
      return const DraftDiscardResolution(DraftDiscardResult.invalidOwner);
    }

    bool current() => isCurrent?.call() ?? true;
    const unavailable = DraftDiscardResolution(DraftDiscardResult.remoteUnavailable);
    if (!current()) return unavailable;

    RemoteConstatLookupResult lookup;
    try {
      lookup = await remote
          .lookupConstat(ownerUid: currentUid, constatId: draft.id)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      if (!current()) return unavailable;
      await _markDiscardPending(currentUid, draft, scans, clientRequestId);
      return const DraftDiscardResolution(DraftDiscardResult.remoteUnavailable);
    }

    if (!current()) return unavailable;
    if (lookup.state == RemoteConstatState.submitted &&
        lookup.constat != null) {
      return _clearSubmittedLocal(
        currentUid,
        lookup.constat!,
        scans,
        clientRequestId,
      );
    }

    try {
      final deleted = await remote
          .deleteDraft(ownerUid: currentUid, constatId: draft.id)
          .timeout(const Duration(seconds: 10));
      if (deleted == RemoteDraftDeleteResult.submitted) {
        final raced = await remote
            .lookupConstat(ownerUid: currentUid, constatId: draft.id)
            .timeout(const Duration(seconds: 10));
        if (!current()) return unavailable;
        if (raced.state != RemoteConstatState.submitted ||
            raced.constat == null) {
          await _markDiscardPending(currentUid, draft, scans, clientRequestId);
          return const DraftDiscardResolution(
            DraftDiscardResult.remoteUnavailable,
          );
        }
        return _clearSubmittedLocal(
          currentUid,
          raced.constat!,
          scans,
          clientRequestId,
        );
      }
    } catch (_) {
      if (!current()) return unavailable;
      await _markDiscardPending(currentUid, draft, scans, clientRequestId);
      return const DraftDiscardResolution(DraftDiscardResult.remoteUnavailable);
    }

    if (!current()) return unavailable;
    try {
      await drafts.clearDraft(currentUid);
    } catch (_) {
      if (!current()) return unavailable;
      await _markDiscardPending(currentUid, draft, scans, clientRequestId);
      return const DraftDiscardResolution(DraftDiscardResult.cleanupFailed);
    }
    return const DraftDiscardResolution(DraftDiscardResult.success);
  }

  Future<DraftDiscardResolution> _clearSubmittedLocal(
    String uid,
    Constat submitted,
    List<DocumentScan> scans,
    String requestId,
  ) async {
    try {
      await drafts.saveDraft(
        userId: uid,
        constat: submitted,
        scans: scans,
        syncStatus: LocalDraftSyncStatus.synced,
        clientRequestId: requestId,
        clearError: true,
      );
      await drafts.clearDraft(uid);
    } catch (_) {
      try {
        await drafts.saveDraft(
          userId: uid,
          constat: submitted,
          scans: scans,
          syncStatus: LocalDraftSyncStatus.cleanupPending,
          errorCode: LocalDraftErrorCode.cleanupFailed,
          errorAt: _now(),
          clientRequestId: requestId,
        );
      } catch (_) {}
      return DraftDiscardResolution(
        DraftDiscardResult.cleanupFailed,
        remoteSubmitted: submitted,
      );
    }
    return DraftDiscardResolution(
      DraftDiscardResult.success,
      remoteSubmitted: submitted,
    );
  }

  Future<void> _markDiscardPending(
    String uid,
    Constat draft,
    List<DocumentScan> scans,
    String requestId,
  ) async {
    try {
      await drafts.saveDraft(
        userId: uid,
        constat: draft,
        scans: scans,
        syncStatus: LocalDraftSyncStatus.discardPending,
        errorCode: LocalDraftErrorCode.discardFailed,
        errorAt: _now(),
        clientRequestId: requestId,
      );
    } catch (_) {}
  }
}
