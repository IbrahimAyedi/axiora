/**
 * Cloud Function: adminDecision
 * Atomically records an Admin decision on the trusted mirror and master.
 */

import {onCall, CallableRequest} from 'firebase-functions/v2/https';
import {getFirestore} from 'firebase-admin/firestore';
import {requireAdminMfa} from '../services/admin.js';
import {
  throwAborted,
  throwFailedPrecondition,
  throwInvalidArgument,
  throwNotFound,
  throwUnauthenticated,
} from '../utils/errors.js';
import {getCurrentIsoTimestamp, isNonEmptyString} from '../utils/validation.js';
import {
  acceptedMasterApprover,
  adminDecisionNotificationId,
  buildNotificationPayload,
  classifyAdminDecisionState,
  mirrorMatchesAcceptedMaster,
  parseAdminDecisionInput,
} from '../utils/workflow.js';

export const adminDecision = onCall(
  {
    region: 'us-central1',
    cors: true,
  },
  async (request: CallableRequest) => {
    if (!request.auth) throwUnauthenticated('Authentication required');

    const db = getFirestore();
    const adminUid = request.auth.uid;
    await requireAdminMfa(db, adminUid, request.auth.token);

    const parsedInput = parseAdminDecisionInput(request.data);
    if (!parsedInput.ok) throwInvalidArgument(parsedInput.message);
    const {constatId, decision, comment} = parsedInput.value;

    return db.runTransaction(async (transaction) => {
      const mirrorRef = db.collection('approved_constats').doc(constatId);
      const mirrorDoc = await transaction.get(mirrorRef);
      if (!mirrorDoc.exists) throwNotFound('Constat not found in approved queue');

      const mirrorData = mirrorDoc.data()!;
      const ownerUid = mirrorData.ownerUid;
      if (!isNonEmptyString(ownerUid)) {
        throwFailedPrecondition('Invalid mirror: missing ownerUid');
      }

      const masterRef = db.collection('users').doc(ownerUid).collection('constats').doc(constatId);
      const masterDoc = await transaction.get(masterRef);
      if (!masterDoc.exists) throwNotFound('Constat master not found');

      const masterData = masterDoc.data()!;
      const approverUid = acceptedMasterApprover(masterData, ownerUid, constatId);
      if (!approverUid) {
        throwFailedPrecondition('Master is not a valid Party B accepted constat');
      }
      if (!mirrorMatchesAcceptedMaster(mirrorData, masterData, ownerUid, constatId, approverUid)) {
        throwFailedPrecondition('Approved mirror does not match the master constat');
      }

      const decisionState = classifyAdminDecisionState(masterData, mirrorData, decision);
      if (decisionState === 'idempotent') {
        return {success: true, idempotent: true, existingDecision: decision};
      }
      if (decisionState === 'conflict') {
        throwAborted('Constat already has a conflicting Admin decision');
      }
      if (decisionState === 'inconsistent') {
        throwFailedPrecondition('Master and approved mirror decision state is inconsistent');
      }

      const timestamp = getCurrentIsoTimestamp();
      const decisionUpdate = {
        adminReviewStatus: decision,
        adminReviewComment: comment ?? null,
        adminReviewedAt: timestamp,
        adminReviewedByUid: adminUid,
      };

      transaction.update(masterRef, {...decisionUpdate, updatedAt: timestamp});
      transaction.update(mirrorRef, decisionUpdate);

      const notificationType = decision === 'approved' ? 'admin_approval' : 'admin_rejection';
      const notificationId = adminDecisionNotificationId(constatId, decision);
      const ownerBody = decision === 'approved'
        ? 'Votre constat a été approuvé par l\'administration.'
        : `Votre constat a été rejeté par l'administration. ${comment}`;
      const partyBBody = decision === 'approved'
        ? 'Le constat a été approuvé par l\'administration.'
        : `Le constat a été rejeté par l'administration. ${comment}`;

      const ownerNotificationRef = masterRef.parent.parent!
        .collection('notifications')
        .doc(notificationId);
      transaction.create(ownerNotificationRef, buildNotificationPayload({
        id: notificationId,
        userId: ownerUid,
        type: notificationType,
        title: decision === 'approved'
          ? 'Constat approuvé par l\'admin'
          : 'Constat rejeté par l\'admin',
        body: ownerBody,
        constatId,
        ownerUid,
        createdAt: timestamp,
      }));

      if (approverUid !== ownerUid) {
        const partyBNotificationRef = db.collection('users')
          .doc(approverUid)
          .collection('notifications')
          .doc(notificationId);
        transaction.create(partyBNotificationRef, buildNotificationPayload({
          id: notificationId,
          userId: approverUid,
          type: notificationType,
          title: decision === 'approved' ? 'Constat approuvé' : 'Constat rejeté',
          body: partyBBody,
          constatId,
          ownerUid,
          createdAt: timestamp,
        }));
      }

      return {success: true, idempotent: false, decision};
    });
  }
);
