import { Injectable, Provider } from '@angular/core';
import { BehaviorSubject, filter, map, take } from 'rxjs';
import { AdminAuthError, AdminAuthState, AdminUser, AuthService } from './auth.service';
import { QUEUE_SOURCE } from './approved-constat-queue.service';
import { USER_DIRECTORY_SOURCE } from './admin-user-directory.service';
import { ADMIN_NOTIFICATION_SOURCE } from './admin-notification.service';
import { INSURANCE_QUEUE_SOURCE } from './insurance-change-queue.service';
import { CONSTAT_DETAIL_SOURCE } from './constat-detail.service';
import { ADMIN_DECISION_CALLER } from './admin-decision.service';
import { EVIDENCE_CALLER } from './constat-evidence.service';
import { INSURANCE_REVIEW_CALLER, type InsuranceReviewRequest, type InsuranceReviewDecision } from './insurance-change-review.service';

type Row = Record<string, any>;
export class FastifyAdminError extends Error {
  readonly code: string;
  constructor(readonly status: number) {
    super('Operation administrative non confirmee.');
    this.code = status === 400 ? 'invalid-argument' : status === 401 || status === 403 ? 'permission-denied' : status === 404 ? 'not-found'
      : status === 409 ? 'aborted' : status === 412 ? 'failed-precondition' : 'unavailable';
  }
}
@Injectable({ providedIn: 'root' })
export class FastifyAdminSession {
  private token: string | null = null;
  private generation = 0;
  private state = new BehaviorSubject<AdminAuthState>({ status: 'unauthenticated', user: null, message: null });
  readonly state$ = this.state.asObservable();
  readonly currentUser$ = this.state$.pipe(map(state => state.user));
  currentState() { return this.state.value; }
  sessionState() { return this.state$.pipe(filter(state => state.status !== 'loading'), take(1)); }
  async request(path: string, method = 'GET', body?: unknown): Promise<any> {
    if (!/^\/(?:admin)(?:\/|$)/.test(path) || path.includes('..') || !['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname)) {
      throw new FastifyAdminError(503);
    }
    const generation = this.generation, token = this.token;
    const response = await fetch(path, { method, credentials: 'omit', redirect: 'error', cache: 'no-store',
      signal: AbortSignal.timeout(15000), headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}),
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
    if (generation !== this.generation || token !== this.token) throw new FastifyAdminError(401);
    if (!response.ok) {
      if (response.status === 401 && token) this.clear();
      throw new FastifyAdminError(response.status);
    }
    return response.status === 204 ? null : response.json();
  }
  async login(email: string, password: string): Promise<AdminUser> {
    this.clear(); const generation = this.generation;
    this.state.next({ status: 'loading', user: null, message: null });
    try {
      const result = await this.request('/admin/auth/login', 'POST', { email, password });
      if (generation !== this.generation || result.user?.role !== 'admin' || typeof result.token !== 'string') throw new FastifyAdminError(403);
      this.token = result.token;
      const verified = await this.request('/admin/auth/me');
      if (generation !== this.generation || verified.user?.role !== 'admin') throw new FastifyAdminError(403);
      const user: AdminUser = { uid: verified.user.uid, email: verified.user.email, displayName: verified.user.email, role: 'admin' };
      this.state.next({ status: 'authenticated', user, message: null }); return user;
    } catch (error) {
      if (generation === this.generation) this.clear();
      throw new AdminAuthError(error instanceof FastifyAdminError && error.status < 500 ? 'invalid-credentials' : 'unavailable',
        'Connexion administrateur non confirmee.');
    }
  }
  async logout() { try { if (this.token) await this.request('/admin/auth/logout', 'POST'); } finally { this.clear(); } }
  private clear() { this.generation++; this.token = null; this.state.next({ status: 'unauthenticated', user: null, message: null }); }
}

function camel(key: string) { return key.replace(/_([a-z])/g, (_, c: string) => c.toUpperCase()); }
function fields(row: Row) { return Object.fromEntries(Object.entries(row).map(([k, v]) => [camel(k), v])); }
export function adminInsurance(row: Row): Row {
  return { ...fields(row), userId: row['user_uid'], userEmail: row['user_email_snapshot'],
    userFullName: row['user_full_name_snapshot'], oldInsuranceNumber: row['old_normalized_number'],
    requestedInsuranceNumber: row['requested_normalized_number'] };
}
export function fastifyInsuranceReviewer(session: Pick<FastifyAdminSession, 'request'>) {
  const review = async (request: InsuranceReviewRequest, decision: InsuranceReviewDecision) => {
    const response = await session.request(`/admin/insurance/${encodeURIComponent(request.requestId)}/decision`, 'POST',
      { decision, comment: request.adminComment, idempotencyKey: crypto.randomUUID() });
    if (response?.decision !== decision) throw new FastifyAdminError(503);
    return response;
  };
  return {
    approve: (request: InsuranceReviewRequest) => review(request, 'approved'),
    reject: (request: InsuranceReviewRequest) => review(request, 'rejected')
  };
}
export function adminMaster(raw: Row): Row {
  const a = raw['party_a_profiles'] ?? {}, b = raw['party_b_profiles'] ?? {}, media = raw['media'] ?? [];
  const review = raw['admin_review'] ?? {};
  const party = (value: Row = {}) => ({ ...fields(value), initialImpact: value['initial_impact_x'] == null ? null
    : { x: value['initial_impact_x'], y: value['initial_impact_y'] }, circumstanceIds: value['circumstance_ids'] ?? [] });
  const form = raw['official_form'] ?? {};
  return { ...fields(raw), id: raw['id'], userId: raw['owner_uid'], ownerUid: raw['owner_uid'],
    approvalStatus: raw['approval_status'], accidentDateTime: raw['accident_at'],
    approverUid: raw['approver_uid'] ?? raw['party_b_uid'], sourceMasterPath: `users/${raw['owner_uid']}/constats/${raw['id']}`,
    mirroredAt: raw['submitted_at'], adminReviewStatus: review['decision'] ?? raw['admin_review_status'] ?? null,
    adminReviewComment: review['comment'] ?? raw['admin_review_comment'], adminReviewedAt: review['reviewed_at'] ?? raw['reviewed_at'],
    adminReviewedByUid: review['reviewed_by'] ?? raw['reviewed_by'],
    driverSnapshot: a['driver_snapshot'], vehicleSnapshot: a['vehicle_snapshot'], insuranceSnapshot: a['insurance_snapshot'],
    partyBDriverSnapshot: b['driver_snapshot'], partyBVehicleSnapshot: b['vehicle_snapshot'], partyBInsuranceSnapshot: b['insurance_snapshot'],
    partyBConfirmedAt: b['confirmed_at'] ?? raw['confirmed_at'],
    photoScanIds: media.filter((s: Row) => s['purpose'] === 'photo').map((s: Row) => s['id']), photoScansSnapshot: media,
    officialForm: { ...fields(form), partyA: party(form['party_a']), partyB: party(form['party_b']) } };
}

export function fastifyAdminProviders(): Provider[] {
  const detailContext = new Map<string, { owner: string; revision: number; key: string; decision?: string; comment?: string }>();
  const poll = (session: FastifyAdminSession, path: string, adapt: (row: Row) => Row,
    next: (docs: any[]) => void, fail: (code: string) => void) => {
    let stopped = false, timer: ReturnType<typeof setTimeout>;
    const load = async () => {
      try {
        const response = await session.request(path);
        if (!Array.isArray(response.data)) throw new FastifyAdminError(503);
        if (!stopped) next(response.data.map((row: Row) => ({ id: row['id'] ?? row['uid'], data: () => adapt(row) })));
      } catch (error) { if (!stopped) fail(error instanceof FastifyAdminError ? error.code : 'unavailable'); }
      if (!stopped) timer = setTimeout(load, 5000);
    };
    void load(); return () => { stopped = true; clearTimeout(timer); };
  };
  return [
    { provide: AuthService, useExisting: FastifyAdminSession },
    { provide: QUEUE_SOURCE, deps: [FastifyAdminSession], useFactory: (s: FastifyAdminSession) => ({
      listen: (_request: unknown, next: (docs: any[]) => void, fail: (code: string) => void) => poll(s, '/admin/queue', adminMaster, next, fail) }) },
    { provide: USER_DIRECTORY_SOURCE, deps: [FastifyAdminSession], useFactory: (s: FastifyAdminSession) => ({
      listen: (next: (docs: any[]) => void, fail: (code: string) => void) => poll(s, '/admin/users', fields, next, fail) }) },
    { provide: ADMIN_NOTIFICATION_SOURCE, deps: [FastifyAdminSession], useFactory: (s: FastifyAdminSession) => ({
      listen: (_uid: string, next: (docs: any[]) => void, fail: (code: string) => void) => poll(s, '/admin/notifications', r => ({
        ...fields(r), userId: r['recipient_uid'], message: r['body'], read: r['read_at'] != null }), next, fail),
      markRead: (_uid: string, id: string) => s.request(`/admin/notifications/${encodeURIComponent(id)}/read`, 'PATCH') }) },
    { provide: INSURANCE_QUEUE_SOURCE, deps: [FastifyAdminSession], useFactory: (s: FastifyAdminSession) => ({
      listen: (next: (docs: any[]) => void, fail: (code: string) => void) => poll(s, '/admin/insurance', adminInsurance, next, fail) }) },
    { provide: CONSTAT_DETAIL_SOURCE, deps: [FastifyAdminSession], useFactory: (s: FastifyAdminSession) => ({
      read: async (owner: string, id: string) => {
        const { constat } = await s.request(`/admin/constats/${encodeURIComponent(owner)}/${encodeURIComponent(id)}`);
        detailContext.set(`${owner}/${id}`, { owner, revision: constat.current_revision, key: crypto.randomUUID() });
        return { master: adminMaster(constat), scans: constat.media ?? [] };
      } }) },
    { provide: EVIDENCE_CALLER, deps: [FastifyAdminSession], useFactory: (s: FastifyAdminSession) => ({
      read: (r: { ownerUid: string; constatId: string; scanId: string; variant?: 'annotation' }) => s.request(
        `/admin/constats/${encodeURIComponent(r.ownerUid)}/${encodeURIComponent(r.constatId)}/evidence/${encodeURIComponent(r.scanId)}${r.variant === 'annotation' ? '?variant=annotation' : ''}`) }) },
    { provide: ADMIN_DECISION_CALLER, deps: [FastifyAdminSession], useFactory: (s: FastifyAdminSession) => ({
      decide: (r: { ownerUid?: string; constatId: string; decision: string; comment?: string }) => {
        const context = detailContext.get(`${r.ownerUid}/${r.constatId}`);
        if (!context) throw new FastifyAdminError(412);
        if (context.decision && (context.decision !== r.decision || context.comment !== r.comment)) throw new FastifyAdminError(409);
        context.decision = r.decision; context.comment = r.comment;
        return s.request(`/admin/constats/${encodeURIComponent(context.owner)}/${encodeURIComponent(r.constatId)}/decision`, 'POST', {
          decision: r.decision, comment: r.comment, revision: context.revision, idempotencyKey: context.key });
      } }) },
    { provide: INSURANCE_REVIEW_CALLER, deps: [FastifyAdminSession], useFactory: fastifyInsuranceReviewer },
  ];
}
