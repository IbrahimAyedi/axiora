import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';

void main() {
  final now = DateTime(2026, 8, 13, 12);

  Constat draft() => Constat(
    id: 'constat-legacy-stable',
    userId: 'user-1',
    referenceNumber: 'CS-1',
    status: ConstatStatus.draft,
    photoScanIds: const ['scan-1'],
    supportingDocumentScanIds: const ['scan-1'],
    isAutoFilled: false,
    createdAt: now.subtract(const Duration(hours: 1)),
    updatedAt: now,
  );

  DocumentScan scan({
    DocumentUploadStatus uploadStatus = DocumentUploadStatus.local,
    String? fileUrl,
    String? publicId,
  }) => DocumentScan(
    id: 'scan-1',
    userId: 'user-1',
    scanType: DocumentScanType.vehiclePhoto,
    status: DocumentScanStatus.completed,
    uploadStatus: uploadStatus,
    source: 'camera',
    fileUrl: fileUrl,
    localFilePath: '/durable/scan-1.jpg',
    cloudinaryPublicId: publicId,
    createdAt: now,
    updatedAt: now,
  );

  group('legacy migration and corruption handling', () {
    test(
      'unversioned draft migrates without changing stable identities',
      () async {
        final original = draft();
        final store = _MemoryDraftStore(<String, String>{
          'user-1': jsonEncode(<String, dynamic>{
            'constat': original.toJson(),
            'scans': <Map<String, dynamic>>[],
            'savedAt': now.toIso8601String(),
          }),
        });
        final service = LocalDraftService(
          store,
          files: _FakeFiles(),
          now: () => now,
        );

        final first = await service.loadDraft('user-1');
        final second = await service.loadDraft('user-1');

        expect(first.status, LocalDraftLoadStatus.available);
        expect(first.draft?.constat.id, original.id);
        expect(first.draft?.clientRequestId, original.id);
        expect(second.draft?.clientRequestId, original.id);
        expect(second.draft?.syncStatus, LocalDraftSyncStatus.draft);
        expect(jsonDecode(store.values['user-1']!)['schemaVersion'], 2);
      },
    );

    test('new schema round-trips metadata and ignores unknown fields', () {
      final codec = LocalDraftCodec();
      final envelope = LocalConstatDraft(
        constat: draft(),
        scans: <DocumentScan>[scan()],
        savedAt: now,
        clientRequestId: 'request-stable',
        syncStatus: LocalDraftSyncStatus.failed,
        retryCount: 3,
        lastAttemptAt: now.subtract(const Duration(minutes: 2)),
        lastErrorCode: LocalDraftErrorCode.uploadFailed,
        lastErrorAt: now,
      );
      final json = jsonDecode(codec.encode(envelope)) as Map<String, dynamic>;
      json['futureOptionalField'] = <String, dynamic>{'ignored': true};

      final decoded = codec.decode(jsonEncode(json));

      expect(decoded.status, LocalDraftLoadStatus.available);
      expect(decoded.draft?.clientRequestId, 'request-stable');
      expect(decoded.draft?.syncStatus, LocalDraftSyncStatus.failed);
      expect(decoded.draft?.retryCount, 3);
      expect(decoded.draft?.lastErrorCode, LocalDraftErrorCode.uploadFailed);
    });

    test('missing optional fields receive safe defaults', () {
      final result = const LocalDraftCodec().decode(
        jsonEncode(<String, dynamic>{
          'schemaVersion': 2,
          'constat': draft().toJson(),
          'scans': <dynamic>[],
        }),
      );

      expect(result.status, LocalDraftLoadStatus.available);
      expect(result.draft?.clientRequestId, draft().id);
      expect(result.draft?.retryCount, 0);
      expect(result.draft?.syncStatus, LocalDraftSyncStatus.draft);
    });

    test('malformed record is reported and retained verbatim', () async {
      final store = _MemoryDraftStore(<String, String>{'user-1': '{broken'});
      final service = LocalDraftService(store, files: _FakeFiles());

      final result = await service.loadDraft('user-1');

      expect(result.status, LocalDraftLoadStatus.corrupt);
      expect(store.values['user-1'], '{broken');
      expect(store.deleteCalls, 0);
    });

    test('future schema is reported and retained verbatim', () async {
      final raw = jsonEncode(<String, dynamic>{
        'schemaVersion': 999,
        'constat': draft().toJson(),
      });
      final store = _MemoryDraftStore(<String, String>{'user-1': raw});
      final service = LocalDraftService(store, files: _FakeFiles());

      final result = await service.loadDraft('user-1');

      expect(result.status, LocalDraftLoadStatus.unsupportedVersion);
      expect(store.values['user-1'], raw);
      expect(store.deleteCalls, 0);
    });

    test('draft keys isolate User A recovery from User B', () async {
      final store = _MemoryDraftStore();
      final service = LocalDraftService(store, files: _FakeFiles());
      await service.saveDraft(
        userId: 'user-a',
        constat: draft().copyWith(userId: 'user-a'),
        scans: const <DocumentScan>[],
      );

      expect(service.inspectDraft('user-b').status, LocalDraftLoadStatus.none);
      await service.clearDraft('user-b');
      expect(
        service.inspectDraft('user-a').status,
        LocalDraftLoadStatus.available,
      );
    });

    test('legacy local photo paths move into durable draft storage', () async {
      final store = _MemoryDraftStore(<String, String>{
        'user-1': jsonEncode(<String, dynamic>{
          'constat': draft().toJson(),
          'scans': <Map<String, dynamic>>[scan().toJson()],
          'savedAt': now.toIso8601String(),
        }),
      });

      final recovered = await LocalDraftService(
        store,
        files: _FakeFiles(),
      ).loadDraft('user-1');

      expect(
        recovered.draft?.scans.single.localFilePath,
        '/durable/scan-1.jpg',
      );
      expect(
        jsonDecode(store.values['user-1']!)['scans'][0]['localFilePath'],
        '/durable/scan-1.jpg',
      );
    });
  });

  group('durable sync ledger and restart recovery', () {
    test('persists transitions, attempts, errors, and retry count', () async {
      final store = _MemoryDraftStore();
      final service = LocalDraftService(
        store,
        files: _FakeFiles(),
        now: () => now,
      );
      final original = draft();

      await service.saveDraft(
        userId: 'user-1',
        constat: original,
        scans: <DocumentScan>[scan()],
      );
      await service.saveDraft(
        userId: 'user-1',
        constat: original,
        scans: <DocumentScan>[scan()],
        syncStatus: LocalDraftSyncStatus.pending,
        incrementRetry: true,
        attemptAt: now,
      );
      await service.saveDraft(
        userId: 'user-1',
        constat: original,
        scans: <DocumentScan>[scan()],
        syncStatus: LocalDraftSyncStatus.uploading,
      );
      await service.saveDraft(
        userId: 'user-1',
        constat: original,
        scans: <DocumentScan>[scan()],
        syncStatus: LocalDraftSyncStatus.failed,
        errorCode: LocalDraftErrorCode.uploadFailed,
        errorAt: now,
      );

      final recovered = LocalDraftService(
        store,
        files: _FakeFiles(),
      ).inspectDraft('user-1').draft!;
      expect(recovered.syncStatus, LocalDraftSyncStatus.failed);
      expect(recovered.retryCount, 1);
      expect(recovered.lastAttemptAt, now);
      expect(recovered.lastErrorAt, now);
      expect(recovered.lastErrorCode, LocalDraftErrorCode.uploadFailed);
    });

    test(
      'durable photo storage copies uniquely and cleans per draft',
      () async {
        final temporary = await Directory.systemTemp.createTemp(
          'axiora_draft_',
        );
        addTearDown(() => temporary.delete(recursive: true));
        final pickerFile = File(
          '${temporary.path}${Platform.pathSeparator}picker-cache.PNG',
        );
        await pickerFile.writeAsBytes(<int>[1, 2, 3]);
        final storageRoot = Directory(
          '${temporary.path}${Platform.pathSeparator}durable',
        );
        final storage = HiveLocalDraftFileStorage.atRoot(storageRoot);

        final first = await storage.preserve(
          userId: 'user/1',
          constatId: 'constat:1',
          scanId: 'scan-1',
          sourcePath: pickerFile.path,
        );
        final second = await storage.preserve(
          userId: 'user/1',
          constatId: 'constat:1',
          scanId: 'scan-2',
          sourcePath: pickerFile.path,
        );

        expect(first, isNot(second));
        expect(await File(first).readAsBytes(), <int>[1, 2, 3]);
        expect(await File(second).exists(), isTrue);
        expect(first.toLowerCase(), endsWith('.png'));

        await storage.clearDraftFiles(userId: 'user/1', constatId: 'constat:1');
        expect(await File(first).exists(), isFalse);
        expect(await File(second).exists(), isFalse);
      },
    );

    test('successful upload metadata survives restart', () async {
      final store = _MemoryDraftStore();
      final firstProcess = LocalDraftService(store, files: _FakeFiles());
      await firstProcess.saveDraft(
        userId: 'user-1',
        constat: draft(),
        scans: <DocumentScan>[
          scan(
            uploadStatus: DocumentUploadStatus.uploaded,
            fileUrl: 'https://example.invalid/uploaded.jpg',
            publicId: 'cloudinary-public-id',
          ),
        ],
        syncStatus: LocalDraftSyncStatus.failed,
      );

      final afterRestart = LocalDraftService(
        store,
        files: _FakeFiles(),
      ).inspectDraft('user-1').draft!;
      final recoveredScan = afterRestart.scans.single;
      expect(recoveredScan.uploadStatus, DocumentUploadStatus.uploaded);
      expect(recoveredScan.fileUrl, isNotEmpty);
      expect(recoveredScan.cloudinaryPublicId, 'cloudinary-public-id');
    });

    test(
      'scan upload state supports local, uploading, failed, and uploaded',
      () {
        final original = scan();
        final uploading = original.copyWith(
          uploadStatus: DocumentUploadStatus.uploading,
        );
        final failed = uploading.copyWith(
          uploadStatus: DocumentUploadStatus.failed,
        );
        final uploaded = failed.copyWith(
          uploadStatus: DocumentUploadStatus.uploaded,
          fileUrl: 'https://example.invalid/final.jpg',
          cloudinaryPublicId: 'public-id',
        );

        expect(original.uploadStatus, DocumentUploadStatus.local);
        expect(uploading.uploadStatus, DocumentUploadStatus.uploading);
        expect(failed.uploadStatus, DocumentUploadStatus.failed);
        expect(uploaded.uploadStatus, DocumentUploadStatus.uploaded);
      },
    );
  });

  group('restart recovery matrix', () {
    Future<LocalConstatDraft> restartFrom({
      required LocalDraftSyncStatus status,
      required Constat constat,
      DocumentScan? recoveredScan,
      LocalDraftErrorCode? error,
    }) async {
      final store = _MemoryDraftStore();
      await LocalDraftService(store, files: _FakeFiles()).saveDraft(
        userId: 'user-1',
        constat: constat,
        scans: recoveredScan == null
            ? const <DocumentScan>[]
            : <DocumentScan>[recoveredScan],
        syncStatus: status,
        errorCode: error,
        errorAt: error == null ? null : now,
      );
      return LocalDraftService(
        store,
        files: _FakeFiles(),
      ).inspectDraft('user-1').draft!;
    }

    test('restart while editing restores an editable draft', () async {
      final recovered = await restartFrom(
        status: LocalDraftSyncStatus.draft,
        constat: draft(),
      );
      expect(recovered.syncStatus, LocalDraftSyncStatus.draft);
      expect(recovered.constat.id, draft().id);
    });

    test(
      'restart after upload failure preserves scan and local path',
      () async {
        final recovered = await restartFrom(
          status: LocalDraftSyncStatus.failed,
          constat: draft(),
          recoveredScan: scan(uploadStatus: DocumentUploadStatus.failed),
          error: LocalDraftErrorCode.uploadFailed,
        );
        expect(
          recovered.scans.single.uploadStatus,
          DocumentUploadStatus.failed,
        );
        expect(recovered.scans.single.localFilePath, isNotEmpty);
        expect(recovered.lastErrorCode, LocalDraftErrorCode.uploadFailed);
      },
    );

    test(
      'restart after remote success keeps non-editable synced marker',
      () async {
        final recovered = await restartFrom(
          status: LocalDraftSyncStatus.synced,
          constat: draft().copyWith(status: ConstatStatus.submitted),
        );
        expect(recovered.syncStatus, LocalDraftSyncStatus.synced);
        expect(recovered.syncStatus.isEditable, isFalse);
      },
    );

    test('restart with cleanupPending never restores editable state', () async {
      final recovered = await restartFrom(
        status: LocalDraftSyncStatus.cleanupPending,
        constat: draft().copyWith(status: ConstatStatus.submitted),
        error: LocalDraftErrorCode.cleanupFailed,
      );
      expect(recovered.syncStatus, LocalDraftSyncStatus.cleanupPending);
      expect(recovered.syncStatus.isEditable, isFalse);
    });

    test('restart after final-save failure retains retry state', () async {
      final recovered = await restartFrom(
        status: LocalDraftSyncStatus.failed,
        constat: draft(),
        error: LocalDraftErrorCode.remoteSaveFailed,
      );
      expect(recovered.syncStatus, LocalDraftSyncStatus.failed);
      expect(recovered.lastErrorCode, LocalDraftErrorCode.remoteSaveFailed);
    });
  });
}

class _MemoryDraftStore implements LocalDraftStore {
  _MemoryDraftStore([Map<String, String>? initial])
    : values = <String, String>{...?initial};

  final Map<String, String> values;
  int deleteCalls = 0;

  @override
  bool contains(String userId) => values.containsKey(userId);

  @override
  Future<void> delete(String userId) async {
    deleteCalls += 1;
    values.remove(userId);
  }

  @override
  String? read(String userId) => values[userId];

  @override
  Future<void> write(String userId, String value) async {
    values[userId] = value;
  }
}

class _FakeFiles implements LocalDraftFileStorage {
  @override
  Future<void> clearDraftFiles({
    required String userId,
    required String constatId,
  }) async {}

  @override
  Future<void> clearUserFiles(String userId) async {}

  @override
  Future<String> preserve({
    required String userId,
    required String constatId,
    required String scanId,
    required String sourcePath,
  }) async => '/durable/$scanId.jpg';
}
