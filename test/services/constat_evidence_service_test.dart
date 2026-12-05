import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/constat.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/models/photo_evidence.dart';
import 'package:smart_constat/core/services/constat_evidence_service.dart';
import 'package:smart_constat/core/services/constat_submission_service.dart';
import 'package:smart_constat/core/services/local_draft_service.dart';

void main() {
  final now = DateTime(2026, 9, 15);
  final original = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a5YkAAAAASUVORK5CYII=',
  );
  late Directory temporary;
  late File file;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('axiora-evidence-test-');
    file = await File('${temporary.path}/original.png').writeAsBytes(original);
  });
  tearDown(() async => temporary.delete(recursive: true));
  DocumentScan local() => DocumentScan(
    id: 'photo',
    userId: 'owner',
    scanType: DocumentScanType.vehiclePhoto,
    status: DocumentScanStatus.completed,
    source: 'gallery',
    localFilePath: file.path,
    createdAt: now,
    updatedAt: now,
  );
  Map<String, dynamic> metadata() => {
    'version': 1,
    'constatId': 'constat',
    'storageProvider': 'firebase',
    'storageKey': 'constat_evidence/v1/owner/constat/photo/original',
    'contentType': 'image/png',
    'sha256': '0' * 64,
    'byteLength': original.length,
  };
  Map<String, dynamic> serverScan() => {
    ...local().copyWith(localFilePath: null).toJson(),
    'evidence': metadata(),
    'uploadStatus': 'uploaded',
  };
  final constat = Constat(
    id: 'constat',
    userId: 'owner',
    referenceNumber: 'SYNTHETIC',
    status: ConstatStatus.draft,
    isAutoFilled: false,
    photoScanIds: const ['photo'],
    supportingDocumentScanIds: const [],
    createdAt: now,
    updatedAt: now,
  );

  test(
    'upload sends original bytes and returns durable metadata under same identity',
    () async {
      final service = ConstatEvidenceService(
        invoke: (name, data) async {
          expect(name, 'uploadConstatEvidence');
          expect(data['scanId'], 'photo');
          expect(data['constatId'], 'constat');
          expect(base64Decode(data['base64'] as String), original);
          expect(data.containsKey('ownerUid'), isFalse);
          return serverScan();
        },
      );
      final uploaded = await service.upload(
        constatId: 'constat',
        scan: local(),
      );
      expect(uploaded.evidence, isNotNull);
      expect(uploaded.fileUrl, isNull);
      expect(uploaded.id, 'photo');
      expect(uploaded.localFilePath, file.path);
      expect(await file.readAsBytes(), original);
    },
  );
  test('backend unavailable retains the original for recovery', () async {
    final service = ConstatEvidenceService(
      invoke: (_, _) async => throw const SocketException('offline'),
    );
    await expectLater(
      service.upload(constatId: 'constat', scan: local()),
      throwsA(isA<SocketException>()),
    );
    expect(await file.readAsBytes(), original);
  });
  test('retry resends the same logical scan identity', () async {
    final ids = <String>[];
    final service = ConstatEvidenceService(
      invoke: (_, data) async {
        ids.add(data['scanId'] as String);
        if (ids.length == 1) throw const SocketException('lost response');
        return serverScan();
      },
    );
    await expectLater(
      service.upload(constatId: 'constat', scan: local()),
      throwsA(isA<SocketException>()),
    );
    await service.upload(constatId: 'constat', scan: local());
    expect(ids, ['photo', 'photo']);
  });
  test('wrong server owner or cross-constat metadata is rejected', () async {
    for (final patch in [
      {'userId': 'other'},
      {
        'evidence': {...metadata(), 'constatId': 'other'},
      },
    ]) {
      final service = ConstatEvidenceService(
        invoke: (_, _) async => {...serverScan(), ...patch},
      );
      await expectLater(
        service.upload(constatId: 'constat', scan: local()),
        throwsFormatException,
      );
    }
  });
  test('missing original fails before backend access', () async {
    await file.delete();
    var calls = 0;
    final service = ConstatEvidenceService(
      invoke: (_, _) async {
        calls++;
        return serverScan();
      },
    );
    await expectLater(
      service.upload(constatId: 'constat', scan: local()),
      throwsA(isA<FileSystemException>()),
    );
    expect(calls, 0);
  });
  test('durable byte resolver supplies only canonical identity', () async {
    final scan = DocumentScan.fromJson(serverScan());
    final service = ConstatEvidenceService(
      invoke: (name, data) async {
        expect(name, 'readConstatEvidence');
        expect(data, {
          'ownerUid': 'owner',
          'constatId': 'constat',
          'scanId': 'photo',
        });
        return {'base64': base64Encode(original), 'contentType': 'image/png'};
      },
    );
    expect(await service.read(scan), original);
  });
  test('invalid resolver responses fail safely', () async {
    for (final result in <Map<String, dynamic>>[
      {},
      {'base64': 'AA==', 'contentType': 'image/png'},
      {'base64': base64Encode(original), 'contentType': 'text/html'},
    ]) {
      final service = ConstatEvidenceService(invoke: (_, _) async => result);
      await expectLater(
        service.read(DocumentScan.fromJson(serverScan())),
        throwsFormatException,
      );
    }
  });
  test(
    'legacy and malformed evidence metadata are readable without an evidence claim',
    () {
      expect(DocumentScan.fromJson(local().toJson()).evidence, isNull);
      for (final invalid in [
        null,
        [],
        'bad',
        {...metadata(), 'storageKey': '../other'},
        {...metadata(), 'byteLength': -1},
        {...metadata(), 'contentType': 'image/svg+xml'},
      ]) {
        expect(
          DocumentScan.fromJson({
            ...local().toJson(),
            'evidence': invalid,
          }).evidence,
          isNull,
        );
      }
      expect(DocumentScan.tryFromJson({'id': 12}), isNull);
      for (final snapshots in [
        null,
        'corrupt',
        [
          12,
          null,
          {'id': 'photo'},
        ],
      ]) {
        expect(
          () => Constat.fromJson({
            ...constat.toJson(),
            'photoScansSnapshot': snapshots,
          }),
          returnsNormally,
        );
      }
    },
  );
  test(
    'pending upload survives a Hive codec restart with original path and stable request',
    () {
      final draft = LocalConstatDraft(
        constat: constat,
        scans: [local()],
        savedAt: now,
        clientRequestId: 'request-distinct',
        syncStatus: LocalDraftSyncStatus.uploading,
        retryCount: 1,
      );
      const codec = LocalDraftCodec();
      final restored = codec.decode(codec.encode(draft)).draft!;
      expect(restored.clientRequestId, 'request-distinct');
      expect(restored.scans.single.localFilePath, file.path);
      expect(restored.syncStatus, LocalDraftSyncStatus.uploading);
    },
  );
  test(
    'only confirmed durable evidence can pass the submission integrity gate',
    () {
      final transient = local().copyWith(
        fileUrl: 'https://yolo.invalid/api/results/request/image.jpg',
      );
      expect(
        validateLinkedScans(
          constat: constat,
          scans: [transient],
          requireRemotePhotos: true,
        ).isValid,
        isFalse,
      );
      final durable = local().copyWith(
        evidence: PhotoEvidence.fromJson(
          metadata(),
          ownerUid: 'owner',
          scanId: 'photo',
        ),
      );
      expect(
        validateLinkedScans(
          constat: constat,
          scans: [durable],
          requireRemotePhotos: true,
        ).isValid,
        isTrue,
      );
      expect(
        validateLinkedScans(
          constat: constat,
          scans: [durable.copyWith(userId: 'other')],
          requireRemotePhotos: true,
        ).isValid,
        isFalse,
      );
    },
  );
}
