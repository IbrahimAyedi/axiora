import {getFirestore} from 'firebase-admin/firestore';
import {HttpsError, onCall} from 'firebase-functions/v2/https';
import {hasLocalDemoMfaBypass, hasTotpAdminSession} from '../services/admin.js';
import {FirebaseEvidenceObjectStore, readEvidence, uploadEvidence} from '../services/constatEvidence.js';

const options = {region: 'us-central1', timeoutSeconds: 120, memory: '512MiB' as const};
const store = new FirebaseEvidenceObjectStore();

async function safe<T>(operation: () => Promise<T>): Promise<T> {
  try { return await operation(); } catch (error) {
    if (error instanceof HttpsError) throw error;
    // Never log image bytes, storage credentials, caller payloads or PII.
    throw new HttpsError('unavailable', 'Evidence service temporarily unavailable');
  }
}

export const uploadConstatEvidence = onCall(options, (request) =>
  safe(() => uploadEvidence(getFirestore(), store, request.auth?.uid, request.data)));

export const readConstatEvidence = onCall(options, (request) =>
  safe(() => readEvidence(getFirestore(), store, request.auth?.uid, request.data,
    hasTotpAdminSession(request.auth?.uid, request.auth?.token) || hasLocalDemoMfaBypass())));
