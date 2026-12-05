/**
 * Validation utilities for backend functions
 */

/**
 * Normalize insurance number: trim and uppercase
 */
export function normalizeInsuranceNumber(insuranceNumber: string): string {
  return insuranceNumber.trim().toUpperCase();
}

/**
 * Validate insurance number format
 */
export function isValidInsuranceNumber(insuranceNumber: unknown): insuranceNumber is string {
  if (!insuranceNumber || typeof insuranceNumber !== 'string') {
    return false;
  }
  const normalized = normalizeInsuranceNumber(insuranceNumber);
  return normalized.length > 0 && normalized.length <= 100;
}

/**
 * Validate required string field
 */
export function isNonEmptyString(value: unknown): value is string {
  return typeof value === 'string' && value.trim().length > 0;
}

/**
 * Validate UID format
 */
export function isValidUid(uid: unknown): uid is string {
  return typeof uid === 'string' && uid.length > 0 && uid.length <= 128;
}

/**
 * Get current ISO timestamp string (compatible with Dart)
 */
export function getCurrentIsoTimestamp(): string {
  return new Date().toISOString();
}

/**
 * Validate email format (basic)
 */
export function isValidEmail(email: unknown): email is string {
  if (typeof email !== 'string') return false;
  const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
  return emailRegex.test(email);
}
