/** Unit tests for the pure security/workflow contracts used by Part 5. */

import {describe, it} from 'node:test';
import assert from 'node:assert/strict';
import workflowModule from '../../lib/utils/workflow.js';

const {
  acceptedMasterApprover,
  adminDecisionNotificationId,
  buildNotificationPayload,
  classifyAdminDecisionState,
  classifyRegistrationState,
  evaluateHandoffEligibility,
  evaluateHandoffTarget,
  evaluateInsuranceOwnership,
  handoffNotificationId,
  hasAdminRole,
  insuranceChangeNotificationId,
  mirrorMatchesAcceptedMaster,
  parseAdminDecisionInput,
  parseInsuranceChangeInput,
  parsePendingInsuranceChange,
  parseRegistrationInput,
} = workflowModule;

describe('registration contract', () => {
  it('normalizes and trims trusted registration fields', () => {
    assert.deepEqual(parseRegistrationInput({
      firstName: '  Ada ', lastName: ' Lovelace  ', phone: ' 123 ', insuranceNumber: ' tn-9 ',
      uid: 'forged', role: 'admin',
    }), {
      ok: true,
      value: {firstName: 'Ada', lastName: 'Lovelace', phone: '123', insuranceNumber: 'TN-9'},
    });
  });

  for (const [name, data] of [
    ['first name', {firstName: '', lastName: 'B', phone: '1', insuranceNumber: 'I'}],
    ['last name', {firstName: 'A', lastName: ' ', phone: '1', insuranceNumber: 'I'}],
    ['phone', {firstName: 'A', lastName: 'B', phone: null, insuranceNumber: 'I'}],
    ['insurance number', {firstName: 'A', lastName: 'B', phone: '1', insuranceNumber: ' '}],
  ]) {
    it(`rejects missing ${name}`, () => assert.equal(parseRegistrationInput(data).ok, false));
  }

  it('classifies an absent user and mapping as a new registration', () => {
    assert.equal(classifyRegistrationState(undefined, undefined, 'u1', 'INS-1'), 'create');
  });

  it('classifies a consistent same-user replay as idempotent', () => {
    assert.equal(classifyRegistrationState(
      {insuranceNumber: ' ins-1 '}, {uid: 'u1'}, 'u1', 'INS-1'
    ), 'idempotent');
  });

  it('detects mapping ownership conflict', () => {
    assert.equal(classifyRegistrationState(
      {insuranceNumber: 'INS-1'}, {uid: 'u2'}, 'u1', 'INS-1'
    ), 'mapping-conflict');
    assert.equal(classifyRegistrationState(
      undefined, {uid: 'u2'}, 'u1', 'INS-1'
    ), 'mapping-conflict');
  });

  for (const [name, user, mapping] of [
    ['user-only partial state', {insuranceNumber: 'INS-1'}, undefined],
    ['mapping-only partial state', undefined, {uid: 'u1'}],
    ['same-user mismatched root', {insuranceNumber: 'OTHER'}, {uid: 'u1'}],
    ['mapping without uid', {insuranceNumber: 'INS-1'}, {}],
  ]) {
    it(`detects ${name}`, () => {
      assert.equal(classifyRegistrationState(user, mapping, 'u1', 'INS-1'), 'inconsistent');
    });
  }
});

describe('Admin authorization contract', () => {
  it('accepts exactly the admin role', () => assert.equal(hasAdminRole({role: 'admin'}), true));
  it('rejects a normal user role', () => assert.equal(hasAdminRole({role: 'user'}), false));
  it('rejects superAdmin and missing documents', () => {
    assert.equal(hasAdminRole({role: 'superAdmin'}), false);
    assert.equal(hasAdminRole(undefined), false);
  });
});

describe('Party B handoff contract', () => {
  const master = {
    id: 'c1', userId: 'owner', status: 'submitted', approvalStatus: 'none',
    partyBTargetInsuranceSnapshot: {insuranceNumber: ' target-7 '},
  };

  it('accepts a valid submitted master and normalizes only the Party B target', () => {
    assert.deepEqual(evaluateHandoffEligibility(master, 'owner', 'c1'), {
      eligible: true, normalizedInsuranceNumber: 'TARGET-7',
    });
  });

  for (const [name, patch] of [
    ['invalid id', {id: 'wrong'}],
    ['invalid userId', {userId: 'wrong'}],
    ['non-submitted state', {status: 'draft'}],
    ['already pending state', {approvalStatus: 'pending'}],
    ['forged assigned UID', {approvalRequestedToUid: 'attacker'}],
    ['missing Party B snapshot', {partyBTargetInsuranceSnapshot: undefined, insuranceSnapshot: {insuranceNumber: 'WRONG'}}],
  ]) {
    it(`rejects ${name}`, () => {
      assert.equal(evaluateHandoffEligibility({...master, ...patch}, 'owner', 'c1').eligible, false);
    });
  }

  it('resolves a valid active mapping', () => {
    assert.deepEqual(evaluateHandoffTarget({uid: 'partyB', status: 'active'}, 'owner'), {
      assignable: true, targetUid: 'partyB',
    });
  });

  for (const [name, mapping] of [
    ['missing mapping', undefined],
    ['invalid mapping', {}],
    ['self assignment', {uid: 'owner'}],
    ['inactive mapping', {uid: 'partyB', status: 'changed'}],
  ]) {
    it(`blocks ${name}`, () => {
      assert.equal(evaluateHandoffTarget(mapping, 'owner').assignable, false);
    });
  }
});

describe('accepted mirror contract', () => {
  const master = {
    id: 'c1', userId: 'owner', referenceNumber: 'R-1', status: 'submitted',
    approvalStatus: 'accepted', approvalRequestedToUid: 'partyB',
    partyBConfirmedByUid: 'partyB',
  };
  const mirror = {
    ...master, ownerUid: 'owner', approverUid: 'partyB',
    sourceMasterPath: 'users/owner/constats/c1',
  };

  it('derives the confirmed Party B actor from a valid master', () => {
    assert.equal(acceptedMasterApprover(master, 'owner', 'c1'), 'partyB');
  });

  it('rejects a wrong Party B confirmation actor', () => {
    assert.equal(acceptedMasterApprover({...master, partyBConfirmedByUid: 'attacker'}, 'owner', 'c1'), null);
  });

  it('rejects invalid master identity', () => {
    assert.equal(acceptedMasterApprover({...master, userId: 'other'}, 'owner', 'c1'), null);
  });

  it('accepts a matching trusted mirror', () => {
    assert.equal(mirrorMatchesAcceptedMaster(mirror, master, 'owner', 'c1', 'partyB'), true);
  });

  it('detects mirror ownership, actor, path, and reference conflicts', () => {
    for (const patch of [
      {ownerUid: 'other'}, {approverUid: 'other'}, {partyBConfirmedByUid: 'other'},
      {sourceMasterPath: 'users/other/constats/c1'}, {referenceNumber: 'OTHER'},
    ]) {
      assert.equal(mirrorMatchesAcceptedMaster({...mirror, ...patch}, master, 'owner', 'c1', 'partyB'), false);
    }
  });
});

describe('Admin decision contract', () => {
  it('parses approval and trims optional comment', () => {
    assert.deepEqual(parseAdminDecisionInput({constatId: ' c1 ', decision: 'approved', comment: ' ok '}), {
      ok: true, value: {constatId: 'c1', decision: 'approved', comment: 'ok'},
    });
  });

  it('requires a rejection reason', () => {
    assert.equal(parseAdminDecisionInput({constatId: 'c1', decision: 'rejected', comment: ' '}).ok, false);
  });

  it('rejects invalid decisions and IDs', () => {
    assert.equal(parseAdminDecisionInput({constatId: '', decision: 'approved'}).ok, false);
    assert.equal(parseAdminDecisionInput({constatId: 'c1', decision: 'pending'}).ok, false);
  });

  it('classifies new and same-decision replay states', () => {
    assert.equal(classifyAdminDecisionState({}, {}, 'approved'), 'new');
    assert.equal(classifyAdminDecisionState(
      {adminReviewStatus: 'approved'}, {adminReviewStatus: 'approved'}, 'approved'
    ), 'idempotent');
  });

  it('classifies conflicting and inconsistent states', () => {
    assert.equal(classifyAdminDecisionState(
      {adminReviewStatus: 'approved'}, {adminReviewStatus: 'approved'}, 'rejected'
    ), 'conflict');
    assert.equal(classifyAdminDecisionState(
      {adminReviewStatus: 'approved'}, {}, 'approved'
    ), 'inconsistent');
    assert.equal(classifyAdminDecisionState(
      {adminReviewStatus: 'mystery'}, {}, 'approved'
    ), 'inconsistent');
  });
});

describe('insurance-change contract', () => {
  it('parses minimal approval input and ignores forged workflow fields', () => {
    assert.deepEqual(parseInsuranceChangeInput({
      requestId: ' r1 ', userId: 'forged', status: 'approved',
    }, false), {ok: true, value: {requestId: 'r1', adminComment: undefined}});
  });

  it('requires a rejection comment', () => {
    assert.equal(parseInsuranceChangeInput({requestId: 'r1'}, true).ok, false);
  });

  const request = {
    id: 'r1', status: 'pending', userId: 'u1',
    oldInsuranceNumber: ' old-1 ', requestedInsuranceNumber: ' new-1 ',
  };

  it('normalizes an authoritative pending request', () => {
    assert.deepEqual(parsePendingInsuranceChange(request, 'r1'), {
      ok: true,
      value: {userId: 'u1', oldInsuranceNumber: 'OLD-1', newInsuranceNumber: 'NEW-1'},
    });
  });

  for (const [name, patch] of [
    ['document ID mismatch', {id: 'wrong'}],
    ['reviewed request', {status: 'approved'}],
    ['missing user', {userId: ''}],
    ['invalid new number', {requestedInsuranceNumber: ''}],
    ['unchanged number', {requestedInsuranceNumber: 'OLD-1'}],
  ]) {
    it(`rejects ${name}`, () => {
      assert.equal(parsePendingInsuranceChange({...request, ...patch}, 'r1').ok, false);
    });
  }

  const user = {insuranceNumber: 'OLD-1'};
  const profile = {insuranceNumber: 'OLD-1', contractNumber: 'OLD-1'};
  it('accepts owned old mapping and absent new mapping', () => {
    assert.equal(evaluateInsuranceOwnership(
      user, profile, {uid: 'u1'}, undefined, 'u1', 'OLD-1'
    ), 'valid');
  });

  it('accepts an absent historical old mapping and same-user new mapping', () => {
    assert.equal(evaluateInsuranceOwnership(
      user, profile, undefined, {uid: 'u1'}, 'u1', 'OLD-1'
    ), 'valid');
  });

  it('detects root, profile, old-map, and new-map ownership failures', () => {
    assert.equal(evaluateInsuranceOwnership(
      {insuranceNumber: 'OTHER'}, profile, {uid: 'u1'}, undefined, 'u1', 'OLD-1'
    ), 'user-root-mismatch');
    assert.equal(evaluateInsuranceOwnership(
      user, {contractNumber: 'OTHER'}, {uid: 'u1'}, undefined, 'u1', 'OLD-1'
    ), 'profile-mismatch');
    assert.equal(evaluateInsuranceOwnership(
      user, profile, {uid: 'u2'}, undefined, 'u1', 'OLD-1'
    ), 'old-mapping-mismatch');
    assert.equal(evaluateInsuranceOwnership(
      user, profile, {uid: 'u1'}, {uid: 'u2'}, 'u1', 'OLD-1'
    ), 'new-mapping-conflict');
  });
});

describe('deterministic notification wire contract', () => {
  it('creates stable IDs for every trusted notification family', () => {
    assert.equal(handoffNotificationId('c1'), 'notif_c1');
    assert.equal(adminDecisionNotificationId('c1', 'approved'), 'notif_admin_approved_c1');
    assert.equal(insuranceChangeNotificationId('r1', 'rejected'), 'notif_insurance_rejected_r1');
  });

  it('uses the AppNotification ISO-string wire schema', () => {
    const createdAt = '2026-08-24T10:00:00.000Z';
    assert.deepEqual(buildNotificationPayload({
      id: 'n1', userId: 'u1', type: 'constat_request', title: 'Title', body: 'Body',
      constatId: 'c1', ownerUid: 'owner', createdAt,
    }), {
      id: 'n1', userId: 'u1', type: 'constat_request', title: 'Title', body: 'Body',
      constatId: 'c1', ownerUid: 'owner', read: false, createdAt,
    });
    assert.equal(new Date(createdAt).toISOString(), createdAt);
  });
});
