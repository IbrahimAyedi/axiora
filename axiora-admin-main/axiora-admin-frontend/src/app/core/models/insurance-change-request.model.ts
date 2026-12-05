import { Timestamp } from 'firebase/firestore';

export type InsuranceChangeStatus = 'pending' | 'approved' | 'rejected' | 'unknown';

export interface InsuranceChangeRequestView {
  readonly id: string;
  readonly userId: string | null;
  readonly userEmail: string | null;
  readonly userFullName: string | null;
  readonly oldInsuranceNumber: string | null;
  readonly requestedInsuranceNumber: string | null;
  readonly status: InsuranceChangeStatus;
  readonly reason: string | null;
  readonly createdAt: Date | null;
  readonly reviewedAt: Date | null;
  readonly reviewedBy: string | null;
  readonly adminComment: string | null;
  readonly malformed: boolean;
}

type DataRecord = Readonly<Record<string, unknown>>;

function record(value: unknown): DataRecord | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? (value as DataRecord)
    : null;
}

function text(value: unknown): string | null {
  return typeof value === 'string' && value.trim() ? value.trim() : null;
}

export function normalizeInsuranceChangeStatus(value: unknown): InsuranceChangeStatus {
  return value === 'pending' || value === 'approved' || value === 'rejected' ? value : 'unknown';
}

export function toInsuranceDate(value: unknown): Date | null {
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (value instanceof Timestamp) return value.toDate();
  if (typeof value === 'object' && value !== null && 'toDate' in value) {
    try {
      const date = (value as { toDate: () => unknown }).toDate();
      return date instanceof Date && !Number.isNaN(date.getTime()) ? date : null;
    } catch {
      return null;
    }
  }
  if (typeof value !== 'string' || !value.trim()) return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
}

export function mapInsuranceChangeRequest(
  documentId: string,
  value: unknown,
): InsuranceChangeRequestView {
  const source = record(value) ?? {};
  const embeddedId = text(source['id']);
  const userId = text(source['userId']);
  const oldInsuranceNumber = text(source['oldInsuranceNumber']);
  const requestedInsuranceNumber = text(source['requestedInsuranceNumber']);
  const status = normalizeInsuranceChangeStatus(source['status']);
  const createdAt = toInsuranceDate(source['createdAt']);
  const pendingReviewFieldsValid =
    status !== 'pending' ||
    (source['reviewedAt'] == null &&
      source['reviewedBy'] == null &&
      source['adminComment'] == null);

  return {
    id: documentId,
    userId,
    userEmail: text(source['userEmail']),
    userFullName: text(source['userFullName']),
    oldInsuranceNumber,
    requestedInsuranceNumber,
    status,
    reason: text(source['reason']),
    createdAt,
    reviewedAt: toInsuranceDate(source['reviewedAt']),
    reviewedBy: text(source['reviewedBy']),
    adminComment: text(source['adminComment']),
    malformed:
      embeddedId !== documentId ||
      !userId ||
      !oldInsuranceNumber ||
      !requestedInsuranceNumber ||
      oldInsuranceNumber.toUpperCase() === requestedInsuranceNumber.toUpperCase() ||
      status === 'unknown' ||
      !createdAt ||
      !pendingReviewFieldsValid,
  };
}
