/**
 * Firebase Cloud Functions for AXIORA Smart Constat
 * Part 5: Trusted Backend Implementation
 */

import {initializeApp} from 'firebase-admin/app';

// Initialize Firebase Admin SDK
// No service account JSON - uses Application Default Credentials
initializeApp();

// Export callable functions
export {registerUser} from './callables/registerUser.js';
export {adminDecision} from './callables/adminDecision.js';
export {approveInsuranceChange} from './callables/approveInsuranceChange.js';
export {rejectInsuranceChange} from './callables/rejectInsuranceChange.js';
export {uploadConstatEvidence, readConstatEvidence} from './callables/constatEvidence.js';

// Export triggers
export {onConstatSubmitted} from './triggers/onConstatSubmitted.js';
export {onConstatAccepted} from './triggers/onConstatAccepted.js';
