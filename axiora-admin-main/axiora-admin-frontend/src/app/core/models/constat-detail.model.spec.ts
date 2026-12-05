import { describe, expect, it } from 'vitest';

import { mapConstatDetail } from './constat-detail.model';

describe('canonical constat detail mapper', () => {
  it('maps safe detail, evidence, persisted OCR and damage without backend internals', () => {
    const result = mapConstatDetail(
      'constat-1',
      {
        id: 'constat-1',
        userId: 'owner-1',
        referenceNumber: 'AX-001',
        status: 'submitted',
        approvalStatus: 'accepted',
        adminReviewStatus: 'rejected',
        adminReviewComment: 'Document illisible',
        adminReviewedByUid: 'admin-1',
        adminReviewedAt: '2026-10-08T10:00:00.000Z',
        driverSnapshot: {
          fullName: 'Conducteur A',
          licenseNumber: 'PERMIS-A',
          privateField: 'hidden',
        },
        vehicleSnapshot: { brand: 'Peugeot', model: '208', plateNumber: '123-TUN-1' },
        partyAInsuranceSnapshot: { companyName: 'Assureur', insuranceNumber: 'POL-1' },
        photoScansSnapshot: [
          {
            id: 'photo-1',
            userId: 'owner-1',
            scanType: 'vehicle_photo',
            status: 'completed',
            evidence: {
              version: 1,
              constatId: 'constat-1',
              storageProvider: 'firebase',
              storageKey: 'constat_evidence/v1/owner-1/constat-1/photo-1/original',
              contentType: 'image/png',
              sha256: 'a'.repeat(64),
              byteLength: 68,
            },
            extractedData: {
              label: 'Avant',
              damageDetected: true,
              totalDetections: 1,
              results: [{ detections: [{ label: 'dent', imageUrl: 'hidden' }] }],
              costEstimation: { total: 120, currency: 'TND' },
            },
          },
        ],
      },
      [
        {
          id: 'scan-ocr',
          scanType: 'insurance',
          status: 'completed',
          confidenceScore: 0.94,
          ocrRawText: 'must not be exposed',
          extractedData: {
            companyName: 'Assureur',
            attestationNumber: 'ATT-1',
            unknownSecret: 'hidden',
          },
        },
      ],
    );

    expect(result?.partyA.name).toBe('Conducteur A');
    expect(result).toMatchObject({
      adminReviewStatus: 'rejected',
      adminReviewComment: 'Document illisible',
      adminReviewedByUid: 'admin-1',
    });
    expect(result?.adminReviewedAt?.toISOString()).toBe('2026-10-08T10:00:00.000Z');
    expect(result?.evidence).toEqual([
      expect.objectContaining({ scanId: 'photo-1', contentType: 'image/png' }),
    ]);
    expect(result?.scans[0].fields).toContainEqual({ label: 'Compagnie', value: 'Assureur' });
    expect(result?.damage[0]).toMatchObject({
      detected: true,
      estimate: '120 TND',
      findings: ['dent'],
    });
    expect(JSON.stringify(result)).not.toContain('storageKey');
    expect(JSON.stringify(result)).not.toContain('sha256');
    expect(JSON.stringify(result)).not.toContain('ocrRawText');
    expect(JSON.stringify(result)).not.toContain('unknownSecret');
  });

  it('handles missing optional detail fields without throwing', () => {
    const result = mapConstatDetail('constat-1', { id: 'constat-1', userId: 'owner-1' });
    expect(result).toMatchObject({
      id: 'constat-1',
      evidence: [],
      scans: [],
      damage: [],
      corrections: [],
    });
    expect(result?.partyA.fields).toEqual([]);
  });

  it('rejects a mismatched master identity and malformed evidence metadata', () => {
    expect(mapConstatDetail('expected', { id: 'other', userId: 'owner' })).toBeNull();
    const result = mapConstatDetail('expected', {
      id: 'expected',
      userId: 'owner',
      photoScansSnapshot: [
        {
          id: 'photo',
          userId: 'other',
          evidence: { constatId: 'expected', contentType: 'image/png' },
        },
      ],
    });
    expect(result?.evidence).toEqual([]);
  });
});
