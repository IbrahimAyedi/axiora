/**
 * Admin authorization service
 */

import {Firestore} from 'firebase-admin/firestore';
import {DecodedIdToken} from 'firebase-admin/auth';
import {throwPermissionDenied, throwUnauthenticated} from '../utils/errors.js';
import {hasAdminRole} from '../utils/workflow.js';

/**
 * Verify that the user is an admin
 * @param db Firestore instance
 * @param uid User ID to check
 * @returns true if user is admin
 * @throws HttpsError if not authenticated or not admin
 */
export async function requireAdmin(db: Firestore, uid: string | undefined): Promise<void> {
  if (!uid) {
    throwUnauthenticated('Authentication required');
  }

  const userDoc = await db.collection('users').doc(uid).get();

  if (!userDoc.exists) {
    throwPermissionDenied('User not found');
  }

  if (!hasAdminRole(userDoc.data())) {
    throwPermissionDenied('Admin access required');
  }
}

/** Only call with the decoded, verified Firebase Auth token from CallableRequest.auth. */
export function hasTotpAdminSession(uid: string | undefined, token: DecodedIdToken | undefined): boolean {
  return !!uid && token?.uid === uid && token.firebase?.sign_in_second_factor === 'totp';
}

/**
 * Explicit local-demo escape hatch for the Auth emulator, which cannot issue
 * real TOTP sessions. Production and non-demo projects always fail closed.
 */
export function hasLocalDemoMfaBypass(environment: NodeJS.ProcessEnv = process.env): boolean {
  return environment.FUNCTIONS_EMULATOR === 'true'
    && environment.AXIORA_EMULATOR_ADMIN_MFA_BYPASS === 'true'
    && environment.GCLOUD_PROJECT?.startsWith('demo-') === true;
}

export async function requireAdminMfa(
  db: Firestore,
  uid: string | undefined,
  token: DecodedIdToken | undefined,
): Promise<void> {
  await requireAdmin(db, uid);
  if (!hasTotpAdminSession(uid, token) && !hasLocalDemoMfaBypass()) {
    throwPermissionDenied('Administrator TOTP sign-in required');
  }
}

/**
 * Check if user is admin (without throwing)
 */
export async function isAdmin(db: Firestore, uid: string | undefined): Promise<boolean> {
  if (!uid) return false;

  try {
    const userDoc = await db.collection('users').doc(uid).get();
    if (!userDoc.exists) return false;

    return hasAdminRole(userDoc.data());
  } catch {
    return false;
  }
}
