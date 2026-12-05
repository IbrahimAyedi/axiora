/**
 * Cloud Function: registerUser
 * Trusted backend registration with insurance number mapping
 */

import {onCall, HttpsError, CallableRequest} from 'firebase-functions/v2/https';
import {getFirestore} from 'firebase-admin/firestore';
import {getAuth} from 'firebase-admin/auth';
import {getCurrentIsoTimestamp} from '../utils/validation.js';
import {
  throwUnauthenticated,
  throwInvalidArgument,
  throwAlreadyExists,
  throwFailedPrecondition,
} from '../utils/errors.js';
import {
  classifyRegistrationState,
  parseRegistrationInput,
} from '../utils/workflow.js';

export const registerUser = onCall(
  {
    region: 'us-central1',
    cors: true,
  },
  async (request: CallableRequest) => {
    const {auth, data} = request;

    // Require authentication
    if (!auth) {
      throwUnauthenticated('Authentication required');
    }

    const authUid = auth.uid;

    const parsedInput = parseRegistrationInput(data);
    if (!parsedInput.ok) throwInvalidArgument(parsedInput.message);
    const {
      firstName,
      lastName,
      phone,
      insuranceNumber: normalizedInsuranceNumber,
    } = parsedInput.value;

    // Get authoritative email from Firebase Auth
    let userEmail: string | undefined;
    try {
      const authUser = await getAuth().getUser(authUid);
      userEmail = authUser.email;
    } catch (error) {
      console.error('Failed to get user auth data:', error);
      throwFailedPrecondition('Unable to verify user authentication');
    }

    const db = getFirestore();
    const timestamp = getCurrentIsoTimestamp();
    const fullName = `${firstName.trim()} ${lastName.trim()}`;

    try {
      // Run transaction to ensure atomicity
      const result = await db.runTransaction(async (transaction) => {
        // Read phase: check existing documents
        const userDocRef = db.collection('users').doc(authUid);
        const mappingDocRef = db.collection('insurance_users').doc(normalizedInsuranceNumber);

        const userDoc = await transaction.get(userDocRef);
        const mappingDoc = await transaction.get(mappingDocRef);

        const state = classifyRegistrationState(
          userDoc.data(),
          mappingDoc.data(),
          authUid,
          normalizedInsuranceNumber
        );

        if (state === 'mapping-conflict') {
          throwAlreadyExists('Insurance number already registered to another user', {
            code: 'insurance_number_taken',
          });
        }
        if (state === 'inconsistent') {
          throwFailedPrecondition('User registration state is inconsistent', {
            code: 'inconsistent_registration_state',
          });
        }
        if (state === 'idempotent') {
          return {success: true, idempotent: true};
        }

        // Write phase: create both documents
        const userDocData: Record<string, unknown> = {
          uid: authUid,
          firstName,
          lastName,
          fullName,
          phone,
          insuranceNumber: normalizedInsuranceNumber,
          createdAt: timestamp,
        };

        if (userEmail) {
          userDocData.email = userEmail;
        }

        transaction.create(userDocRef, userDocData);

        // Create insurance mapping
        transaction.create(mappingDocRef, {
          uid: authUid,
          fullName,
          email: userEmail || null,
          phone,
          status: 'active',
          createdAt: timestamp,
          updatedAt: timestamp,
        });

        return {success: true, idempotent: false};
      });

      return result;
    } catch (error) {
      // Re-throw HttpsErrors as-is
      if (error instanceof HttpsError) {
        throw error;
      }

      // Log and wrap unexpected errors
      console.error('Registration transaction failed:', error);
      // Keep implementation details in server logs. Callable clients receive
      // only the stable public error contract.
      throw new HttpsError('internal', 'Registration failed');
    }
  }
);
