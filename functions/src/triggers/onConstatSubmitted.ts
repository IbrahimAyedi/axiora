/**
 * Cloud Function Trigger: onConstatSubmitted
 * Trusted Party B handoff after constat submission.
 */

import {onDocumentWritten} from 'firebase-functions/v2/firestore';
import {getFirestore} from 'firebase-admin/firestore';
import {getCurrentIsoTimestamp} from '../utils/validation.js';
import {hasDurablePhotos} from '../services/constatEvidence.js';
import {
  buildNotificationPayload,
  evaluateHandoffEligibility,
  evaluateHandoffTarget,
  handoffNotificationId,
} from '../utils/workflow.js';

export const onConstatSubmitted = onDocumentWritten(
  {
    document: 'users/{ownerUid}/constats/{constatId}',
    region: 'us-central1',
    retry: true,
  },
  async (event) => {
    const {ownerUid, constatId} = event.params;
    const after = event.data?.after;

    // Deletions are not submissions. Both direct submitted creates and
    // draft -> submitted updates are accepted by the eligibility contract.
    if (!after?.exists) return;
    const eventData = after.data();
    if (!eventData) return;

    const eventEligibility = evaluateHandoffEligibility(eventData, ownerUid, constatId);
    if (!eventEligibility.eligible) return;

    const db = getFirestore();
    try {
      await db.runTransaction(async (transaction) => {
        const masterRef = db.collection('users').doc(ownerUid).collection('constats').doc(constatId);
        const masterDoc = await transaction.get(masterRef);
        if (!masterDoc.exists) return;

        // Re-derive every decision from the transaction's authoritative read;
        // never use a stale target value from the triggering event snapshot.
        const masterData = masterDoc.data()!;
        const eligibility = evaluateHandoffEligibility(masterData, ownerUid, constatId);
        if (!eligibility.eligible || !hasDurablePhotos(masterData, ownerUid, constatId)) return;

        const normalizedInsuranceNumber = eligibility.normalizedInsuranceNumber;
        const mappingRef = db.collection('insurance_users').doc(normalizedInsuranceNumber);
        const mappingDoc = await transaction.get(mappingRef);
        const target = evaluateHandoffTarget(mappingDoc.data(), ownerUid);
        if (!target.assignable) {
          console.log(`onConstatSubmitted: ${target.reason}`);
          return;
        }

        const targetUid = target.targetUid;
        const targetUserRef = db.collection('users').doc(targetUid);
        const targetUserDoc = await transaction.get(targetUserRef);
        if (!targetUserDoc.exists) {
          console.warn(`onConstatSubmitted: target user not found: ${targetUid}`);
          return;
        }

        const notificationId = handoffNotificationId(constatId);
        const notificationRef = targetUserRef.collection('notifications').doc(notificationId);
        const existingNotification = await transaction.get(notificationRef);
        if (existingNotification.exists) {
          const existingData = existingNotification.data()!;
          const matchingReplay =
            existingData.id === notificationId &&
            existingData.userId === targetUid &&
            existingData.type === 'constat_request' &&
            existingData.constatId === constatId &&
            existingData.ownerUid === ownerUid;
          if (!matchingReplay) {
            console.warn(`onConstatSubmitted: notification ID conflict for ${notificationId}`);
            return;
          }
        }

        // All reads are complete before the first write. This ordering is
        // required by Firestore transactions.
        const timestamp = getCurrentIsoTimestamp();
        transaction.update(masterRef, {
          approvalStatus: 'pending',
          approvalRequestedToUid: targetUid,
          approvalRequestedToInsuranceNumber: normalizedInsuranceNumber,
          approvalRequestedAt: timestamp,
          updatedAt: timestamp,
        });

        if (!existingNotification.exists) {
          transaction.create(notificationRef, buildNotificationPayload({
            id: notificationId,
            userId: targetUid,
            type: 'constat_request',
            title: 'Nouvelle demande de constat',
            body: 'Vous avez reçu une nouvelle demande de constat à réviser.',
            constatId,
            ownerUid,
            createdAt: timestamp,
          }));
        }
      });
    } catch (error) {
      // The source submission is already committed and is never rolled back.
      // The transaction guarantees there is no partial assignment/notification.
      console.error('onConstatSubmitted: transaction failed; retry requested');
      throw error;
    }
  }
);
