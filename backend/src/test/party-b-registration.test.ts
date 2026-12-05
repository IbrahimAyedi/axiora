import assert from 'node:assert/strict';
import { test } from 'node:test';
import { registrationKey } from '../party-b-verification.js';

test('ordinary Tunisian plates match across direction, markers and digit scripts', () => {
  const key = registrationKey('183 TU 6742');
  assert.equal(key, 'tn:183:6742');
  for (const representation of ['6742 TU 183', '183 تونس 6742', '\u200f٦٧٤٢ تونس ۱۸۳\u200e', '183-TU-6742']) {
    assert.equal(registrationKey(representation), key);
  }
});

test('registration matching never sorts ambiguous groups or drops significant characters', () => {
  for (const [left, right] of [
    ['183 TU 427', '427 TU 183'], ['183 TU 6742', '183 TU 6724'], ['183 TU 6742', '138 TU 6742'],
    ['183 TU 6742', '183 RS 6742'], ['1234 TU 5678', '5678 TU 1234'],
    ['083 TU 6742', '83 TU 6742'], ['183 TU 0000', '0000 TU 183'],
    ['183 TU 6742', 'tn:183:6742'],
  ]) {
    assert.notEqual(registrationKey(left), registrationKey(right));
  }
  assert.equal(registrationKey('TEST-120'), registrationKey(' test 120 '));
  assert.equal(registrationKey(' - '), '');
});
