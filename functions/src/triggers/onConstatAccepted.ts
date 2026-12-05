/**
 * Cloud Function Trigger: onConstatAccepted
 * Creates the trusted Admin queue mirror after Party B acceptance.
 */

import {onDocumentWritten} from 'firebase-functions/v2/firestore';
import {getFirestore} from 'firebase-admin/firestore';
import {getCurrentIsoTimestamp} from '../utils/validation.js';
import {
  acceptedMasterApprover,
  mirrorMatchesAcceptedMaster,
} from '../utils/workflow.js';

export const onConstatAccepted = onDocumentWritten(
  {
    document: 'users/{ownerUid}/constats/{constatId}',
    region: 'us-central1',
    retry: true,
  },
  async (event) => {
    const {ownerUid, constatId} = event.params;
    const before = event.data?.before;
    const after = event.data?.after;

    // Only a real transition is eligible. Direct accepted creation is not a
    // valid participant workflow transition and must never populate the queue.
    if (!before?.exists || !after?.exists) return;
    const beforeData = before.data();
    const afterData = after.data();
    if (!beforeData || !afterData) return;
    if (beforeData.approvalStatus === 'accepted' || afterData.approvalStatus !== 'accepted') return;

    const eventApproverUid = acceptedMasterApprover(afterData, ownerUid, constatId);
    if (!eventApproverUid) {
      console.warn(`onConstatAccepted: invalid accepted transition for ${constatId}`);
      return;
    }

    const db = getFirestore();
    try {
      await db.runTransaction(async (transaction) => {
        const masterRef = db.collection('users').doc(ownerUid).collection('constats').doc(constatId);
        const mirrorRef = db.collection('approved_constats').doc(constatId);

        const masterDoc = await transaction.get(masterRef);
        if (!masterDoc.exists) return;
        const masterData = masterDoc.data()!;
        const approverUid = acceptedMasterApprover(masterData, ownerUid, constatId);
        if (!approverUid) {
          console.warn(`onConstatAccepted: authoritative master is invalid for ${constatId}`);
          return;
        }

        const mirrorDoc = await transaction.get(mirrorRef);
        if (mirrorDoc.exists) {
          if (mirrorMatchesAcceptedMaster(
            mirrorDoc.data()!,
            masterData,
            ownerUid,
            constatId,
            approverUid
          )) {
            console.log(`onConstatAccepted: matching mirror already exists for ${constatId}`);
          } else {
            console.warn(`onConstatAccepted: mirror conflict for ${constatId}`);
          }
          return;
        }

        const timestamp = getCurrentIsoTimestamp();
        transaction.create(mirrorRef, {
          id: constatId,
          userId: ownerUid,
          referenceNumber: masterData.referenceNumber,
          accidentDateTime: masterData.accidentDateTime ?? null,
          accidentLocation: masterData.accidentLocation ?? null,
          accidentDescription: masterData.accidentDescription ?? null,
          status: masterData.status,
          approvalStatus: masterData.approvalStatus,
          approvalRequestedToUid: approverUid,
          approvalRequestedAt: masterData.approvalRequestedAt ?? null,
          approvalRespondedAt: masterData.approvalRespondedAt ?? null,
          partyBConfirmedAt: masterData.partyBConfirmedAt ?? null,
          partyBConfirmedByUid: masterData.partyBConfirmedByUid,
          adminReviewStatus: masterData.adminReviewStatus ?? null,
          adminReviewComment: masterData.adminReviewComment ?? null,
          adminReviewedAt: masterData.adminReviewedAt ?? null,
          adminReviewedByUid: masterData.adminReviewedByUid ?? null,
          driverSnapshot: masterData.driverSnapshot ?? null,
          vehicleSnapshot: masterData.vehicleSnapshot ?? null,
          insuranceSnapshot: masterData.insuranceSnapshot ?? null,
          partyAInsuranceSnapshot: masterData.partyAInsuranceSnapshot ?? null,
          partyBTargetInsuranceSnapshot: masterData.partyBTargetInsuranceSnapshot ?? null,
          partyBDriverSnapshot: masterData.partyBDriverSnapshot ?? null,
          partyBVehicleSnapshot: masterData.partyBVehicleSnapshot ?? null,
          partyBInsuranceSnapshot: masterData.partyBInsuranceSnapshot ?? null,
          photoScanIds: masterData.photoScanIds ?? [],
          supportingDocumentScanIds: masterData.supportingDocumentScanIds ?? [],
          photoScansSnapshot: masterData.photoScansSnapshot ?? null,
          createdAt: masterData.createdAt,
          updatedAt: masterData.updatedAt,
          submittedAt: masterData.submittedAt ?? null,
          ownerUid,
          approverUid,
          sourceMasterPath: `users/${ownerUid}/constats/${constatId}`,
          mirroredAt: timestamp,
          backendSchemaVersion: 1,
        });
      });
    } catch (error) {
      console.error('onConstatAccepted: transaction failed; retry requested');
      throw error;
    }
  }
);
