/**
 * Unit tests for validation utilities
 */

import {describe, it} from 'node:test';
import assert from 'node:assert/strict';

// Import CommonJS module properly
import validationModule from '../../lib/utils/validation.js';
const {
  normalizeInsuranceNumber,
  isValidInsuranceNumber,
  isNonEmptyString,
  isValidUid,
  getCurrentIsoTimestamp,
  isValidEmail
} = validationModule;

describe('normalizeInsuranceNumber', () => {
  it('should trim and uppercase', () => {
    assert.equal(normalizeInsuranceNumber('  abc123  '), 'ABC123');
  });

  it('should handle already normalized', () => {
    assert.equal(normalizeInsuranceNumber('ABC123'), 'ABC123');
  });

  it('should handle empty string', () => {
    assert.equal(normalizeInsuranceNumber(''), '');
  });

  it('should handle whitespace only', () => {
    assert.equal(normalizeInsuranceNumber('   '), '');
  });

  it('should handle mixed case with spaces', () => {
    assert.equal(normalizeInsuranceNumber(' Abc 123 XYZ '), 'ABC 123 XYZ');
  });
});

describe('isValidInsuranceNumber', () => {
  it('should accept valid number', () => {
    assert.equal(isValidInsuranceNumber('ABC123'), true);
  });

  it('should accept with spaces', () => {
    assert.equal(isValidInsuranceNumber('  ABC123  '), true);
  });

  it('should reject empty', () => {
    assert.equal(isValidInsuranceNumber(''), false);
  });

  it('should reject whitespace only', () => {
    assert.equal(isValidInsuranceNumber('   '), false);
  });

  it('should reject null', () => {
    assert.equal(isValidInsuranceNumber(null), false);
  });

  it('should reject undefined', () => {
    assert.equal(isValidInsuranceNumber(undefined), false);
  });

  it('should reject non-string', () => {
    assert.equal(isValidInsuranceNumber(123), false);
  });

  it('should reject too long (>100)', () => {
    const long = 'A'.repeat(101);
    assert.equal(isValidInsuranceNumber(long), false);
  });

  it('should accept max length (100)', () => {
    const maxLength = 'A'.repeat(100);
    assert.equal(isValidInsuranceNumber(maxLength), true);
  });
});

describe('isNonEmptyString', () => {
  it('should accept valid string', () => {
    assert.equal(isNonEmptyString('test'), true);
  });

  it('should accept string with whitespace', () => {
    assert.equal(isNonEmptyString('  test  '), true);
  });

  it('should reject empty string', () => {
    assert.equal(isNonEmptyString(''), false);
  });

  it('should reject whitespace only', () => {
    assert.equal(isNonEmptyString('   '), false);
  });

  it('should reject null', () => {
    assert.equal(isNonEmptyString(null), false);
  });

  it('should reject undefined', () => {
    assert.equal(isNonEmptyString(undefined), false);
  });

  it('should reject number', () => {
    assert.equal(isNonEmptyString(123), false);
  });
});

describe('isValidUid', () => {
  it('should accept valid UID', () => {
    assert.equal(isValidUid('abc123xyz'), true);
  });

  it('should accept long UID (128)', () => {
    const uid = 'a'.repeat(128);
    assert.equal(isValidUid(uid), true);
  });

  it('should reject too long (>128)', () => {
    const uid = 'a'.repeat(129);
    assert.equal(isValidUid(uid), false);
  });

  it('should reject empty', () => {
    assert.equal(isValidUid(''), false);
  });

  it('should reject non-string', () => {
    assert.equal(isValidUid(123), false);
  });
});

describe('getCurrentIsoTimestamp', () => {
  it('should return ISO 8601 string', () => {
    const timestamp = getCurrentIsoTimestamp();
    assert.ok(typeof timestamp === 'string');
    assert.ok(timestamp.includes('T'));
    assert.ok(timestamp.includes('Z'));
    // Verify it's parseable
    const date = new Date(timestamp);
    assert.ok(!isNaN(date.getTime()));
  });

  it('should be current time', () => {
    const before = Date.now();
    const timestamp = getCurrentIsoTimestamp();
    const after = Date.now();
    const parsed = new Date(timestamp).getTime();
    assert.ok(parsed >= before - 1000); // Allow 1s tolerance
    assert.ok(parsed <= after + 1000);
  });
});

describe('isValidEmail', () => {
  it('should accept valid email', () => {
    assert.equal(isValidEmail('test@example.com'), true);
  });

  it('should accept subdomain', () => {
    assert.equal(isValidEmail('user@mail.example.com'), true);
  });

  it('should reject missing @', () => {
    assert.equal(isValidEmail('testexample.com'), false);
  });

  it('should reject missing domain', () => {
    assert.equal(isValidEmail('test@'), false);
  });

  it('should reject missing local part', () => {
    assert.equal(isValidEmail('@example.com'), false);
  });

  it('should reject spaces', () => {
    assert.equal(isValidEmail('test @example.com'), false);
  });

  it('should reject non-string', () => {
    assert.equal(isValidEmail(123), false);
  });
});
