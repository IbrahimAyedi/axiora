import assert from 'node:assert/strict';
import test from 'node:test';
import { AuthRateLimiter } from '../rate-limit.js';

function attempt(limiter: AuthRateLimiter, peer: string, now: number) {
  const result = limiter.acquire(peer, now); result.release(); return result;
}
test('attempt budget includes successes and reopens exactly at window boundary', () => {
  const limiter = new AuthRateLimiter(2, 1000);
  assert.equal(attempt(limiter, 'peer', 100).allowed, true);
  assert.equal(attempt(limiter, 'peer', 200).allowed, true);
  assert.equal(attempt(limiter, 'peer', 1099).allowed, false);
  assert.equal(attempt(limiter, 'peer', 1099).retryAfterSeconds, 1);
  assert.equal(attempt(limiter, 'peer', 1100).allowed, true);
});
test('global budget resists peer rotation', () => {
  const limiter = new AuthRateLimiter(10, 1000, 2);
  assert.equal(attempt(limiter, 'a', 0).allowed, true);
  assert.equal(attempt(limiter, 'b', 1).allowed, true);
  assert.equal(attempt(limiter, 'c', 2).allowed, false);
  assert.equal(attempt(limiter, 'c', 1000).allowed, true);
});
test('memory is bounded without evicting live peer budgets; expired entries are pruned', () => {
  const limiter = new AuthRateLimiter(10, 1000, 100, 2);
  attempt(limiter, 'a', 0); attempt(limiter, 'b', 0);
  for (let i = 0; i < 1000; i++) assert.equal(attempt(limiter, `peer${i}`, 1).allowed, false);
  assert.equal(attempt(limiter, 'a', 2).allowed, true);
  assert.equal(attempt(limiter, 'new', 1000).allowed, true);
});
test('concurrency reservation release is idempotent and survives window rollover', () => {
  const limiter = new AuthRateLimiter(10, 1000, 30, 256, 1);
  const first = limiter.acquire('a', 0);
  assert.equal(limiter.acquire('b', 1000).allowed, false);
  first.release(); first.release();
  const second = limiter.acquire('b', 1000);
  assert.equal(second.allowed, true);
  assert.equal(limiter.acquire('c', 1000).allowed, false);
  second.release();
});
