const {test} = require('node:test');
const assert = require('node:assert/strict');
const {
  requireAdminMfa,
  hasLocalDemoMfaBypass,
  hasTotpAdminSession,
} = require('../../lib/services/admin.js');

function dbWithRole(role) {
  return {
    collection: () => ({doc: () => ({get: async () => ({exists: !!role, data: () => ({role})})})}),
  };
}

// Shape matches the official DecodedIdToken type. This is not a real TOTP login.
const totpToken = {uid: 'admin', firebase: {sign_in_second_factor: 'totp'}};

test('exact-role admin with synthetic TOTP token shape is allowed', async () => {
  await assert.doesNotReject(requireAdminMfa(dbWithRole('admin'), 'admin', totpToken));
});

test('password-only admin and malformed factor evidence are denied', async () => {
  for (const token of [undefined, {uid: 'admin', firebase: {}},
    {uid: 'admin', firebase: {sign_in_second_factor: true}},
    {uid: 'other', firebase: {sign_in_second_factor: 'totp'}}]) {
    await assert.rejects(requireAdminMfa(dbWithRole('admin'), 'admin', token), {code: 'permission-denied'});
  }
});

test('non-admin with TOTP and unauthenticated caller are denied', async () => {
  await assert.rejects(requireAdminMfa(dbWithRole('user'), 'admin', totpToken), {code: 'permission-denied'});
  await assert.rejects(requireAdminMfa(dbWithRole('admin'), undefined, totpToken), {code: 'unauthenticated'});
});

test('client-supplied data cannot substitute for verified token evidence', () => {
  assert.equal(hasTotpAdminSession('admin', {uid: 'admin', firebase: {}}), false);
  assert.equal(hasTotpAdminSession('admin', totpToken), true);
});

test('local MFA bypass requires emulator, explicit opt-in, and demo project together', () => {
  const enabled = {
    FUNCTIONS_EMULATOR: 'true',
    AXIORA_EMULATOR_ADMIN_MFA_BYPASS: 'true',
    GCLOUD_PROJECT: 'demo-axiora-01',
  };
  assert.equal(hasLocalDemoMfaBypass(enabled), true);
  assert.equal(hasLocalDemoMfaBypass({...enabled, FUNCTIONS_EMULATOR: 'false'}), false);
  assert.equal(
    hasLocalDemoMfaBypass({...enabled, AXIORA_EMULATOR_ADMIN_MFA_BYPASS: 'false'}),
    false,
  );
  assert.equal(hasLocalDemoMfaBypass({...enabled, GCLOUD_PROJECT: 'axiora-01'}), false);
});
