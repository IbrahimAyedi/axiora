import assert from 'node:assert/strict';
import test from 'node:test';
import { insuranceContract } from '../insurance-contract.js';
import { HandoffRateLimit } from '../handoff-rate-limit.js';
import { ConstatError } from '../constats.js';

test('contract normalization keeps zeros and separators and uses trim/Unicode uppercase',()=>{
  assert.deepEqual(insuranceContract('\uFEFF 000aB/ straße-1\u00a0'),{entered:'000aB/ straße-1',normalized:'000AB/ STRASSE-1'});
  assert.notEqual(insuranceContract('AB-12').normalized,insuranceContract('AB12').normalized);
  assert.notEqual(insuranceContract('0012').normalized,insuranceContract('12').normalized);
});
test('invalid contract errors expose no account or contract details',()=>{
  for(const input of [null,undefined,12,'','  ','x'.repeat(101),'\u00df'.repeat(51),'a\0b','a\nb']) {
    assert.throws(()=>insuranceContract(input),e=>e instanceof ConstatError&&e.statusCode===409&&e.message==='Party B could not be securely associated');
  }
});
test('authenticated handoff attempts are bounded per actor and expire without changing Auth',()=>{
  let now=0;const limiter=new HandoffRateLimit(()=>now);
  for(let n=0;n<30;n++)limiter.check('A');
  assert.throws(()=>limiter.check('A'),e=>e instanceof ConstatError&&e.statusCode===429);
  limiter.check('B');now=600_000;limiter.check('A');
});
