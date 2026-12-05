/**
 * Cloud Function: approveInsuranceChange
 * Atomically applies a reviewed insurance-number change.
 */

import {onCall, CallableRequest} from 'firebase-functions/v2/https';
import {FieldValue, getFirestore} from 'firebase-admin/firestore';
import {requireAdminMfa} from '../services/admin.js';
import {
  throwAlreadyExists,
  throwFailedPrecondition,
  throwInvalidArgument,
  throwNotFound,
  throwUnauthenticated,
} from '../utils/errors.js';
import {getCurrentIsoTimestamp, isNonEmptyString} from '../utils/validation.js';
import {
  buildNotificationPayload,
  evaluateInsuranceOwnership,
  insuranceChangeNotificationId,
  parseInsuranceChangeInput,
  parsePendingInsuranceChange,
} from '../utils/workflow.js';

export const approveInsuranceChange = onCall(
  {
    region: 'us-central1',
    cors: true,
  },
  async (request: CallableRequest) => {
    if (!request.auth) throwUnauthenticated('Authentication required');

    const db = getFirestore();
    const adminUid = request.auth.uid;
    await requireAdminMfa(db, adminUid, request.auth.token);

    const parsedInput = parseInsuranceChangeInput(request.data, false);
    if (!parsedInput.ok) throwInvalidArgument(parsedInput.message);
    const {requestId, adminComment} = parsedInput.value;

    return db.runTransaction(async (transaction) => {
      const requestRef = db.collection('insurance_change_requests').doc(requestId);
      const requestDoc = await transaction.get(requestRef);
      if (!requestDoc.exists) throwNotFound('Insurance change request not found');

      const requestData = requestDoc.data()!;
      const parsedRequest = parsePendingInsuranceChange(requestData, requestId);
      if (!parsedRequest.ok) {
        throwFailedPrecondition(`Invalid insurance change request: ${parsedRequest.reason}`);
      }
      const {userId, oldInsuranceNumber, newInsuranceNumber} = parsedRequest.value;

      const userRef = db.collection('users').doc(userId);
      const profileRef = userRef.collection('profile').doc('insurance');
      const oldMappingRef = db.collection('insurance_users').doc(oldInsuranceNumber);
      const newMappingRef = db.collection('insurance_users').doc(newInsuranceNumber);

      // Complete the transaction read phase before queuing any writes.
      const userDoc = await transaction.get(userRef);
      if (!userDoc.exists) throwNotFound('User not found');
      const profileDoc = await transaction.get(profileRef);
      const oldMappingDoc = await transaction.get(oldMappingRef);
      const newMappingDoc = await transaction.get(newMappingRef);

      const userData = userDoc.data()!;
      if (userData.uid !== userId) {
        throwFailedPrecondition('User root identity mismatch');
      }

      const ownership = evaluateInsuranceOwnership(
        userData,
        profileDoc.data(),
        oldMappingDoc.data(),
        newMappingDoc.data(),
        userId,
        oldInsuranceNumber
      );
      if (ownership === 'new-mapping-conflict') {
        throwAlreadyExists('New insurance number already registered to another user');
      }
      if (ownership !== 'valid') {
        throwFailedPrecondition(`Insurance ownership validation failed: ${ownership}`);
      }

      const timestamp = getCurrentIsoTimestamp();
      const fullName = isNonEmptyString(userData.fullName)
        ? userData.fullName.trim()
        : [userData.firstName, userData.lastName]
          .filter(isNonEmptyString)
          .map((value) => value.trim())
          .join(' ');

      transaction.update(requestRef, {
        status: 'approved',
        reviewedAt: FieldValue.serverTimestamp(),
        reviewedBy: adminUid,
        adminComment: adminComment ?? null,
      });
      transaction.update(userRef, {insuranceNumber: newInsuranceNumber});

      const profileUpdate: Record<string, unknown> = {
        insuranceNumber: newInsuranceNumber,
        contractNumber: newInsuranceNumber,
        updatedAt: timestamp,
      };
      if (!profileDoc.exists) {
        profileUpdate.id = `insurance_${userId}`;
        profileUpdate.userId = userId;
        profileUpdate.isPrimary = true;
        profileUpdate.createdAt = timestamp;
      }
      transaction.set(profileRef, profileUpdate, {merge: true});

      transaction.set(newMappingRef, {
        uid: userId,
        fullName: fullName || null,
        email: isNonEmptyString(userData.email) ? userData.email : null,
        phone: isNonEmptyString(userData.phone) ? userData.phone : null,
        status: 'active',
        createdAt: newMappingDoc.exists
          ? (newMappingDoc.data()!.createdAt ?? timestamp)
          : timestamp,
        updatedAt: timestamp,
      });

      if (oldMappingDoc.exists) {
        transaction.update(oldMappingRef, {
          status: 'changed',
          replacedBy: newInsuranceNumber,
          changedByRequestId: requestId,
          changedAt: timestamp,
          updatedAt: timestamp,
        });
      }

      const notificationId = insuranceChangeNotificationId(requestId, 'approved');
      const notificationRef = userRef.collection('notifications').doc(notificationId);
      transaction.create(notificationRef, buildNotificationPayload({
        id: notificationId,
        userId,
        type: 'insurance_change_approved',
        title: 'Changement d\'assurance approuvé',
        body: 'Votre demande de changement de numéro d\'assurance a été approuvée.',
        createdAt: timestamp,
      }));

      return {success: true, idempotent: false};
    });
  }
);
