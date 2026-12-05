/**
 * Cloud Function: rejectInsuranceChange
 * Records only the review state and trusted rejection notification.
 */

import {onCall, CallableRequest} from 'firebase-functions/v2/https';
import {FieldValue, getFirestore} from 'firebase-admin/firestore';
import {requireAdminMfa} from '../services/admin.js';
import {
  throwFailedPrecondition,
  throwInvalidArgument,
  throwNotFound,
  throwUnauthenticated,
} from '../utils/errors.js';
import {getCurrentIsoTimestamp, isNonEmptyString} from '../utils/validation.js';
import {
  buildNotificationPayload,
  insuranceChangeNotificationId,
  parseInsuranceChangeInput,
} from '../utils/workflow.js';

export const rejectInsuranceChange = onCall(
  {
    region: 'us-central1',
    cors: true,
  },
  async (request: CallableRequest) => {
    if (!request.auth) throwUnauthenticated('Authentication required');

    const db = getFirestore();
    const adminUid = request.auth.uid;
    await requireAdminMfa(db, adminUid, request.auth.token);

    const parsedInput = parseInsuranceChangeInput(request.data, true);
    if (!parsedInput.ok) throwInvalidArgument(parsedInput.message);
    const {requestId} = parsedInput.value;
    const adminComment = parsedInput.value.adminComment!;

    return db.runTransaction(async (transaction) => {
      const requestRef = db.collection('insurance_change_requests').doc(requestId);
      const requestDoc = await transaction.get(requestRef);
      if (!requestDoc.exists) throwNotFound('Insurance change request not found');

      const requestData = requestDoc.data()!;
      if (requestData.id !== requestId) {
        throwFailedPrecondition('Insurance change request ID mismatch');
      }
      if (requestData.status !== 'pending') {
        throwFailedPrecondition(`Request already ${String(requestData.status)}`);
      }
      if (!isNonEmptyString(requestData.userId)) {
        throwFailedPrecondition('Invalid request: missing userId');
      }
      const userId = requestData.userId;

      // Validate the authoritative recipient before any writes.
      const userRef = db.collection('users').doc(userId);
      const userDoc = await transaction.get(userRef);
      if (!userDoc.exists) throwNotFound('User not found');
      if (userDoc.data()!.uid !== userId) {
        throwFailedPrecondition('User root identity mismatch');
      }

      const timestamp = getCurrentIsoTimestamp();
      transaction.update(requestRef, {
        status: 'rejected',
        reviewedAt: FieldValue.serverTimestamp(),
        reviewedBy: adminUid,
        adminComment,
      });

      const notificationId = insuranceChangeNotificationId(requestId, 'rejected');
      const notificationRef = userRef.collection('notifications').doc(notificationId);
      transaction.create(notificationRef, buildNotificationPayload({
        id: notificationId,
        userId,
        type: 'insurance_change_rejected',
        title: 'Changement d\'assurance rejeté',
        body: `Votre demande de changement de numéro d'assurance a été rejetée. Raison : ${adminComment}`,
        createdAt: timestamp,
      }));

      return {success: true, idempotent: false};
    });
  }
);
