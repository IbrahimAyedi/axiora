import {createHash} from 'node:crypto';
import {Firestore} from 'firebase-admin/firestore';
import {getStorage} from 'firebase-admin/storage';
import {HttpsError} from 'firebase-functions/v2/https';
import {DataRecord, hasAdminRole, isDataRecord} from '../utils/workflow.js';

export const MAX_EVIDENCE_BYTES = 8 * 1024 * 1024;
const MAX_PHOTOS = 20;

function sanitizeDamageMetadata(value: unknown): DataRecord {
  if (!isDataRecord(value)) return {};
  if (Buffer.byteLength(JSON.stringify(value)) > 32768) {
    throw new HttpsError('invalid-argument', 'Damage metadata too large');
  }
  const allowed = ['confidence', 'damageDetected', 'detectedImagesCount', 'imagesCount',
    'totalDetections', 'summary', 'results', 'costEstimation', 'analysisStatus'];
  const omitted = new Set(['__proto__', 'constructor', 'prototype', 'annotatedImageUrl',
    'annotated_image_url', 'imageUrl', 'image_url', 'localFilePath', 'fileUrl', 'thumbnailUrl', 'ocrRawText']);
  const clean = (item: unknown, depth: number): unknown => {
    if (depth > 12) return null;
    if (typeof item === 'string') return item.slice(0, 2048);
    if (typeof item === 'boolean' || item === null) return item;
    if (typeof item === 'number') return Number.isFinite(item) ? item : null;
    if (Array.isArray(item)) return item.slice(0, 200).map((child) => clean(child, depth + 1));
    if (isDataRecord(item)) return Object.fromEntries(Object.entries(item)
      .filter(([key]) => !omitted.has(key)).map(([key, child]) => [key, clean(child, depth + 1)]));
    return null;
  };
  return Object.fromEntries(allowed.filter((key) => value[key] !== undefined).map((key) => [key, clean(value[key], 0)]));
}

function segment(value: unknown): string {
  if (typeof value !== 'string' || !/^[A-Za-z0-9_.-]{1,128}$/.test(value) ||
      value === '.' || value === '..') {
    throw new HttpsError('invalid-argument', 'Invalid evidence identity');
  }
  return value;
}

export function evidenceKey(ownerUid: string, constatId: string, scanId: string): string {
  return `constat_evidence/v1/${segment(ownerUid)}/${segment(constatId)}/${segment(scanId)}/original`;
}

export function imageContentType(bytes: Buffer): string {
  if (bytes.length >= 3 && bytes.subarray(0, 3).equals(Buffer.from([255, 216, 255]))) return 'image/jpeg';
  if (bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) return 'image/png';
  if (bytes.length >= 12 && bytes.toString('ascii', 0, 4) === 'RIFF' &&
      bytes.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
  throw new HttpsError('invalid-argument', 'Unsupported image');
}

export interface EvidenceMetadata extends DataRecord {
  version: 1;
  constatId: string;
  storageProvider: 'firebase';
  storageKey: string;
  contentType: string;
  sha256: string;
  byteLength: number;
}

export function validEvidence(value: unknown, ownerUid: string, constatId: string, scanId: string): value is EvidenceMetadata {
  if (!isDataRecord(value)) return false;
  try {
    return value.version === 1 && value.constatId === constatId && value.storageProvider === 'firebase' &&
      value.storageKey === evidenceKey(ownerUid, constatId, scanId) &&
      ['image/jpeg', 'image/png', 'image/webp'].includes(String(value.contentType)) &&
      typeof value.sha256 === 'string' && /^[a-f0-9]{64}$/.test(value.sha256) &&
      Number.isInteger(value.byteLength) && Number(value.byteLength) > 0 && Number(value.byteLength) <= MAX_EVIDENCE_BYTES;
  } catch { return false; }
}

export function hasDurablePhotos(master: DataRecord, ownerUid: string, constatId: string): boolean {
  const ids = master.photoScanIds;
  if (!Array.isArray(ids) || ids.length > MAX_PHOTOS) return false;
  if (ids.length === 0) return true;
  const snapshots = master.photoScansSnapshot;
  if (!Array.isArray(snapshots)) return false;
  return ids.every((id) => typeof id === 'string' && snapshots.some((scan: unknown) =>
    isDataRecord(scan) && scan.id === id && scan.userId === ownerUid &&
    validEvidence(scan.evidence, ownerUid, constatId, id)));
}

export function mayReadEvidence(master: DataRecord, uid: string, isAdmin: boolean, adminMirrorMatches: boolean): boolean {
  if (master.userId === uid) return true;
  if (master.status !== 'submitted') return false;
  if (master.approvalRequestedToUid === uid) return true;
  return isAdmin && adminMirrorMatches && master.approvalStatus === 'accepted';
}

export interface EvidenceObjectStore {
  putImmutable(key: string, bytes: Buffer, metadata: EvidenceMetadata): Promise<void>;
  read(key: string, metadata: EvidenceMetadata): Promise<Buffer>;
}

/** Private objects: no public ACL, download token, signed URL, or client storage permission. */
export class FirebaseEvidenceObjectStore implements EvidenceObjectStore {
  async putImmutable(key: string, bytes: Buffer, metadata: EvidenceMetadata): Promise<void> {
    const file = getStorage().bucket().file(key);
    try {
      await file.save(bytes, {
        resumable: false,
        preconditionOpts: {ifGenerationMatch: 0},
        metadata: {contentType: metadata.contentType, cacheControl: 'private, no-store',
          metadata: {sha256: metadata.sha256}},
      });
    } catch (error) {
      if (!isDataRecord(error) || Number(error.code) !== 412) throw error;
      // Crash after storage success / before Firestore: reuse only identical bytes.
      const [existing] = await file.getMetadata();
      if (existing.metadata?.sha256 !== metadata.sha256 || Number(existing.size) !== bytes.length ||
          existing.contentType !== metadata.contentType) {
        throw new HttpsError('already-exists', 'Evidence identity already contains another image');
      }
    }
  }

  async read(key: string, metadata: EvidenceMetadata): Promise<Buffer> {
    const file = getStorage().bucket().file(key);
    const [stored] = await file.getMetadata();
    if (Number(stored.size) !== metadata.byteLength || stored.metadata?.sha256 !== metadata.sha256) {
      throw new HttpsError('failed-precondition', 'Evidence integrity check failed');
    }
    const [bytes] = await file.download();
    if (bytes.length !== metadata.byteLength || createHash('sha256').update(bytes).digest('hex') !== metadata.sha256) {
      throw new HttpsError('failed-precondition', 'Evidence integrity check failed');
    }
    return bytes;
  }
}

function requireMaster(master: DataRecord | undefined, ownerUid: string, constatId: string, scanId: string): asserts master is DataRecord {
  if (!master || master.id !== constatId || master.userId !== ownerUid ||
      !Array.isArray(master.photoScanIds) || !master.photoScanIds.includes(scanId) ||
      master.photoScanIds.length > MAX_PHOTOS) {
    throw new HttpsError('failed-precondition', 'Photo is not linked to this constat');
  }
}

function requireUploadSession(master: DataRecord, correctionRequestId: unknown): void {
  if (master.status === 'draft' && correctionRequestId === undefined) return;
  const history = master.partyBCorrectionRequests;
  if (master.status === 'submitted' && ['correction', 'correction_requested'].includes(String(master.approvalStatus)) &&
      typeof correctionRequestId === 'string' && correctionRequestId.length > 0 &&
      Array.isArray(history) && history.length > 0 && history.every((item, index) => {
        if (!isDataRecord(item)) return false;
        if (index < history.length - 1) return !!item.resolvedAt && !!item.resolvedByUid;
        return item.id === correctionRequestId && item.requestedByUid === master.approvalRequestedToUid &&
          typeof item.requestedByUid === 'string' && item.requestedByUid.length > 0 &&
          item.resolvedAt == null && item.resolvedByUid == null;
      })) return;
  throw new HttpsError('failed-precondition', 'Evidence upload session is no longer active');
}

export async function uploadEvidence(db: Firestore, store: EvidenceObjectStore, uid: string | undefined, data: unknown): Promise<DataRecord> {
  if (!uid) throw new HttpsError('unauthenticated', 'Authentication required');
  if (!isDataRecord(data)) throw new HttpsError('invalid-argument', 'Invalid request');
  const ownerUid = segment(uid);
  const constatId = segment(data.constatId);
  const scanId = segment(data.scanId);
  if (typeof data.base64 !== 'string' || data.base64.length > Math.ceil(MAX_EVIDENCE_BYTES / 3) * 4) {
    throw new HttpsError('invalid-argument', 'Invalid image payload');
  }
  const bytes = Buffer.from(data.base64, 'base64');
  if (!bytes.length || bytes.length > MAX_EVIDENCE_BYTES || bytes.toString('base64') !== data.base64) {
    throw new HttpsError('invalid-argument', 'Invalid image payload');
  }
  const evidence: EvidenceMetadata = {
    version: 1, constatId, storageProvider: 'firebase', storageKey: evidenceKey(ownerUid, constatId, scanId),
    contentType: imageContentType(bytes), sha256: createHash('sha256').update(bytes).digest('hex'), byteLength: bytes.length,
  };
  // Validate metadata before any storage side effect.
  const details = sanitizeDamageMetadata(data.extractedData);
  const masterRef = db.doc(`users/${ownerUid}/constats/${constatId}`);
  const before = (await masterRef.get()).data();
  requireMaster(before, ownerUid, constatId, scanId);
  requireUploadSession(before, data.correctionRequestId);

  await store.putImmutable(evidence.storageKey, bytes, evidence);
  const now = new Date().toISOString();
  // Allow only bounded display/damage data, never caller-supplied URLs/paths/owners.
  const source = data.source === 'gallery' ? 'gallery' : 'camera';
  const label = typeof data.label === 'string' ? data.label.slice(0, 120) : '';
  const scan: DataRecord = {
    id: scanId, userId: ownerUid, scanType: 'vehicle_photo', status: 'completed',
    uploadStatus: 'uploaded', source, evidence, extractedData: {...details, label}, createdAt: now, updatedAt: now,
  };
  return db.runTransaction(async (transaction) => {
    const current = (await transaction.get(masterRef)).data();
    requireMaster(current, ownerUid, constatId, scanId);
    requireUploadSession(current, data.correctionRequestId);
    const snapshots = Array.isArray(current.photoScansSnapshot) ? current.photoScansSnapshot : [];
    const previous = snapshots.find((item: unknown) => isDataRecord(item) && item.id === scanId);
    if (previous && validEvidence(previous.evidence, ownerUid, constatId, scanId)) {
      if (previous.evidence.sha256 !== evidence.sha256) throw new HttpsError('already-exists', 'Evidence identity conflict');
      return previous;
    }
    const byId = new Map<string, DataRecord>();
    for (const item of snapshots) if (isDataRecord(item) && typeof item.id === 'string') byId.set(item.id, item);
    byId.set(scanId, scan);
    const ordered = (current.photoScanIds as string[]).flatMap((id) => byId.has(id) ? [byId.get(id)!] : []);
    transaction.update(masterRef, {photoScansSnapshot: ordered});
    transaction.set(db.doc(`users/${ownerUid}/scans/${scanId}`), scan, {merge: true});
    return scan;
  });
}

export async function readEvidence(db: Firestore, store: EvidenceObjectStore, uid: string | undefined, data: unknown, adminTotpVerified = false): Promise<DataRecord> {
  if (!uid) throw new HttpsError('unauthenticated', 'Authentication required');
  if (!isDataRecord(data)) throw new HttpsError('invalid-argument', 'Invalid request');
  const ownerUid = segment(data.ownerUid), constatId = segment(data.constatId), scanId = segment(data.scanId);
  const master = (await db.doc(`users/${ownerUid}/constats/${constatId}`).get()).data();
  if (!master) throw new HttpsError('permission-denied', 'Evidence unavailable');
  let admin = false, mirrorMatches = false;
  if (uid !== ownerUid && uid !== master.approvalRequestedToUid) {
    admin = adminTotpVerified && hasAdminRole((await db.doc(`users/${uid}`).get()).data());
    if (admin) {
      const mirror = (await db.doc(`approved_constats/${constatId}`).get()).data();
      mirrorMatches = mirror?.ownerUid === ownerUid && mirror?.sourceMasterPath === `users/${ownerUid}/constats/${constatId}`;
    }
  }
  if (!mayReadEvidence(master, uid, admin, mirrorMatches)) throw new HttpsError('permission-denied', 'Evidence unavailable');
  requireMaster(master, ownerUid, constatId, scanId);
  const snapshots = Array.isArray(master.photoScansSnapshot) ? master.photoScansSnapshot : [];
  const scan = snapshots.find((item: unknown) => isDataRecord(item) && item.id === scanId && item.userId === ownerUid);
  if (!scan || !validEvidence(scan.evidence, ownerUid, constatId, scanId)) {
    throw new HttpsError('not-found', 'Durable original unavailable');
  }
  const bytes = await store.read(evidenceKey(ownerUid, constatId, scanId), scan.evidence);
  return {base64: bytes.toString('base64'), contentType: scan.evidence.contentType};
}
