/**
 * Error codes and utilities for backend functions
 */

import {HttpsError} from 'firebase-functions/v2/https';

/**
 * Create a standardized HttpsError
 */
export function createError(
  code: 'invalid-argument' | 'failed-precondition' | 'permission-denied' | 'not-found' | 'already-exists' | 'unauthenticated' | 'aborted' | 'internal',
  message: string,
  details?: unknown
): HttpsError {
  return new HttpsError(code, message, details);
}

/**
 * Throw unauthenticated error
 */
export function throwUnauthenticated(message = 'Authentication required'): never {
  throw createError('unauthenticated', message);
}

/**
 * Throw permission denied error
 */
export function throwPermissionDenied(message = 'Permission denied'): never {
  throw createError('permission-denied', message);
}

/**
 * Throw invalid argument error
 */
export function throwInvalidArgument(message: string, details?: unknown): never {
  throw createError('invalid-argument', message, details);
}

/**
 * Throw already exists error
 */
export function throwAlreadyExists(message: string, details?: unknown): never {
  throw createError('already-exists', message, details);
}

/**
 * Throw failed precondition error
 */
export function throwFailedPrecondition(message: string, details?: unknown): never {
  throw createError('failed-precondition', message, details);
}

/**
 * Throw not found error
 */
export function throwNotFound(message: string): never {
  throw createError('not-found', message);
}

/**
 * Throw aborted error
 */
export function throwAborted(message: string): never {
  throw createError('aborted', message);
}
