import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

import '../models/models.dart';

const String constatDraftsBoxName = 'constat_drafts';
const int localConstatDraftSchemaVersion = 2;

final localDraftFileStorageProvider = Provider<LocalDraftFileStorage>((ref) {
  return HiveLocalDraftFileStorage(Hive.box<String>(constatDraftsBoxName));
});

final localDraftServiceProvider = Provider<LocalDraftService>((ref) {
  final box = Hive.box<String>(constatDraftsBoxName);
  return LocalDraftService(
    HiveLocalDraftStore(box),
    files: ref.read(localDraftFileStorageProvider),
  );
});

enum LocalDraftSyncStatus {
  draft,
  pending,
  uploading,
  submitting,
  failed,
  synced,
  cleanupPending,
  discardPending;

  String get value => name;

  static LocalDraftSyncStatus fromValue(Object? value) {
    if (value is! String) return LocalDraftSyncStatus.draft;
    return LocalDraftSyncStatus.values.firstWhere(
      (status) => status.value == value,
      orElse: () => LocalDraftSyncStatus.draft,
    );
  }

  bool get isEditable => this == draft || this == failed;
  bool get isRemoteAuthoritative => this == synced || this == cleanupPending;
}

enum LocalDraftErrorCode {
  remoteSaveFailed('remote_save_failed'),
  uploadFailed('upload_failed'),
  localSaveFailed('local_save_failed'),
  networkTimeout('network_timeout'),
  identityChanged('identity_changed'),
  cleanupFailed('cleanup_failed'),
  reconciliationUnavailable('reconciliation_unavailable'),
  missingScan('missing_scan'),
  discardFailed('discard_failed');

  const LocalDraftErrorCode(this.value);

  final String value;

  static LocalDraftErrorCode? fromValue(Object? value) {
    if (value is! String) return null;
    for (final code in LocalDraftErrorCode.values) {
      if (code.value == value) return code;
    }
    return null;
  }
}

enum LocalDraftLoadStatus { none, available, corrupt, unsupportedVersion }

@immutable
class LocalConstatDraft {
  const LocalConstatDraft({
    required this.constat,
    required this.scans,
    required this.savedAt,
    required this.clientRequestId,
    required this.syncStatus,
    required this.retryCount,
    this.lastAttemptAt,
    this.lastErrorCode,
    this.lastErrorAt,
    this.schemaVersion = localConstatDraftSchemaVersion,
    this.wasLegacy = false,
  });

  final int schemaVersion;
  final Constat constat;
  final List<DocumentScan> scans;
  final DateTime savedAt;
  final String clientRequestId;
  final LocalDraftSyncStatus syncStatus;
  final int retryCount;
  final DateTime? lastAttemptAt;
  final LocalDraftErrorCode? lastErrorCode;
  final DateTime? lastErrorAt;
  final bool wasLegacy;

  LocalConstatDraft copyWith({
    Constat? constat,
    List<DocumentScan>? scans,
    DateTime? savedAt,
    String? clientRequestId,
    LocalDraftSyncStatus? syncStatus,
    int? retryCount,
    Object? lastAttemptAt = _unset,
    Object? lastErrorCode = _unset,
    Object? lastErrorAt = _unset,
    bool wasLegacy = false,
  }) {
    return LocalConstatDraft(
      constat: constat ?? this.constat,
      scans: List<DocumentScan>.unmodifiable(scans ?? this.scans),
      savedAt: savedAt ?? this.savedAt,
      clientRequestId: clientRequestId ?? this.clientRequestId,
      syncStatus: syncStatus ?? this.syncStatus,
      retryCount: retryCount ?? this.retryCount,
      lastAttemptAt: identical(lastAttemptAt, _unset)
          ? this.lastAttemptAt
          : lastAttemptAt as DateTime?,
      lastErrorCode: identical(lastErrorCode, _unset)
          ? this.lastErrorCode
          : lastErrorCode as LocalDraftErrorCode?,
      lastErrorAt: identical(lastErrorAt, _unset)
          ? this.lastErrorAt
          : lastErrorAt as DateTime?,
      wasLegacy: wasLegacy,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schemaVersion': schemaVersion,
    'constat': constat.toJson(),
    'scans': scans.map((scan) => scan.toJson()).toList(),
    'savedAt': savedAt.toIso8601String(),
    'clientRequestId': clientRequestId,
    'syncStatus': syncStatus.value,
    'retryCount': retryCount,
    'lastAttemptAt': lastAttemptAt?.toIso8601String(),
    'lastErrorCode': lastErrorCode?.value,
    'lastErrorAt': lastErrorAt?.toIso8601String(),
  };
}

const Object _unset = Object();

@immutable
class LocalDraftLoadResult {
  const LocalDraftLoadResult._(this.status, {this.draft});

  const LocalDraftLoadResult.none() : this._(LocalDraftLoadStatus.none);

  const LocalDraftLoadResult.available(LocalConstatDraft value)
    : this._(LocalDraftLoadStatus.available, draft: value);

  const LocalDraftLoadResult.corrupt() : this._(LocalDraftLoadStatus.corrupt);

  const LocalDraftLoadResult.unsupportedVersion()
    : this._(LocalDraftLoadStatus.unsupportedVersion);

  final LocalDraftLoadStatus status;
  final LocalConstatDraft? draft;
}

class LocalDraftCodec {
  const LocalDraftCodec();

  LocalDraftLoadResult decode(String? raw) {
    if (raw == null) return const LocalDraftLoadResult.none();

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const LocalDraftLoadResult.corrupt();
      final envelope = Map<String, dynamic>.from(decoded);
      final versionValue = envelope['schemaVersion'];
      final isLegacy = versionValue == null;
      if (versionValue != null && versionValue is! num) {
        return const LocalDraftLoadResult.corrupt();
      }
      final version = isLegacy ? 1 : (versionValue as num).toInt();
      if (version > localConstatDraftSchemaVersion) {
        return const LocalDraftLoadResult.unsupportedVersion();
      }
      if (version < 1) return const LocalDraftLoadResult.corrupt();

      final constatValue = envelope['constat'];
      if (constatValue is! Map) return const LocalDraftLoadResult.corrupt();
      final constat = Constat.fromJson(Map<String, dynamic>.from(constatValue));
      if (constat.id.trim().isEmpty || constat.userId.trim().isEmpty) {
        return const LocalDraftLoadResult.corrupt();
      }

      final scansValue = envelope['scans'];
      if (scansValue != null && scansValue is! List) {
        return const LocalDraftLoadResult.corrupt();
      }
      final scans = <DocumentScan>[];
      for (final value in (scansValue as List<dynamic>? ?? const [])) {
        if (value is! Map) return const LocalDraftLoadResult.corrupt();
        scans.add(DocumentScan.fromJson(Map<String, dynamic>.from(value)));
      }

      final savedAt =
          DateTime.tryParse(envelope['savedAt'] as String? ?? '') ??
          constat.updatedAt;
      final requestId = (envelope['clientRequestId'] as String?)?.trim();
      final retryValue = envelope['retryCount'];
      final retryCount = retryValue is num && retryValue >= 0
          ? retryValue.toInt()
          : 0;

      return LocalDraftLoadResult.available(
        LocalConstatDraft(
          constat: constat,
          scans: List<DocumentScan>.unmodifiable(scans),
          savedAt: savedAt,
          clientRequestId: requestId == null || requestId.isEmpty
              ? constat.id
              : requestId,
          syncStatus: isLegacy
              ? LocalDraftSyncStatus.draft
              : LocalDraftSyncStatus.fromValue(envelope['syncStatus']),
          retryCount: retryCount,
          lastAttemptAt: DateTime.tryParse(
            envelope['lastAttemptAt'] as String? ?? '',
          ),
          lastErrorCode: LocalDraftErrorCode.fromValue(
            envelope['lastErrorCode'],
          ),
          lastErrorAt: DateTime.tryParse(
            envelope['lastErrorAt'] as String? ?? '',
          ),
          wasLegacy: isLegacy || version < localConstatDraftSchemaVersion,
        ),
      );
    } catch (_) {
      return const LocalDraftLoadResult.corrupt();
    }
  }

  String encode(LocalConstatDraft draft) => jsonEncode(draft.toJson());
}

abstract interface class LocalDraftStore {
  String? read(String userId);
  bool contains(String userId);
  Future<void> write(String userId, String value);
  Future<void> delete(String userId);
}

class HiveLocalDraftStore implements LocalDraftStore {
  const HiveLocalDraftStore(this._box);

  final Box<String> _box;

  @override
  String? read(String userId) => _box.get(userId);

  @override
  bool contains(String userId) => _box.containsKey(userId);

  @override
  Future<void> write(String userId, String value) => _box.put(userId, value);

  @override
  Future<void> delete(String userId) => _box.delete(userId);
}

abstract interface class LocalDraftFileStorage {
  Future<String> preserve({
    required String userId,
    required String constatId,
    required String scanId,
    required String sourcePath,
  });

  Future<void> clearDraftFiles({
    required String userId,
    required String constatId,
  });

  Future<void> clearUserFiles(String userId);
}

class HiveLocalDraftFileStorage implements LocalDraftFileStorage {
  HiveLocalDraftFileStorage(Box<String> box) : _box = box, _rootOverride = null;

  HiveLocalDraftFileStorage.atRoot(Directory root)
    : _box = null,
      _rootOverride = root;

  final Box<String>? _box;
  final Directory? _rootOverride;

  @override
  Future<String> preserve({
    required String userId,
    required String constatId,
    required String scanId,
    required String sourcePath,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) throw const FileSystemException();

    final extension = _safeExtension(sourcePath);
    final directory = Directory(
      '${_storageRoot.path}${Platform.pathSeparator}'
      '${_safeSegment(userId)}${Platform.pathSeparator}'
      '${_safeSegment(constatId)}',
    );
    await directory.create(recursive: true);
    final destination = File(
      '${directory.path}${Platform.pathSeparator}${_safeSegment(scanId)}$extension',
    );
    if (_samePath(source.path, destination.path)) return destination.path;
    await source.copy(destination.path);
    return destination.path;
  }

  @override
  Future<void> clearDraftFiles({
    required String userId,
    required String constatId,
  }) async {
    final directory = Directory(
      '${_storageRoot.path}${Platform.pathSeparator}'
      '${_safeSegment(userId)}${Platform.pathSeparator}'
      '${_safeSegment(constatId)}',
    );
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  @override
  Future<void> clearUserFiles(String userId) async {
    final directory = Directory(
      '${_storageRoot.path}${Platform.pathSeparator}${_safeSegment(userId)}',
    );
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Directory get _storageRoot {
    final rootOverride = _rootOverride;
    if (rootOverride != null) return rootOverride;
    final boxPath = _box?.path;
    if (boxPath == null || boxPath.isEmpty) {
      throw StateError('Hive draft box has no durable filesystem path.');
    }
    return Directory(
      '${File(boxPath).parent.path}${Platform.pathSeparator}draft_files',
    );
  }

  static String _safeSegment(String value) {
    final sanitized = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (sanitized.isEmpty || sanitized == '.' || sanitized == '..') {
      throw ArgumentError.value(value, 'value', 'Unsafe path segment');
    }
    return sanitized;
  }

  static String _safeExtension(String path) {
    final fileName = path.split(RegExp(r'[\\/]')).last;
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '.jpg';
    final value = fileName.substring(dot).toLowerCase();
    return RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(value) ? value : '.jpg';
  }

  static bool _samePath(String first, String second) {
    final left = File(first).absolute.path;
    final right = File(second).absolute.path;
    return Platform.isWindows
        ? left.toLowerCase() == right.toLowerCase()
        : left == right;
  }
}

abstract interface class ConstatDraftPersistence {
  Future<void> saveDraft({
    required String userId,
    required Constat constat,
    required List<DocumentScan> scans,
    LocalDraftSyncStatus syncStatus,
    bool incrementRetry,
    DateTime? attemptAt,
    LocalDraftErrorCode? errorCode,
    DateTime? errorAt,
    bool clearError,
    String? clientRequestId,
  });

  Future<void> clearDraft(String userId);
}

class LocalDraftService implements ConstatDraftPersistence {
  LocalDraftService(
    this._store, {
    required this.files,
    LocalDraftCodec codec = const LocalDraftCodec(),
    DateTime Function()? now,
  }) : _codec = codec,
       _now = now ?? DateTime.now;

  final LocalDraftStore _store;
  final LocalDraftFileStorage files;
  final LocalDraftCodec _codec;
  final DateTime Function() _now;

  LocalDraftLoadResult inspectDraft(String userId) {
    return _codec.decode(_store.read(userId));
  }

  Future<LocalDraftLoadResult> loadDraft(String userId) async {
    final result = inspectDraft(userId);
    final draft = result.draft;
    if (result.status == LocalDraftLoadStatus.available && draft != null) {
      var changed = draft.wasLegacy;
      final durableScans = <DocumentScan>[];
      for (final scan in draft.scans) {
        final localPath = scan.localFilePath?.trim();
        if (localPath == null ||
            localPath.isEmpty ||
            scan.uploadStatus == DocumentUploadStatus.uploaded) {
          durableScans.add(scan);
          continue;
        }
        try {
          final durablePath = await files.preserve(
            userId: userId,
            constatId: draft.constat.id,
            scanId: scan.id,
            sourcePath: localPath,
          );
          if (durablePath != scan.localFilePath) {
            changed = true;
            durableScans.add(scan.copyWith(localFilePath: durablePath));
          } else {
            durableScans.add(scan);
          }
        } catch (_) {
          // Preserve the original path and record. Submission validation will
          // surface a controlled missing-file failure instead of deleting it.
          durableScans.add(scan);
        }
      }
      if (!changed) return result;

      final migrated = draft.copyWith(scans: durableScans, wasLegacy: false);
      await _store.write(userId, _codec.encode(migrated));
      return LocalDraftLoadResult.available(migrated);
    }
    return result;
  }

  LocalConstatDraft? getDraft(String userId) => inspectDraft(userId).draft;

  bool hasDraft(String userId) => _store.contains(userId);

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
    final previous = inspectDraft(userId).draft;
    final timestamp = _now();
    final stableRequestId = clientRequestId?.trim().isNotEmpty == true
        ? clientRequestId!.trim()
        : previous?.clientRequestId ?? constat.id;
    final next = LocalConstatDraft(
      constat: constat,
      scans: List<DocumentScan>.unmodifiable(scans),
      savedAt: timestamp,
      clientRequestId: stableRequestId,
      syncStatus: syncStatus,
      retryCount: (previous?.retryCount ?? 0) + (incrementRetry ? 1 : 0),
      lastAttemptAt: attemptAt ?? previous?.lastAttemptAt,
      lastErrorCode: clearError ? null : errorCode ?? previous?.lastErrorCode,
      lastErrorAt: clearError ? null : errorAt ?? previous?.lastErrorAt,
    );
    await _store.write(userId, _codec.encode(next));
  }

  @override
  Future<void> clearDraft(String userId) async {
    final result = inspectDraft(userId);
    final draft = result.draft;
    if (draft != null) {
      await files.clearDraftFiles(userId: userId, constatId: draft.constat.id);
    } else if (_store.contains(userId)) {
      await files.clearUserFiles(userId);
    }
    await _store.delete(userId);
  }

  void logLoadFailure(LocalDraftLoadStatus status) {
    if (status == LocalDraftLoadStatus.corrupt ||
        status == LocalDraftLoadStatus.unsupportedVersion) {
      debugPrint('Local constat recovery load failed safely: ${status.name}');
    }
  }
}
