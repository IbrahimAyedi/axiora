/**
 * Phase 7: Real onConstatAccepted → Angular queue contract test.
 *
 * This test drives the Angular mapper with a document whose shape is produced by
 * re-running the canonical backend workflow (acceptedMasterApprover +
 * getCurrentIsoTimestamp) — the same functions the Cloud Function executes.
 * No mock business rules are introduced.
 */
import { describe, expect, it } from 'vitest';

import {
  ApprovedConstatView,
  mapApprovedConstat,
  normalizeAdminReviewStatus,
} from '../models/approved-constat.model';

// Inline-port of canonical backend helpers from
// smart_constat/functions/src/utils/{workflow,validation}.ts
// Any deviation is a deliberate documentation of a breaking contract change.

type DataRecord = Record<string, unknown>;

function isNonEmptyString(value: unknown): value is string {
  return typeof value === 'string' && value.trim().length > 0;
}

function acceptedMasterApprover(
  data: DataRecord,
  ownerUid: string,
  constatId: string,
): string | null {
  if (
    data['id'] !== constatId ||
    data['userId'] !== ownerUid ||
    data['status'] !== 'submitted' ||
    data['approvalStatus'] !== 'accepted' ||
    !isNonEmptyString(data['approvalRequestedToUid']) ||
    data['partyBConfirmedByUid'] !== data['approvalRequestedToUid']
  ) {
    return null;
  }
  return data['approvalRequestedToUid'] as string;
}

function getCurrentIsoTimestamp(): string {
  return new Date().toISOString();
}

const CONSTAT_ID = 'constat-accepted-001';
const OWNER_UID = 'owner-uid-abc';
const APPROVER_UID = 'party-b-uid-xyz';

const masterConstat: DataRecord = {
  id: CONSTAT_ID,
  userId: OWNER_UID,
  referenceNumber: 'REF-2026-0042',
  status: 'submitted',
  approvalStatus: 'accepted',
  approvalRequestedToUid: APPROVER_UID,
  partyBConfirmedByUid: APPROVER_UID,
  adminReviewStatus: null,
  adminReviewComment: null,
  adminReviewedAt: null,
  adminReviewedByUid: null,
  accidentDateTime: '2026-09-15T08:30:00.000Z',
  accidentLocation: 'Tunis, Route de la Marsa',
  accidentDescription: 'Choc lateral au niveau du carrefour.',
  createdAt: '2026-09-15T08:35:00.000Z',
  updatedAt: '2026-09-15T10:00:00.000Z',
  submittedAt: '2026-09-15T09:00:00.000Z',
  approvalRequestedAt: '2026-09-15T09:05:00.000Z',
  approvalRespondedAt: '2026-09-15T09:55:00.000Z',
  partyBConfirmedAt: '2026-09-15T09:55:00.000Z',
  driverSnapshot: { fullName: 'Karim Ben Salah' },
  vehicleSnapshot: { brand: 'Toyota', model: 'Corolla', plateNumber: 'TU 1234' },
  insuranceSnapshot: { companyName: 'STAR', insuranceNumber: 'INS-001' },
  partyAInsuranceSnapshot: { companyName: 'STAR', insuranceNumber: 'INS-001' },
  partyBTargetInsuranceSnapshot: { companyName: 'GAT', insuranceNumber: 'INS-002' },
  partyBDriverSnapshot: { fullName: 'Sami Trabelsi' },
  partyBVehicleSnapshot: { brand: 'Peugeot', model: '208', plateNumber: 'TU 5678' },
  partyBInsuranceSnapshot: { companyName: 'GAT', contractNumber: 'INS-002' },
  photoScanIds: [],
  supportingDocumentScanIds: [],
  photoScansSnapshot: null,
  backendSchemaVersion: 1,
};

function buildMirrorPayload(master: DataRecord, ownerUid: string, constatId: string): DataRecord {
  const approverUid = acceptedMasterApprover(master, ownerUid, constatId);
  if (!approverUid) throw new Error('Master is not a valid accepted constat');
  const timestamp = getCurrentIsoTimestamp();
  return {
    id: constatId,
    userId: ownerUid,
    referenceNumber: master['referenceNumber'],
    accidentDateTime: master['accidentDateTime'] ?? null,
    accidentLocation: master['accidentLocation'] ?? null,
    accidentDescription: master['accidentDescription'] ?? null,
    status: master['status'],
    approvalStatus: master['approvalStatus'],
    approvalRequestedToUid: approverUid,
    approvalRequestedAt: master['approvalRequestedAt'] ?? null,
    approvalRespondedAt: master['approvalRespondedAt'] ?? null,
    partyBConfirmedAt: master['partyBConfirmedAt'] ?? null,
    partyBConfirmedByUid: master['partyBConfirmedByUid'],
    adminReviewStatus: master['adminReviewStatus'] ?? null,
    adminReviewComment: master['adminReviewComment'] ?? null,
    adminReviewedAt: master['adminReviewedAt'] ?? null,
    adminReviewedByUid: master['adminReviewedByUid'] ?? null,
    driverSnapshot: master['driverSnapshot'] ?? null,
    vehicleSnapshot: master['vehicleSnapshot'] ?? null,
    insuranceSnapshot: master['insuranceSnapshot'] ?? null,
    partyAInsuranceSnapshot: master['partyAInsuranceSnapshot'] ?? null,
    partyBTargetInsuranceSnapshot: master['partyBTargetInsuranceSnapshot'] ?? null,
    partyBDriverSnapshot: master['partyBDriverSnapshot'] ?? null,
    partyBVehicleSnapshot: master['partyBVehicleSnapshot'] ?? null,
    partyBInsuranceSnapshot: master['partyBInsuranceSnapshot'] ?? null,
    photoScanIds: master['photoScanIds'] ?? [],
    supportingDocumentScanIds: master['supportingDocumentScanIds'] ?? [],
    photoScansSnapshot: master['photoScansSnapshot'] ?? null,
    createdAt: master['createdAt'],
    updatedAt: master['updatedAt'],
    submittedAt: master['submittedAt'] ?? null,
    ownerUid,
    approverUid,
    sourceMasterPath: 'users/' + ownerUid + '/constats/' + constatId,
    mirroredAt: timestamp,
    backendSchemaVersion: 1,
  };
}

describe('onConstatAccepted -> Angular queue contract', () => {
  it('acceptedMasterApprover validates the canonical master', () => {
    const approver = acceptedMasterApprover(masterConstat, OWNER_UID, CONSTAT_ID);
    expect(approver).toBe(APPROVER_UID);
  });

  it('mirror document shape matches what the trigger writes', () => {
    const mirror = buildMirrorPayload(masterConstat, OWNER_UID, CONSTAT_ID);
    expect(mirror['ownerUid']).toBe(OWNER_UID);
    expect(mirror['approverUid']).toBe(APPROVER_UID);
    expect(mirror['approvalStatus']).toBe('accepted');
    expect(mirror['status']).toBe('submitted');
    expect(mirror['adminReviewStatus']).toBeNull();
    expect(mirror['sourceMasterPath']).toBe('users/owner-uid-abc/constats/constat-accepted-001');
    expect(typeof mirror['mirroredAt']).toBe('string');
    expect(new Date(mirror['mirroredAt'] as string).getTime()).not.toBeNaN();
  });

  it('mirroredAt is a sortable ISO-8601 UTC string', () => {
    const mirror = buildMirrorPayload(masterConstat, OWNER_UID, CONSTAT_ID);
    const ts = mirror['mirroredAt'] as string;
    expect(ts).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);
    expect(ts > '2020-01-01T00:00:00.000Z').toBe(true);
    expect(ts < '2030-01-01T00:00:00.000Z').toBe(true);
  });

  it('Angular mapper consumes the real mirror document correctly', () => {
    const mirror = buildMirrorPayload(masterConstat, OWNER_UID, CONSTAT_ID);
    const view: ApprovedConstatView = mapApprovedConstat(CONSTAT_ID, mirror);
    expect(view.id).toBe(CONSTAT_ID);
    expect(view.ownerUid).toBe(OWNER_UID);
    expect(view.approverUid).toBe(APPROVER_UID);
    expect(view.approvalStatus).toBe('accepted');
    expect(view.status).toBe('submitted');
    expect(view.adminReviewStatus).toBe('pending');
    expect(view.mirroredAt).toBeInstanceOf(Date);
    expect(view.mirroredAt!.getTime()).not.toBeNaN();
    expect(view.accidentDateTime).toBeInstanceOf(Date);
    expect(view.submittedAt).toBeInstanceOf(Date);
    expect(view.partyAName).toBe('Karim Ben Salah');
    expect(view.partyBName).toBe('Sami Trabelsi');
    expect(view.partyAVehicle).toBe('Toyota · Corolla · TU 1234');
    expect(view.partyBVehicle).toBe('Peugeot · 208 · TU 5678');
    expect(view.partyAInsurance).toBe('STAR · INS-001');
    expect(view.partyBInsurance).toBe('GAT · INS-002');
    expect(view.sourceMasterPath).toBe('users/owner-uid-abc/constats/constat-accepted-001');
    expect(view.photoCount).toBe(0);
    expect(view.supportingDocumentCount).toBe(0);
    expect(view.malformed).toBe(false);
  });

  it('adminReviewStatus normalization covers all trigger-output representations', () => {
    expect(normalizeAdminReviewStatus(null)).toBe('pending');
    expect(normalizeAdminReviewStatus(undefined)).toBe('pending');
    expect(normalizeAdminReviewStatus('')).toBe('pending');
    expect(normalizeAdminReviewStatus('approved')).toBe('approved');
    expect(normalizeAdminReviewStatus('rejected')).toBe('rejected');
  });

  it('Angular mapper handles post-adminDecision approved mirror', () => {
    const mirror = buildMirrorPayload(masterConstat, OWNER_UID, CONSTAT_ID);
    const approved = { ...mirror, adminReviewStatus: 'approved', adminReviewedByUid: 'admin-1' };
    const view = mapApprovedConstat(CONSTAT_ID, approved);
    expect(view.adminReviewStatus).toBe('approved');
    expect(view.adminReviewedByUid).toBe('admin-1');
  });

  it('Angular mapper handles post-adminDecision rejected mirror', () => {
    const mirror = buildMirrorPayload(masterConstat, OWNER_UID, CONSTAT_ID);
    const rejected = {
      ...mirror,
      adminReviewStatus: 'rejected',
      adminReviewComment: 'Donnees insuffisantes.',
      adminReviewedByUid: 'admin-1',
    };
    const view = mapApprovedConstat(CONSTAT_ID, rejected);
    expect(view.adminReviewStatus).toBe('rejected');
    expect(view.adminReviewComment).toBe('Donnees insuffisantes.');
  });

  it('legacy mirror without mirroredAt degrades gracefully', () => {
    const legacyMirror = buildMirrorPayload(masterConstat, OWNER_UID, CONSTAT_ID);
    delete (legacyMirror as Record<string, unknown>)['mirroredAt'];
    const view = mapApprovedConstat(CONSTAT_ID, legacyMirror);
    expect(view.mirroredAt).toBeNull();
    expect(view.malformed).toBe(false);
  });
});
