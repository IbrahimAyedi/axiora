import { Timestamp } from 'firebase/firestore';

export type FirestoreDateValue = Timestamp | Date | string | null;
export type SnapshotRecord = Readonly<Record<string, unknown>>;

export interface ApprovedConstatRaw {
  readonly id?: unknown;
  readonly userId?: unknown;
  readonly ownerUid?: unknown;
  readonly approverUid?: unknown;
  readonly approvalRequestedToUid?: unknown;
  readonly referenceNumber?: unknown;
  readonly status?: unknown;
  readonly approvalStatus?: unknown;
  readonly adminReviewStatus?: unknown;
  readonly adminReviewComment?: unknown;
  readonly adminReviewedAt?: unknown;
  readonly adminReviewedByUid?: unknown;
  readonly accidentDateTime?: unknown;
  readonly accidentLocation?: unknown;
  readonly accidentDescription?: unknown;
  readonly createdAt?: unknown;
  readonly updatedAt?: unknown;
  readonly submittedAt?: unknown;
  readonly approvalRequestedAt?: unknown;
  readonly approvalRespondedAt?: unknown;
  readonly partyBConfirmedAt?: unknown;
  readonly partyBConfirmedByUid?: unknown;
  readonly sourceMasterPath?: unknown;
  readonly mirroredAt?: unknown;
  readonly backendSchemaVersion?: unknown;
  readonly driverSnapshot?: unknown;
  readonly vehicleSnapshot?: unknown;
  readonly insuranceSnapshot?: unknown;
  readonly partyAInsuranceSnapshot?: unknown;
  readonly partyBTargetInsuranceSnapshot?: unknown;
  readonly partyBDriverSnapshot?: unknown;
  readonly partyBVehicleSnapshot?: unknown;
  readonly partyBInsuranceSnapshot?: unknown;
  readonly photoScansSnapshot?: unknown;
  readonly photoScanIds?: unknown;
  readonly supportingDocumentScanIds?: unknown;
}

export type CanonicalApprovalStatus = 'accepted' | 'unknown';
export type AdminReviewStatus = 'pending' | 'approved' | 'rejected' | 'unknown';

export interface ApprovedConstatView {
  readonly id: string;
  readonly referenceNumber: string | null;
  readonly ownerUid: string | null;
  readonly approverUid: string | null;
  readonly status: string;
  readonly approvalStatus: CanonicalApprovalStatus;
  readonly adminReviewStatus: AdminReviewStatus;
  readonly adminReviewComment: string | null;
  readonly adminReviewedAt: Date | null;
  readonly adminReviewedByUid: string | null;
  readonly accidentDateTime: Date | null;
  readonly accidentLocation: string | null;
  readonly accidentDescription: string | null;
  readonly createdAt: Date | null;
  readonly submittedAt: Date | null;
  readonly mirroredAt: Date | null;
  readonly partyAName: string | null;
  readonly partyBName: string | null;
  readonly partyAVehicle: string | null;
  readonly partyBVehicle: string | null;
  readonly partyAInsurance: string | null;
  readonly partyBInsurance: string | null;
  readonly sourceMasterPath: string | null;
  readonly photoCount: number;
  readonly supportingDocumentCount: number;
  readonly malformed: boolean;
}

function record(value: unknown): SnapshotRecord | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? (value as SnapshotRecord)
    : null;
}

function text(value: unknown): string | null {
  return typeof value === 'string' && value.trim().length > 0 ? value.trim() : null;
}

function firstText(source: SnapshotRecord | null, keys: readonly string[]): string | null {
  for (const key of keys) {
    const value = text(source?.[key]);
    if (value) return value;
  }
  return null;
}

/**
 * Canonical admin review status normalization.
 *
 * Backend contract: the trigger mirrors `adminReviewStatus ?? null`; Firestore rules treat a
 * missing value or '' as "waiting for admin"; only adminDecision writes 'approved' | 'rejected'.
 * Missing, null, '' and whitespace therefore all mean pending. Any other value is 'unknown'.
 */
export function normalizeAdminReviewStatus(value: unknown): AdminReviewStatus {
  if (value === undefined || value === null) return 'pending';
  if (typeof value !== 'string') return 'unknown';
  const trimmed = value.trim();
  if (trimmed === '') return 'pending';
  return trimmed === 'approved' || trimmed === 'rejected' ? trimmed : 'unknown';
}

export function toSafeDate(value: unknown): Date | null {
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (value instanceof Timestamp) return value.toDate();
  if (typeof value === 'object' && value !== null && 'toDate' in value) {
    try {
      const converted = (value as { toDate: () => unknown }).toDate();
      return converted instanceof Date && !Number.isNaN(converted.getTime()) ? converted : null;
    } catch {
      return null;
    }
  }
  if (typeof value !== 'string' || value.trim().length === 0) return null;
  const parsed = new Date(value);
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function vehicleLabel(value: unknown): string | null {
  const source = record(value);
  const parts = [
    firstText(source, ['brand']),
    firstText(source, ['model']),
    firstText(source, ['plateNumber']),
  ].filter((part): part is string => part !== null);
  return parts.length ? parts.join(' · ') : null;
}

function insuranceLabel(value: unknown): string | null {
  const source = record(value);
  const company = firstText(source, ['companyName', 'company']);
  const number = firstText(source, ['insuranceNumber', 'contractNumber', 'attestationNumber']);
  return [company, number].filter((part): part is string => part !== null).join(' · ') || null;
}

export function mapApprovedConstat(documentId: string, value: unknown): ApprovedConstatView {
  const raw = (record(value) ?? {}) as ApprovedConstatRaw;
  const driverA = record(raw.driverSnapshot);
  const driverB = record(raw.partyBDriverSnapshot);
  const ownerUid = text(raw.ownerUid) ?? text(raw.userId);
  const approverUid = text(raw.approverUid) ?? text(raw.approvalRequestedToUid);
  const status = text(raw.status) ?? 'unknown';
  const approvalStatus: CanonicalApprovalStatus =
    raw.approvalStatus === 'accepted' ? 'accepted' : 'unknown';
  const adminReviewStatus = normalizeAdminReviewStatus(raw.adminReviewStatus);

  return {
    id: documentId,
    referenceNumber: text(raw.referenceNumber),
    ownerUid,
    approverUid,
    status,
    approvalStatus,
    adminReviewStatus,
    adminReviewComment: text(raw.adminReviewComment),
    adminReviewedAt: toSafeDate(raw.adminReviewedAt),
    adminReviewedByUid: text(raw.adminReviewedByUid),
    accidentDateTime: toSafeDate(raw.accidentDateTime),
    accidentLocation: text(raw.accidentLocation),
    accidentDescription: text(raw.accidentDescription),
    createdAt: toSafeDate(raw.createdAt),
    submittedAt: toSafeDate(raw.submittedAt),
    mirroredAt: toSafeDate(raw.mirroredAt),
    partyAName: firstText(driverA, ['fullName']),
    partyBName: firstText(driverB, ['fullName']),
    partyAVehicle: vehicleLabel(raw.vehicleSnapshot),
    partyBVehicle: vehicleLabel(raw.partyBVehicleSnapshot),
    partyAInsurance: insuranceLabel(raw.partyAInsuranceSnapshot ?? raw.insuranceSnapshot),
    partyBInsurance: insuranceLabel(
      raw.partyBInsuranceSnapshot ?? raw.partyBTargetInsuranceSnapshot,
    ),
    sourceMasterPath: text(raw.sourceMasterPath),
    photoCount: Array.isArray(raw.photoScanIds) ? raw.photoScanIds.length : 0,
    supportingDocumentCount: Array.isArray(raw.supportingDocumentScanIds)
      ? raw.supportingDocumentScanIds.length
      : 0,
    malformed: !ownerUid || !approverUid || approvalStatus !== 'accepted' || status === 'unknown',
  };
}
