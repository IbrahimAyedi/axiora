import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import 'local_draft_service.dart';
import 'local_backend.dart';
import '../domain/constat/canonical_business_status.dart';
import '../domain/constat/canonical_constat_state_machine.dart';
import '../domain/constat/legacy_to_canonical_mapper.dart';

enum RemoteConstatState { missing, draft, submitted }

@immutable
class RemoteConstatLookupResult {
  const RemoteConstatLookupResult._(this.state, this.constat);

  const RemoteConstatLookupResult.missing()
    : this._(RemoteConstatState.missing, null);

  RemoteConstatLookupResult.found(Constat value)
    : this._(
        value.status == ConstatStatus.submitted
            ? RemoteConstatState.submitted
            : RemoteConstatState.draft,
        value,
      );

  final RemoteConstatState state;
  final Constat? constat;
}

enum RemoteDraftDeleteResult { deleted, missing, submitted }

/// Mandatory server persistence used by final submission and reconciliation.
abstract interface class ConstatRemotePersistence {
  Future<void> saveConstat(Constat constat, {String? clientRequestId});

  Future<RemoteConstatLookupResult> lookupConstat({
    required String ownerUid,
    required String constatId,
  });

  Future<RemoteDraftDeleteResult> deleteDraft({
    required String ownerUid,
    required String constatId,
  });

  Future<void> executePartyBTransition({
    required String ownerUid,
    required String constatId,
    required String actorUid,
    required CanonicalBusinessStatus expectedState,
    required CanonicalBusinessStatus targetState,
    required Map<String, dynamic> patches,
    Map<String, dynamic>? newCorrectionRequest,
  });

  Future<void> resolveActiveCorrectionRequest({
    required String ownerUid,
    required String constatId,
    required String actorUid,
    required String requestId,
    required CanonicalBusinessStatus expectedState,
    required CanonicalBusinessStatus targetState,
    required Map<String, dynamic> additionalPatches,
  });

  Future<void> patchConstatFields({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> patches,
  });

  Future<void> appendCorrectionHistory({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> newRequest,
    required Map<String, dynamic> additionalPatches,
  });
}

final constatRemotePersistenceProvider = Provider<ConstatRemotePersistence>(
  (ref) => LocalBackendConfig.enabled
      ? LocalConstatRemotePersistence(ref.read(localBackendProvider))
      : const FirestoreConstatRemotePersistence(),
);

class InvalidConstatOwnerException implements Exception {
  const InvalidConstatOwnerException();
}

class RemoteConstatConfirmationException implements Exception {
  const RemoteConstatConfirmationException();
}

class RemoteConstatAlreadySubmittedException implements Exception {
  const RemoteConstatAlreadySubmittedException();
}

bool mayPersistDraftOverRemoteStatus(Object? remoteStatus) {
  return remoteStatus != ConstatStatus.submitted.value;
}

/// Draft updates cannot establish/change a request ID under the frozen rules.
/// Unchanged writes are also denied; avoid emitting one after an upload retry.
Map<String, dynamic>? draftWritePayload(
  Map<String, dynamic> desired,
  Map<String, dynamic>? current,
) {
  final payload = Map<String, dynamic>.from(desired)
    ..remove('photoScansSnapshot');
  if (current == null) {
    return payload;
  }
  payload.remove('clientRequestId');
  bool equal(Object? left, Object? right) {
    if (left is Map && right is Map) {
      return left.length == right.length &&
          left.keys.every(
            (key) => right.containsKey(key) && equal(left[key], right[key]),
          );
    }
    if (left is List && right is List) {
      return left.length == right.length &&
          List.generate(
            left.length,
            (i) => i,
          ).every((i) => equal(left[i], right[i]));
    }
    return left == right;
  }

  if (payload.entries.every(
    (entry) =>
        current.containsKey(entry.key) &&
        equal(current[entry.key], entry.value),
  )) {
    return null;
  }
  return payload;
}

enum CorrectionHistoryConsistency { consistent, inconsistent }

@immutable
class CorrectionHistoryInspection {
  const CorrectionHistoryInspection._({
    required this.consistency,
    this.activeRequestId,
  });

  const CorrectionHistoryInspection.consistent({String? activeRequestId})
    : this._(
        consistency: CorrectionHistoryConsistency.consistent,
        activeRequestId: activeRequestId,
      );

  const CorrectionHistoryInspection.inconsistent()
    : this._(consistency: CorrectionHistoryConsistency.inconsistent);

  final CorrectionHistoryConsistency consistency;
  final String? activeRequestId;

  bool get isConsistent =>
      consistency == CorrectionHistoryConsistency.consistent;
}

/// Enforces the append-only correction-session shape shared by runtime and
/// Firestore Rules: all prior requests are resolved and, when present, the
/// sole unresolved request is the final history entry.
CorrectionHistoryInspection inspectCorrectionHistory(List<dynamic> history) {
  String? activeRequestId;

  for (var index = 0; index < history.length; index++) {
    final item = history[index];
    if (item is! Map) {
      return const CorrectionHistoryInspection.inconsistent();
    }

    final request = Map<String, dynamic>.from(item);
    final id = request['id'];
    if (id is! String || id.trim().isEmpty) {
      return const CorrectionHistoryInspection.inconsistent();
    }

    final resolvedAt = request['resolvedAt'];
    final resolvedByUid = request['resolvedByUid'];
    final isUnresolved = resolvedAt == null && resolvedByUid == null;
    final isResolved =
        resolvedAt is String &&
        resolvedAt.trim().isNotEmpty &&
        resolvedByUid is String &&
        resolvedByUid.trim().isNotEmpty;

    if (!isUnresolved && !isResolved) {
      return const CorrectionHistoryInspection.inconsistent();
    }
    if (isUnresolved) {
      if (index != history.length - 1 || activeRequestId != null) {
        return const CorrectionHistoryInspection.inconsistent();
      }
      activeRequestId = id;
    }
  }

  return CorrectionHistoryInspection.consistent(
    activeRequestId: activeRequestId,
  );
}

List<dynamic> resolveActiveCorrectionHistory({
  required List<dynamic> history,
  required String requestId,
  required String actorUid,
  required DateTime resolvedAt,
}) {
  final inspection = inspectCorrectionHistory(history);
  if (history.isEmpty ||
      !inspection.isConsistent ||
      inspection.activeRequestId != requestId ||
      actorUid.trim().isEmpty) {
    throw const RemoteConstatConfirmationException();
  }

  final updated = history
      .map((item) => Map<String, dynamic>.from(item as Map))
      .toList();
  final finalIndex = updated.length - 1;
  updated[finalIndex]['resolvedAt'] = resolvedAt.toIso8601String();
  updated[finalIndex]['resolvedByUid'] = actorUid;
  return updated;
}

List<dynamic> appendActiveCorrectionHistory({
  required List<dynamic> history,
  required Map<String, dynamic> newRequest,
}) {
  final currentInspection = inspectCorrectionHistory(history);
  if (!currentInspection.isConsistent ||
      currentInspection.activeRequestId != null) {
    throw const RemoteConstatConfirmationException();
  }

  final updated = <dynamic>[
    ...history.map((item) => Map<String, dynamic>.from(item as Map)),
    Map<String, dynamic>.from(newRequest),
  ];
  final updatedInspection = inspectCorrectionHistory(updated);
  final newRequestId = newRequest['id'];
  if (!updatedInspection.isConsistent ||
      newRequestId is! String ||
      updatedInspection.activeRequestId != newRequestId) {
    throw const RemoteConstatConfirmationException();
  }
  return updated;
}

class FirestoreConstatRemotePersistence implements ConstatRemotePersistence {
  const FirestoreConstatRemotePersistence();

  DocumentReference<Map<String, dynamic>> _document(
    String ownerUid,
    String constatId,
  ) {
    return FirebaseFirestore.instance
        .collection('users')
        .doc(ownerUid)
        .collection('constats')
        .doc(constatId);
  }

  @override
  Future<void> saveConstat(Constat constat, {String? clientRequestId}) async {
    final ownerUid = constat.userId.trim();
    if (ownerUid.isEmpty || constat.id.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }

    final document = _document(ownerUid, constat.id);
    final payload = <String, dynamic>{
      ...constat.toJson(includeReconstruction: false),
      if (clientRequestId != null && clientRequestId.trim().isNotEmpty)
        'clientRequestId': clientRequestId.trim(),
    }..remove('photoScansSnapshot'); // Trusted backend owns evidence snapshots.

    if (constat.status == ConstatStatus.draft) {
      // A transaction prevents any delayed draft write from regressing a
      // submitted server document with the same stable constat ID.
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final current = await transaction.get(document);
        if (current.exists &&
            !mayPersistDraftOverRemoteStatus(current.data()?['status'])) {
          return;
        }
        final update = draftWritePayload(payload, current.data());
        if (update != null) {
          transaction.set(document, update, SetOptions(merge: true));
        }
      });
      return;
    }

    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final current = await transaction.get(document);
      if (current.exists &&
          current.data()?['status'] == ConstatStatus.submitted.value) {
        throw const RemoteConstatAlreadySubmittedException();
      }
      final remotePhotos = current.data()?['photoScansSnapshot'];
      final scans = remotePhotos is List
          ? remotePhotos
                .map(DocumentScan.tryFromJson)
                .whereType<DocumentScan>()
                .toList()
          : <DocumentScan>[];
      for (final id in constat.photoScanIds) {
        if (!scans.any(
          (scan) =>
              scan.id == id &&
              scan.userId == ownerUid &&
              scan.evidence?.constatId == constat.id,
        )) {
          throw const RemoteConstatConfirmationException();
        }
      }
      transaction.set(document, payload, SetOptions(merge: true));
    });

    // Firestore writes can be accepted into the local queue while offline.
    // A server-only read is therefore the authoritative completion boundary.
    final confirmed = await document.get(
      const GetOptions(source: Source.server),
    );
    final data = confirmed.data();
    if (!confirmed.exists ||
        confirmed.metadata.hasPendingWrites ||
        data == null ||
        data['id'] != constat.id ||
        data['userId'] != ownerUid ||
        data['status'] != ConstatStatus.submitted.value) {
      throw const RemoteConstatConfirmationException();
    }
  }

  @override
  Future<RemoteConstatLookupResult> lookupConstat({
    required String ownerUid,
    required String constatId,
  }) async {
    if (ownerUid.trim().isEmpty || constatId.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }
    final snapshot = await _document(
      ownerUid,
      constatId,
    ).get(const GetOptions(source: Source.server));
    if (snapshot.metadata.hasPendingWrites) {
      throw const RemoteConstatConfirmationException();
    }
    if (!snapshot.exists) {
      return const RemoteConstatLookupResult.missing();
    }
    final data = snapshot.data();
    if (data == null) {
      throw const RemoteConstatConfirmationException();
    }
    final constat = Constat.fromJson(<String, dynamic>{
      ...data,
      'id': snapshot.id,
      'userId': data['userId'] ?? ownerUid,
    });
    return RemoteConstatLookupResult.found(constat);
  }

  @override
  Future<RemoteDraftDeleteResult> deleteDraft({
    required String ownerUid,
    required String constatId,
  }) {
    if (ownerUid.trim().isEmpty || constatId.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }
    final document = _document(ownerUid, constatId);
    return FirebaseFirestore.instance.runTransaction((transaction) async {
      final current = await transaction.get(document);
      if (!current.exists) {
        return RemoteDraftDeleteResult.missing;
      }
      if (current.data()?['status'] == ConstatStatus.submitted.value) {
        return RemoteDraftDeleteResult.submitted;
      }
      transaction.delete(document);
      return RemoteDraftDeleteResult.deleted;
    });
  }

  @override
  Future<void> patchConstatFields({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> patches,
  }) async {
    if (ownerUid.trim().isEmpty || constatId.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }
    final document = _document(ownerUid, constatId);
    await document.update(patches);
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
    if (ownerUid.trim().isEmpty || constatId.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }
    final document = _document(ownerUid, constatId);

    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final current = await transaction.get(document);
      if (!current.exists) {
        throw const RemoteConstatConfirmationException();
      }
      final data = current.data() as Map<String, dynamic>;

      if (data['userId'] != ownerUid) {
        throw const RemoteConstatConfirmationException();
      }
      if (data['approvalRequestedToUid'] != actorUid) {
        throw const RemoteConstatConfirmationException();
      }

      final currentConstat = Constat.fromJson({...data, 'id': current.id});
      final canonicalState = LegacyToCanonicalMapper.mapStatus(
        legacyStatus: currentConstat.status,
        legacyApprovalStatus: currentConstat.approvalStatus,
        legacyAdminReviewStatus: currentConstat.adminReviewStatus,
      );

      if (canonicalState != expectedState) {
        throw const RemoteConstatConfirmationException();
      }

      CanonicalConstatStateMachine.validateTransition(
        canonicalState,
        targetState,
      );

      final updateData = <String, dynamic>{...patches};
      if (newCorrectionRequest != null) {
        final history = appendActiveCorrectionHistory(
          history: List<dynamic>.from(data['partyBCorrectionRequests'] ?? []),
          newRequest: newCorrectionRequest,
        );
        updateData['partyBCorrectionRequests'] = history;
      }
      transaction.update(document, updateData);
    });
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
    if (ownerUid.trim().isEmpty || constatId.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }
    final document = _document(ownerUid, constatId);

    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final current = await transaction.get(document);
      if (!current.exists) {
        throw const RemoteConstatConfirmationException();
      }
      final data = current.data() as Map<String, dynamic>;

      if (data['userId'] != ownerUid || ownerUid != actorUid) {
        throw const RemoteConstatConfirmationException();
      }

      final currentConstat = Constat.fromJson({...data, 'id': current.id});
      final canonicalState = LegacyToCanonicalMapper.mapStatus(
        legacyStatus: currentConstat.status,
        legacyApprovalStatus: currentConstat.approvalStatus,
        legacyAdminReviewStatus: currentConstat.adminReviewStatus,
      );

      if (canonicalState != expectedState) {
        throw const RemoteConstatConfirmationException();
      }

      CanonicalConstatStateMachine.validateTransition(
        canonicalState,
        targetState,
      );

      final history = resolveActiveCorrectionHistory(
        history: List<dynamic>.from(data['partyBCorrectionRequests'] ?? []),
        requestId: requestId,
        actorUid: actorUid,
        resolvedAt: DateTime.now(),
      );

      final updateData = <String, dynamic>{
        ...additionalPatches,
        'partyBCorrectionRequests': history,
      };

      transaction.update(document, updateData);
    });
  }

  @override
  Future<void> appendCorrectionHistory({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> newRequest,
    required Map<String, dynamic> additionalPatches,
  }) async {
    if (ownerUid.trim().isEmpty || constatId.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }
    final document = _document(ownerUid, constatId);

    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final current = await transaction.get(document);
      if (!current.exists) {
        throw const RemoteConstatConfirmationException();
      }

      final data = current.data()!;
      final history = appendActiveCorrectionHistory(
        history: List<dynamic>.from(data['partyBCorrectionRequests'] ?? []),
        newRequest: newRequest,
      );

      final updateData = <String, dynamic>{
        ...additionalPatches,
        'partyBCorrectionRequests': history,
      };

      transaction.update(document, updateData);
    });
  }
}

enum ConstatSubmissionPersistenceResult {
  success,
  alreadySubmitted,
  invalidOwner,
  localDraftSaveFailed,
  preparationFailed,
  missingLinkedScan,
  sessionChanged,
  remoteCheckFailed,
  remoteSaveFailed,
  partyBAssociationFailed,
  localCleanupFailed,
}

enum LinkedScanIntegrityFailure { missingScan, unusablePhoto }

@immutable
class LinkedScanIntegrityResult {
  const LinkedScanIntegrityResult.valid() : failure = null, scanId = null;

  const LinkedScanIntegrityResult.invalid(this.failure, this.scanId);

  final LinkedScanIntegrityFailure? failure;
  final String? scanId;
  bool get isValid => failure == null;
}

LinkedScanIntegrityResult validateLinkedScans({
  required Constat constat,
  required List<DocumentScan> scans,
  required bool requireRemotePhotos,
}) {
  final byId = <String, DocumentScan>{};
  for (final scan in scans) {
    if (scan.id.isNotEmpty) byId[scan.id] = scan;
  }
  final linkedIds = <String>{
    ...constat.photoScanIds,
    ...constat.supportingDocumentScanIds,
  };
  for (final id in linkedIds) {
    if (!byId.containsKey(id) || byId[id]!.userId != constat.userId) {
      return LinkedScanIntegrityResult.invalid(
        LinkedScanIntegrityFailure.missingScan,
        id,
      );
    }
  }
  for (final id in constat.photoScanIds.toSet()) {
    final scan = byId[id]!;
    final hasRemote = scan.evidence?.constatId == constat.id;
    final hasLocal = scan.localFilePath?.trim().isNotEmpty == true;
    if ((!hasRemote && !hasLocal) || (requireRemotePhotos && !hasRemote)) {
      return LinkedScanIntegrityResult.invalid(
        LinkedScanIntegrityFailure.unusablePhoto,
        id,
      );
    }
  }
  return const LinkedScanIntegrityResult.valid();
}

class ConstatSubmissionService {
  ConstatSubmissionService({
    required this.remote,
    required this.drafts,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ConstatRemotePersistence remote;
  final ConstatDraftPersistence drafts;
  final DateTime Function() _now;

  Future<ConstatSubmissionPersistenceResult> submit({
    required Constat draft,
    required Constat submitted,
    required List<DocumentScan> Function() currentScans,
    required Future<bool> Function() prepare,
    required bool Function() isSubmissionStillCurrent,
    required void Function(Constat submitted) onRemoteConfirmed,
    VoidCallback? onSubmitting,
    ValueChanged<String>? onPartyBAssociationFailure,
    String? clientRequestId,
  }) async {
    final ownerUid = draft.userId.trim();
    final stableRequestId = clientRequestId?.trim().isNotEmpty == true
        ? clientRequestId!.trim()
        : draft.id;
    if (ownerUid.isEmpty ||
        submitted.userId.trim() != ownerUid ||
        submitted.id != draft.id ||
        stableRequestId.isEmpty) {
      return ConstatSubmissionPersistenceResult.invalidOwner;
    }

    final attemptAt = _now();
    try {
      await drafts.saveDraft(
        userId: ownerUid,
        constat: draft,
        scans: currentScans(),
        syncStatus: LocalDraftSyncStatus.pending,
        incrementRetry: true,
        attemptAt: attemptAt,
        clearError: true,
        clientRequestId: stableRequestId,
      );
    } catch (_) {
      debugPrint('Unable to secure local constat recovery before submission.');
      return ConstatSubmissionPersistenceResult.localDraftSaveFailed;
    }

    RemoteConstatLookupResult lookup;
    try {
      lookup = await remote
          .lookupConstat(ownerUid: ownerUid, constatId: draft.id)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      await _markFailed(
        ownerUid: ownerUid,
        draft: draft,
        scans: currentScans(),
        requestId: stableRequestId,
        code: LocalDraftErrorCode.reconciliationUnavailable,
      );
      return ConstatSubmissionPersistenceResult.remoteCheckFailed;
    }

    if (lookup.state == RemoteConstatState.submitted &&
        lookup.constat != null) {
      if (!isSubmissionStillCurrent()) {
        return ConstatSubmissionPersistenceResult.sessionChanged;
      }
      final snapshots =
          lookup.constat!.photoScansSnapshot ?? const <Map<String, dynamic>>[];
      final remoteScans = snapshots
          .map(DocumentScan.tryFromJson)
          .whereType<DocumentScan>()
          .toList();
      if (!validateLinkedScans(
        constat: lookup.constat!.copyWith(supportingDocumentScanIds: const []),
        scans: remoteScans,
        requireRemotePhotos: true,
      ).isValid) {
        // A legacy submitted record is still authoritative, but a transient
        // URL is insufficient proof for deleting a surviving local original.
        return ConstatSubmissionPersistenceResult.preparationFailed;
      }
      onRemoteConfirmed(lookup.constat!);
      return _completeConfirmedRemote(
        ownerUid: ownerUid,
        confirmed: lookup.constat!,
        scans: currentScans(),
        requestId: stableRequestId,
        alreadySubmitted: true,
      );
    }

    final initialIntegrity = validateLinkedScans(
      constat: draft,
      scans: currentScans(),
      requireRemotePhotos: false,
    );
    if (!initialIntegrity.isValid) {
      await _markFailed(
        ownerUid: ownerUid,
        draft: draft,
        scans: currentScans(),
        requestId: stableRequestId,
        code: LocalDraftErrorCode.missingScan,
      );
      return ConstatSubmissionPersistenceResult.missingLinkedScan;
    }

    try {
      await drafts.saveDraft(
        userId: ownerUid,
        constat: draft,
        scans: currentScans(),
        syncStatus: LocalDraftSyncStatus.uploading,
        clientRequestId: stableRequestId,
      );
    } catch (_) {
      return ConstatSubmissionPersistenceResult.localDraftSaveFailed;
    }

    try {
      if (!await prepare()) {
        await _markFailed(
          ownerUid: ownerUid,
          draft: draft,
          scans: currentScans(),
          requestId: stableRequestId,
          code: LocalDraftErrorCode.uploadFailed,
        );
        return ConstatSubmissionPersistenceResult.preparationFailed;
      }
    } catch (_) {
      await _markFailed(
        ownerUid: ownerUid,
        draft: draft,
        scans: currentScans(),
        requestId: stableRequestId,
        code: LocalDraftErrorCode.uploadFailed,
      );
      return ConstatSubmissionPersistenceResult.preparationFailed;
    }

    if (!isSubmissionStillCurrent()) {
      await _markFailed(
        ownerUid: ownerUid,
        draft: draft,
        scans: currentScans(),
        requestId: stableRequestId,
        code: LocalDraftErrorCode.identityChanged,
      );
      return ConstatSubmissionPersistenceResult.sessionChanged;
    }

    final finalIntegrity = validateLinkedScans(
      constat: draft,
      scans: currentScans(),
      requireRemotePhotos: true,
    );
    if (!finalIntegrity.isValid) {
      await _markFailed(
        ownerUid: ownerUid,
        draft: draft,
        scans: currentScans(),
        requestId: stableRequestId,
        code: finalIntegrity.failure == LinkedScanIntegrityFailure.missingScan
            ? LocalDraftErrorCode.missingScan
            : LocalDraftErrorCode.uploadFailed,
      );
      return finalIntegrity.failure == LinkedScanIntegrityFailure.missingScan
          ? ConstatSubmissionPersistenceResult.missingLinkedScan
          : ConstatSubmissionPersistenceResult.preparationFailed;
    }

    try {
      await drafts.saveDraft(
        userId: ownerUid,
        constat: draft,
        scans: currentScans(),
        syncStatus: LocalDraftSyncStatus.submitting,
        clientRequestId: stableRequestId,
      );
    } catch (_) {
      return ConstatSubmissionPersistenceResult.localDraftSaveFailed;
    }

    final Constat confirmed;
    try {
      onSubmitting?.call();
      final persistence = remote;
      if (persistence is LocalConstatRemotePersistence) {
        confirmed = await persistence
            .submitPreparedConstat(submitted, clientRequestId: stableRequestId)
            .timeout(const Duration(seconds: 20));
      } else {
        await persistence
            .saveConstat(submitted, clientRequestId: stableRequestId)
            .timeout(const Duration(seconds: 20));
        confirmed = submitted;
      }
    } catch (error) {
      await _markFailed(
        ownerUid: ownerUid,
        draft: draft,
        scans: currentScans(),
        requestId: stableRequestId,
        code: LocalDraftErrorCode.remoteSaveFailed,
      );
      if (error is LocalBackendPartyBAssociationException) {
        onPartyBAssociationFailure?.call(error.message);
        return ConstatSubmissionPersistenceResult.partyBAssociationFailed;
      }
      return ConstatSubmissionPersistenceResult.remoteSaveFailed;
    }

    if (!isSubmissionStillCurrent()) {
      return ConstatSubmissionPersistenceResult.sessionChanged;
    }
    onRemoteConfirmed(confirmed);
    return _completeConfirmedRemote(
      ownerUid: ownerUid,
      confirmed: confirmed,
      scans: currentScans(),
      requestId: stableRequestId,
      alreadySubmitted: false,
    );
  }

  Future<ConstatSubmissionPersistenceResult> _completeConfirmedRemote({
    required String ownerUid,
    required Constat confirmed,
    required List<DocumentScan> scans,
    required String requestId,
    required bool alreadySubmitted,
  }) async {
    var syncMarkerSaved = true;
    try {
      await drafts.saveDraft(
        userId: ownerUid,
        constat: confirmed,
        scans: scans,
        syncStatus: LocalDraftSyncStatus.synced,
        clientRequestId: requestId,
        clearError: true,
      );
    } catch (_) {
      syncMarkerSaved = false;
    }

    try {
      await drafts.clearDraft(ownerUid);
    } catch (_) {
      try {
        await drafts.saveDraft(
          userId: ownerUid,
          constat: confirmed,
          scans: scans,
          syncStatus: LocalDraftSyncStatus.cleanupPending,
          errorCode: LocalDraftErrorCode.cleanupFailed,
          errorAt: _now(),
          clientRequestId: requestId,
        );
      } catch (_) {
        // The server is authoritative. The surviving older envelope will be
        // reconciled against it on restart and must never be written first.
      }
      return ConstatSubmissionPersistenceResult.localCleanupFailed;
    }

    if (!syncMarkerSaved) {
      debugPrint(
        'Remote constat confirmed; transient sync marker was skipped.',
      );
    }
    return alreadySubmitted
        ? ConstatSubmissionPersistenceResult.alreadySubmitted
        : ConstatSubmissionPersistenceResult.success;
  }

  Future<void> _markFailed({
    required String ownerUid,
    required Constat draft,
    required List<DocumentScan> scans,
    required String requestId,
    required LocalDraftErrorCode code,
  }) async {
    try {
      await drafts.saveDraft(
        userId: ownerUid,
        constat: draft,
        scans: scans,
        syncStatus: LocalDraftSyncStatus.failed,
        errorCode: code,
        errorAt: _now(),
        clientRequestId: requestId,
      );
    } catch (_) {
      debugPrint('Unable to update local recovery failure metadata.');
    }
  }
}

class LocalConstatRemotePersistence implements ConstatRemotePersistence {
  LocalConstatRemotePersistence(this.backend);

  final LocalBackend backend;

  @override
  Future<void> saveConstat(Constat constat, {String? clientRequestId}) async {
    if (constat.status == ConstatStatus.draft) {
      await backend.saveDraft(constat);
      return;
    }
    await submitPreparedConstat(constat, clientRequestId: clientRequestId);
  }

  Future<Constat> submitPreparedConstat(
    Constat constat, {
    String? clientRequestId,
  }) async {
    if (constat.userId != backend.owner) {
      throw const InvalidConstatOwnerException();
    }
    final path = '/constats/${constat.id}';
    final cached = backend.journal(path)?['resource'];
    final raw = requireLocalJson(
      requireLocalJson(
        cached ?? await backend.read(path, remember: false),
      )['constat'],
    );
    final serverDraft = decodeDraft(raw, constat.userId);
    final comparable = constat.copyWith(
      officialForm: constat.officialForm.copyWith(
        partyA: constat.officialForm.partyA.copyWith(
          signature: serverDraft.officialForm.partyA.signature,
        ),
      ),
    );
    if (raw['version'] is! int ||
        !const DeepCollectionEqualityForJson().equals(
          draftPayload(serverDraft),
          draftPayload(comparable),
        )) {
      throw const RemoteConstatConfirmationException();
    }
    final requestId = clientRequestId?.trim().isNotEmpty == true
        ? clientRequestId!.trim()
        : constat.id;
    final result = await backend.submitConstat(
      constatId: constat.id,
      idempotencyKey: requestId,
      expectedVersion: raw['version'] as int,
      signature: constat.officialForm.partyA.signature
          .map((point) => point.toJson())
          .toList(),
    );
    final submittedAt = DateTime.tryParse(
      result['submitted_at'] as String? ?? '',
    );
    if (result['id'] != constat.id ||
        result['status'] != 'submitted' ||
        result['approval_status'] is! String ||
        submittedAt == null) {
      throw const RemoteConstatConfirmationException();
    }
    return constat.copyWith(
      approvalStatus: localApprovalStatus(result),
      approvalRequestedToUid: result['party_b_uid'],
      approvalRequestedAt: DateTime.tryParse(
        result['approval_requested_at'] as String? ?? '',
      ),
      submittedAt: submittedAt,
      updatedAt: submittedAt,
    );
  }

  @override
  Future<RemoteConstatLookupResult> lookupConstat({
    required String ownerUid,
    required String constatId,
  }) async {
    if (ownerUid != backend.owner || ownerUid.trim().isEmpty) {
      throw const InvalidConstatOwnerException();
    }
    try {
      return RemoteConstatLookupResult.found(
        await backend.getDraft(constatId, remember: false),
      );
    } on LocalBackendException catch (error) {
      if (error.status == 404) {
        return const RemoteConstatLookupResult.missing();
      }
      rethrow;
    }
  }

  @override
  Future<RemoteDraftDeleteResult> deleteDraft({
    required String ownerUid,
    required String constatId,
  }) {
    throw const RemoteConstatConfirmationException();
  }

  @override
  Future<void> patchConstatFields({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> patches,
  }) async {
    if (ownerUid != backend.owner) {
      const snapshots = {
        'partyBDriverSnapshot': 'driver',
        'partyBVehicleSnapshot': 'vehicle',
        'partyBInsuranceSnapshot': 'insurance',
      };
      final matches = snapshots.keys.where(patches.containsKey).toList();
      if (matches.length != 1 ||
          patches.keys.any(
            (key) =>
                !snapshots.containsKey(key) &&
                !{
                  'updatedAt',
                  'partyBCompletedAt',
                  'partyBCompletedByUid',
                }.contains(key),
          )) {
        throw const InvalidConstatOwnerException();
      }
      await backend.savePartyBSnapshot(
        ownerUid,
        constatId,
        snapshots[matches.single]!,
        Map<String, dynamic>.from(patches[matches.single] as Map),
      );
      return;
    }
    await backend.update('/constats/$constatId', patches);
  }

  String _decision(CanonicalBusinessStatus target) => switch (target) {
    CanonicalBusinessStatus.waitingAdmin => 'accepted',
    CanonicalBusinessStatus.rejectedByPartyB => 'rejected',
    CanonicalBusinessStatus.correctionRequestedByPartyB => 'correction',
    _ => throw const RemoteConstatConfirmationException(),
  };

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
    if (actorUid != backend.owner || actorUid == ownerUid) {
      throw const InvalidConstatOwnerException();
    }
    if (_decision(targetState) == 'accepted') {
      final view = await backend.partyView(ownerUid, constatId);
      if (view['approval_status'] == 'pending') {
        final profile = view['party_b_profiles'] as Map<String, dynamic>?;
        final driver = profile?['driver_snapshot'] as Map<String, dynamic>?;
        final points = driver?['signature'] as List?;
        if (points == null || points.isEmpty) {
          throw const RemoteConstatConfirmationException();
        }
        await backend.recordConstatSignature(
          ownerUid: ownerUid,
          constatId: constatId,
          side: 'B',
          points: points
              .map((p) => Map<String, dynamic>.from(p as Map))
              .toList(),
          revision: view['current_revision'] as int,
        );
      }
    }
    await backend.respondToConstat(
      ownerUid: ownerUid,
      constatId: constatId,
      decision: _decision(targetState),
      reason:
          (newCorrectionRequest?['reason'] ?? patches['partyBRejectionReason'])
              as String?,
    );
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
    if (ownerUid != backend.owner || actorUid != backend.owner) {
      throw const InvalidConstatOwnerException();
    }
    await backend.sendPreparedCorrection(constatId, requestId);
  }

  @override
  Future<void> appendCorrectionHistory({
    required String ownerUid,
    required String constatId,
    required Map<String, dynamic> newRequest,
    required Map<String, dynamic> additionalPatches,
  }) async {
    await backend.respondToConstat(
      ownerUid: ownerUid,
      constatId: constatId,
      decision: 'correction',
      reason: newRequest['reason'] as String?,
    );
  }
}

class SingleFlight<T> {
  Future<T>? _inFlight;

  Future<T> run(Future<T> Function() operation) {
    final current = _inFlight;
    if (current != null) {
      return current;
    }

    final created = _run(operation);
    _inFlight = created;
    return created;
  }

  Future<T> _run(Future<T> Function() operation) async {
    try {
      return await operation();
    } finally {
      _inFlight = null;
    }
  }
}
