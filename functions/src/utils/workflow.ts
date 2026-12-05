/**
 * Pure workflow contracts shared by the callable functions and triggers.
 *
 * Keeping these checks free of Firebase dependencies makes the security
 * decisions directly unit-testable while the emulator suite verifies the
 * surrounding transactions and authorization boundaries.
 */

import {
  isNonEmptyString,
  isValidInsuranceNumber,
  normalizeInsuranceNumber,
} from './validation.js';

export type DataRecord = Record<string, unknown>;

export function isDataRecord(value: unknown): value is DataRecord {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

export interface RegistrationInput {
  firstName: string;
  lastName: string;
  phone: string;
  insuranceNumber: string;
}

export type ParsedRegistrationInput =
  | {ok: true; value: RegistrationInput}
  | {ok: false; message: string};

export function parseRegistrationInput(data: unknown): ParsedRegistrationInput {
  if (!isDataRecord(data)) {
    return {ok: false, message: 'Invalid request data'};
  }

  if (!isNonEmptyString(data.firstName)) {
    return {ok: false, message: 'First name is required'};
  }
  if (!isNonEmptyString(data.lastName)) {
    return {ok: false, message: 'Last name is required'};
  }
  if (!isNonEmptyString(data.phone)) {
    return {ok: false, message: 'Phone number is required'};
  }
  if (!isValidInsuranceNumber(data.insuranceNumber)) {
    return {ok: false, message: 'Invalid insurance number'};
  }

  return {
    ok: true,
    value: {
      firstName: data.firstName.trim(),
      lastName: data.lastName.trim(),
      phone: data.phone.trim(),
      insuranceNumber: normalizeInsuranceNumber(data.insuranceNumber),
    },
  };
}

export type RegistrationState =
  | 'create'
  | 'idempotent'
  | 'mapping-conflict'
  | 'inconsistent';

export function classifyRegistrationState(
  userData: DataRecord | undefined,
  mappingData: DataRecord | undefined,
  authUid: string,
  normalizedInsuranceNumber: string
): RegistrationState {
  if (!userData && !mappingData) return 'create';
  if (mappingData) {
    const mappingUid = mappingData.uid;
    if (!isNonEmptyString(mappingUid)) return 'inconsistent';
    // Ownership conflict takes precedence over partial-state classification:
    // a fresh caller encountering another UID's mapping is a normal duplicate
    // claim, including the loser of a concurrent reservation race.
    if (mappingUid !== authUid) return 'mapping-conflict';
  }
  if (!userData || !mappingData) return 'inconsistent';

  const existingInsuranceNumber = userData.insuranceNumber;
  if (!isValidInsuranceNumber(existingInsuranceNumber)) return 'inconsistent';

  return normalizeInsuranceNumber(existingInsuranceNumber) === normalizedInsuranceNumber
    ? 'idempotent'
    : 'inconsistent';
}

export function hasAdminRole(userData: DataRecord | undefined): boolean {
  return userData?.role === 'admin';
}

export type HandoffEligibility =
  | {eligible: true; normalizedInsuranceNumber: string}
  | {eligible: false; reason: string};

export function evaluateHandoffEligibility(
  data: DataRecord,
  ownerUid: string,
  constatId: string
): HandoffEligibility {
  if (data.id !== constatId || data.userId !== ownerUid) {
    return {eligible: false, reason: 'invalid-master-identity'};
  }
  if (data.status !== 'submitted') {
    return {eligible: false, reason: 'not-submitted'};
  }
  if ((data.approvalStatus ?? 'none') !== 'none') {
    return {eligible: false, reason: 'workflow-already-started'};
  }
  if (isNonEmptyString(data.approvalRequestedToUid)) {
    return {eligible: false, reason: 'already-assigned'};
  }

  const snapshot = data.partyBTargetInsuranceSnapshot;
  if (!isDataRecord(snapshot) || !isValidInsuranceNumber(snapshot.insuranceNumber)) {
    return {eligible: false, reason: 'missing-target-insurance'};
  }

  return {
    eligible: true,
    normalizedInsuranceNumber: normalizeInsuranceNumber(snapshot.insuranceNumber),
  };
}

export type HandoffTarget =
  | {assignable: true; targetUid: string}
  | {assignable: false; reason: string};

export function evaluateHandoffTarget(
  mappingData: DataRecord | undefined,
  ownerUid: string
): HandoffTarget {
  if (!mappingData) return {assignable: false, reason: 'mapping-missing'};
  if (!isNonEmptyString(mappingData.uid)) {
    return {assignable: false, reason: 'mapping-invalid'};
  }
  if (mappingData.uid === ownerUid) {
    return {assignable: false, reason: 'self-assignment'};
  }
  if (isNonEmptyString(mappingData.status) && mappingData.status !== 'active') {
    return {assignable: false, reason: 'mapping-inactive'};
  }
  return {assignable: true, targetUid: mappingData.uid};
}

export function acceptedMasterApprover(
  data: DataRecord,
  ownerUid: string,
  constatId: string
): string | null {
  if (
    data.id !== constatId ||
    data.userId !== ownerUid ||
    data.status !== 'submitted' ||
    data.approvalStatus !== 'accepted' ||
    !isNonEmptyString(data.approvalRequestedToUid) ||
    data.partyBConfirmedByUid !== data.approvalRequestedToUid
  ) {
    return null;
  }
  return data.approvalRequestedToUid;
}

export function mirrorMatchesAcceptedMaster(
  mirror: DataRecord,
  master: DataRecord,
  ownerUid: string,
  constatId: string,
  approverUid: string
): boolean {
  return (
    mirror.id === constatId &&
    mirror.userId === ownerUid &&
    mirror.ownerUid === ownerUid &&
    mirror.approverUid === approverUid &&
    mirror.sourceMasterPath === `users/${ownerUid}/constats/${constatId}` &&
    mirror.status === 'submitted' &&
    mirror.approvalStatus === 'accepted' &&
    mirror.partyBConfirmedByUid === approverUid &&
    mirror.referenceNumber === master.referenceNumber
  );
}

export interface AdminDecisionInput {
  constatId: string;
  decision: 'approved' | 'rejected';
  comment?: string;
}

export type ParsedAdminDecisionInput =
  | {ok: true; value: AdminDecisionInput}
  | {ok: false; message: string};

export function parseAdminDecisionInput(data: unknown): ParsedAdminDecisionInput {
  if (!isDataRecord(data)) return {ok: false, message: 'Invalid request data'};
  if (!isNonEmptyString(data.constatId)) {
    return {ok: false, message: 'constatId is required'};
  }
  if (data.decision !== 'approved' && data.decision !== 'rejected') {
    return {ok: false, message: 'decision must be "approved" or "rejected"'};
  }
  if (data.decision === 'rejected' && !isNonEmptyString(data.comment)) {
    return {ok: false, message: 'comment is required for rejection'};
  }

  const comment = isNonEmptyString(data.comment) ? data.comment.trim() : undefined;
  return {
    ok: true,
    value: {constatId: data.constatId.trim(), decision: data.decision, comment},
  };
}

export type AdminDecisionState = 'new' | 'idempotent' | 'conflict' | 'inconsistent';

function adminDecisionValue(data: DataRecord): string | null {
  const value = data.adminReviewStatus;
  return value === 'approved' || value === 'rejected' ? value : null;
}

export function classifyAdminDecisionState(
  master: DataRecord,
  mirror: DataRecord,
  requestedDecision: 'approved' | 'rejected'
): AdminDecisionState {
  const masterDecision = adminDecisionValue(master);
  const mirrorDecision = adminDecisionValue(mirror);
  const masterHasUnknown =
    master.adminReviewStatus !== undefined &&
    master.adminReviewStatus !== null &&
    master.adminReviewStatus !== '' &&
    masterDecision === null;
  const mirrorHasUnknown =
    mirror.adminReviewStatus !== undefined &&
    mirror.adminReviewStatus !== null &&
    mirror.adminReviewStatus !== '' &&
    mirrorDecision === null;

  if (masterHasUnknown || mirrorHasUnknown) return 'inconsistent';
  if (!masterDecision && !mirrorDecision) return 'new';
  if (!masterDecision || !mirrorDecision) return 'inconsistent';
  if (masterDecision === requestedDecision && mirrorDecision === requestedDecision) {
    return 'idempotent';
  }
  return 'conflict';
}

export interface InsuranceChangeInput {
  requestId: string;
  adminComment?: string;
}

export type ParsedInsuranceChangeInput =
  | {ok: true; value: InsuranceChangeInput}
  | {ok: false; message: string};

export function parseInsuranceChangeInput(
  data: unknown,
  commentRequired: boolean
): ParsedInsuranceChangeInput {
  if (!isDataRecord(data)) return {ok: false, message: 'Invalid request data'};
  if (!isNonEmptyString(data.requestId)) {
    return {ok: false, message: 'requestId is required'};
  }
  if (commentRequired && !isNonEmptyString(data.adminComment)) {
    return {ok: false, message: 'adminComment is required for rejection'};
  }
  return {
    ok: true,
    value: {
      requestId: data.requestId.trim(),
      adminComment: isNonEmptyString(data.adminComment) ? data.adminComment.trim() : undefined,
    },
  };
}

export interface PendingInsuranceChange {
  userId: string;
  oldInsuranceNumber: string;
  newInsuranceNumber: string;
}

export type ParsedPendingInsuranceChange =
  | {ok: true; value: PendingInsuranceChange}
  | {ok: false; reason: string};

export function parsePendingInsuranceChange(
  requestData: DataRecord,
  requestId: string
): ParsedPendingInsuranceChange {
  if (requestData.id !== requestId) return {ok: false, reason: 'request-id-mismatch'};
  if (requestData.status !== 'pending') return {ok: false, reason: 'request-not-pending'};
  if (!isNonEmptyString(requestData.userId)) {
    return {ok: false, reason: 'missing-user-id'};
  }
  if (!isValidInsuranceNumber(requestData.oldInsuranceNumber)) {
    return {ok: false, reason: 'invalid-old-insurance-number'};
  }
  if (!isValidInsuranceNumber(requestData.requestedInsuranceNumber)) {
    return {ok: false, reason: 'invalid-new-insurance-number'};
  }

  const oldInsuranceNumber = normalizeInsuranceNumber(requestData.oldInsuranceNumber);
  const newInsuranceNumber = normalizeInsuranceNumber(requestData.requestedInsuranceNumber);
  if (oldInsuranceNumber === newInsuranceNumber) {
    return {ok: false, reason: 'insurance-number-unchanged'};
  }

  return {
    ok: true,
    value: {
      userId: requestData.userId,
      oldInsuranceNumber,
      newInsuranceNumber,
    },
  };
}

export type InsuranceOwnershipState =
  | 'valid'
  | 'user-root-mismatch'
  | 'profile-mismatch'
  | 'old-mapping-mismatch'
  | 'new-mapping-conflict';

export function evaluateInsuranceOwnership(
  userData: DataRecord,
  profileData: DataRecord | undefined,
  oldMappingData: DataRecord | undefined,
  newMappingData: DataRecord | undefined,
  userId: string,
  oldInsuranceNumber: string
): InsuranceOwnershipState {
  if (
    !isValidInsuranceNumber(userData.insuranceNumber) ||
    normalizeInsuranceNumber(userData.insuranceNumber) !== oldInsuranceNumber
  ) {
    return 'user-root-mismatch';
  }

  if (profileData) {
    const profileValues = [profileData.contractNumber, profileData.insuranceNumber]
      .filter(isValidInsuranceNumber)
      .map(normalizeInsuranceNumber);
    if (profileValues.some((value) => value !== oldInsuranceNumber)) {
      return 'profile-mismatch';
    }
  }

  if (oldMappingData && oldMappingData.uid !== userId) {
    return 'old-mapping-mismatch';
  }
  if (newMappingData && newMappingData.uid !== userId) {
    return 'new-mapping-conflict';
  }
  return 'valid';
}

export function handoffNotificationId(constatId: string): string {
  return `notif_${constatId}`;
}

export function adminDecisionNotificationId(
  constatId: string,
  decision: 'approved' | 'rejected'
): string {
  return `notif_admin_${decision}_${constatId}`;
}

export function insuranceChangeNotificationId(
  requestId: string,
  decision: 'approved' | 'rejected'
): string {
  return `notif_insurance_${decision}_${requestId}`;
}

export interface NotificationPayloadInput {
  id: string;
  userId: string;
  type: string;
  title: string;
  body: string;
  createdAt: string;
  constatId?: string;
  ownerUid?: string;
}

export function buildNotificationPayload(input: NotificationPayloadInput): DataRecord {
  const payload: DataRecord = {
    id: input.id,
    userId: input.userId,
    type: input.type,
    title: input.title,
    body: input.body,
    read: false,
    createdAt: input.createdAt,
  };
  if (input.constatId) payload.constatId = input.constatId;
  if (input.ownerUid) payload.ownerUid = input.ownerUid;
  return payload;
}
