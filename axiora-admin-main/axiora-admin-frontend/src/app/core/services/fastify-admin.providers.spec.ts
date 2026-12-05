import { describe, expect, it, vi, afterEach } from 'vitest';
import { FastifyAdminSession, adminMaster, adminInsurance, fastifyInsuranceReviewer } from './fastify-admin.providers';
import { mapConstatDetail } from '../models/constat-detail.model';

afterEach(() => vi.unstubAllGlobals());
describe('Fastify insurance review', () => {
  it('maps SQL identities into the existing queue without using email as identity', () => {
    const view = adminInsurance({ id: 'request', user_uid: 'owner', user_email_snapshot: 'demo@example.invalid',
      user_full_name_snapshot: 'Demo', old_normalized_number: 'OLD1', requested_normalized_number: 'NEW2', status: 'pending' });
    expect(view).toMatchObject({ id: 'request', userId: 'owner', userEmail: 'demo@example.invalid',
      userFullName: 'Demo', oldInsuranceNumber: 'OLD1', requestedInsuranceNumber: 'NEW2', status: 'pending' });
  });
  it('posts an authenticated review contract and accepts matching replay receipts', async () => {
    const request = vi.fn().mockResolvedValue({ success: true, decision: 'approved', idempotent: true });
    const reviewer = fastifyInsuranceReviewer({ request });
    await expect(reviewer.approve({ requestId: 'request' })).resolves.toMatchObject({ idempotent: true });
    expect(request).toHaveBeenCalledWith('/admin/insurance/request/decision', 'POST',
      expect.objectContaining({ decision: 'approved', idempotencyKey: expect.stringMatching(/^[a-f0-9-]{36}$/) }));
    await expect(reviewer.reject({ requestId: 'request', adminComment: 'Reason' })).rejects.toThrow();
  });
});
describe('Fastify Admin session', () => {
  it('verifies the server role after login, retains the token only in memory and revokes on logout', async () => {
    const user = { uid: 'admin', email: 'test@example.invalid', role: 'admin' };
    const requests: Array<{ path: string; options: RequestInit }> = [];
    vi.stubGlobal('fetch', vi.fn(async (path: string, options: RequestInit) => {
      requests.push({ path, options });
      return path.endsWith('/logout') ? new Response(null, { status: 204 })
        : new Response(JSON.stringify(path.endsWith('/login') ? { user, token: 'memory-only-token' } : { user }));
    }));
    const session = new FastifyAdminSession();
    expect((await session.login('test@example.invalid', 'password')).role).toBe('admin');
    expect(requests.map(r => r.path)).toEqual(['/admin/auth/login', '/admin/auth/me']);
    expect((requests[1].options.headers as Record<string, string>)['Authorization']).toBe('Bearer memory-only-token');
    expect(requests[0].options.credentials).toBe('omit');
    await session.logout(); expect(session.currentState().status).toBe('unauthenticated');
  });
  it('refuses an ordinary user response and never produces authenticated Admin state', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify({ user: { role: 'user' }, token: 'token' }))));
    const session = new FastifyAdminSession();
    await expect(session.login('test@example.invalid', 'password')).rejects.toThrow();
    expect(session.currentState().status).toBe('unauthenticated');
  });
  it('refuses off-origin and non-admin paths before fetching', async () => {
    const fetcher = vi.fn(); vi.stubGlobal('fetch', fetcher);
    const session = new FastifyAdminSession();
    await expect(session.request('https://example.invalid/admin')).rejects.toThrow();
    await expect(session.request('/admin/../auth/login')).rejects.toThrow();
    expect(fetcher).not.toHaveBeenCalled();
  });
  it('maps PostgreSQL media and ownership into the existing detail UI contract', () => {
    const scan = { id: 'scan', userId: 'owner', purpose: 'photo', evidence: { constatId: 'constat' } };
    const master = adminMaster({ id: 'constat', owner_uid: 'owner', status: 'submitted', approval_status: 'accepted',
      current_revision: 2, media: [scan], admin_review: { decision: 'approved', reviewed_by: 'admin' },
      party_a_profiles: { driver_snapshot: { fullName: 'TEST' } } });
    expect(master['userId']).toBe('owner'); expect(master['photoScanIds']).toEqual(['scan']);
    expect(master['adminReviewStatus']).toBe('approved'); expect(master['driverSnapshot'].fullName).toBe('TEST');
    expect(master['sourceMasterPath']).toBe('users/owner/constats/constat');
  });
  it('renders each official signature and combines accepted B fields with stored profiles', () => {
    const detail = mapConstatDetail('constat', adminMaster({
      id: 'constat', owner_uid: 'owner', status: 'submitted', approval_status: 'accepted',
      official_form: {
        sketch: [{ x: 0.1, y: 0.2 }, { x: 0.8, y: 0.7 }],
        party_a: { signature: [{ x: 0, y: 0 }, { x: 1, y: 1 }] },
        party_b: {
          driver_full_name: 'Conducteur B', license_number: 'PERMIS-B', license_issue_date: '2026-01-01',
          plate_number: 'PLAQUE-B', insurance_number: 'CONTRAT-B', insurance_valid_to: '2026-12-31',
          initial_impact_x: 0, initial_impact_y: 0.4, circumstance_ids: ['PARKED'],
          signature: [{ x: 0, y: 1 }, { x: 1, y: 0 }, { x: 0.5, y: 0.5, startsStroke: true }],
        },
      },
      party_b_profiles: {
        driver_snapshot: { fullName: 'Ancien nom', nationalId: 'CIN-B', signature: [{ x: 1, y: 1 }] },
        vehicle_snapshot: { vin: 'VIN-B', ownerName: 'Propriétaire B' },
        insurance_snapshot: { policyHolderName: 'Titulaire B', policyType: 'Tiers' },
        confirmed_at: '2026-12-05T13:00:00.000Z',
      },
    }));
    expect(detail?.signatureA?.path).toBe('M 0 0 l 0 0 L 90 100');
    expect(detail?.signatureB?.path).toBe('M 0 100 l 0 0 L 90 0 M 45 50 l 0 0');
    expect(detail?.sketch?.path).toBe('M 10 20 l 0 0 L 80 70');
    expect(detail?.partyB.name).toBe('Conducteur B');
    expect(detail?.partyB.fields).toContainEqual({ label: 'CIN', value: 'CIN-B' });
    expect(detail?.vehicleB.fields).toContainEqual({ label: 'VIN', value: 'VIN-B' });
    expect(detail?.vehicleB.fields).toContainEqual({ label: 'Propriétaire', value: 'Propriétaire B' });
    expect(detail?.insuranceB.fields).toContainEqual({ label: 'Titulaire', value: 'Titulaire B' });
    expect(detail?.insuranceB.fields).toContainEqual({ label: 'Valide jusqu’au', value: '2026-12-31' });
    expect(detail?.partyBDeclaration).toContainEqual({ label: 'Circonstances', value: 'En stationnement' });
    expect(detail?.partyBDeclaration).toContainEqual({ label: 'Point de choc initial', value: 'X 0 %, Y 40 %' });
    expect(detail?.partyBConfirmedAt?.toISOString()).toBe('2026-12-05T13:00:00.000Z');
  });
  it('does not render missing official strokes or use a snapshot signature as a substitute', () => {
    const detail = mapConstatDetail('constat', adminMaster({
      id: 'constat', owner_uid: 'owner',
      official_form: { party_a: { signature: [{ x: 2, y: 0 }] }, party_b: { signature: [] } },
      party_b_profiles: { driver_snapshot: { signature: [{ x: 0, y: 0 }, { x: 1, y: 1 }] } },
    }));
    expect(detail?.signatureA).toBeNull();
    expect(detail?.signatureB).toBeNull();
  });
});
