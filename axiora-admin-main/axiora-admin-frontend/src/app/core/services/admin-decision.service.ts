import { Injectable, InjectionToken, OnDestroy, inject } from '@angular/core';
import { FunctionsError, httpsCallable } from 'firebase/functions';
import { BehaviorSubject, Observable, Subscription } from 'rxjs';

import { FIREBASE_FUNCTIONS } from '../firebase/firebase-client';
import { ConstatDetailView } from '../models/constat-detail.model';
import { AuthService } from './auth.service';

export type AdminDecision = 'approved' | 'rejected';
export type AdminDecisionErrorKind =
  'invalid' | 'denied' | 'not-found' | 'conflict' | 'stale' | 'unavailable';

export interface AdminDecisionRequest {
  readonly constatId: string;
  readonly ownerUid?: string;
  readonly decision: AdminDecision;
  readonly comment?: string;
}

export interface AdminDecisionResult {
  readonly decision: AdminDecision;
  readonly idempotent: boolean;
}

export interface AdminDecisionState {
  readonly status: 'idle' | 'submitting' | 'success' | AdminDecisionErrorKind;
  readonly result: AdminDecisionResult | null;
}

export interface AdminDecisionCaller {
  decide(request: AdminDecisionRequest): Promise<unknown>;
}

const INITIAL_STATE: AdminDecisionState = { status: 'idle', result: null };

export const ADMIN_DECISION_CALLER = new InjectionToken<AdminDecisionCaller>(
  'ADMIN_DECISION_CALLER',
  {
    providedIn: 'root',
    factory: () => {
      const functions = inject(FIREBASE_FUNCTIONS);
      const callable = httpsCallable<AdminDecisionRequest, unknown>(functions, 'adminDecision');
      return { decide: async ({ constatId, decision, comment }) => (await callable({ constatId, decision,
        ...(comment === undefined ? {} : { comment }) })).data };
    },
  },
);

@Injectable({ providedIn: 'root' })
export class AdminDecisionService implements OnDestroy {
  private readonly caller = inject(ADMIN_DECISION_CALLER);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<AdminDecisionState>(INITIAL_STATE);
  private readonly authSubscription: Subscription;
  private active: Promise<AdminDecisionResult> | null = null;
  private generation = 0;

  constructor() {
    this.authSubscription = this.auth.state$.subscribe((authState) => {
      if (authState.status !== 'authenticated') this.clear();
    });
  }

  watch(): Observable<AdminDecisionState> {
    return this.state.asObservable();
  }

  approve(constatId: string, ownerUid?: string): Promise<AdminDecisionResult> {
    return this.submit({ constatId: requireConstatId(constatId), decision: 'approved', ...(ownerUid ? { ownerUid } : {}) });
  }

  reject(constatId: string, comment: string, ownerUid?: string): Promise<AdminDecisionResult> {
    const trimmed = comment.trim();
    if (!trimmed) {
      const error = new AdminDecisionClientError('invalid', 'Un motif de rejet est obligatoire.');
      this.state.next({ status: 'invalid', result: null });
      return Promise.reject(error);
    }
    return this.submit({
      constatId: requireConstatId(constatId),
      ...(ownerUid ? { ownerUid } : {}),
      decision: 'rejected',
      comment: trimmed,
    });
  }

  clear(): void {
    this.generation += 1;
    this.active = null;
    this.state.next(INITIAL_STATE);
  }

  ngOnDestroy(): void {
    this.clear();
    this.authSubscription.unsubscribe();
    this.state.complete();
  }

  private submit(request: AdminDecisionRequest): Promise<AdminDecisionResult> {
    if (this.active) return this.active;
    const generation = this.generation;
    this.state.next({ status: 'submitting', result: null });
    const operation = this.caller
      .decide(request)
      .then((raw) => mapAdminDecisionResponse(raw))
      .then((result) => {
        if (generation === this.generation) this.state.next({ status: 'success', result });
        return result;
      })
      .catch((error: unknown) => {
        const mapped =
          error instanceof AdminDecisionClientError ? error : mapAdminDecisionError(error);
        if (generation === this.generation) {
          this.state.next({ status: mapped.kind, result: null });
        }
        throw mapped;
      })
      .finally(() => {
        if (this.active === operation) this.active = null;
      });
    this.active = operation;
    return operation;
  }
}

export class AdminDecisionClientError extends Error {
  constructor(
    readonly kind: AdminDecisionErrorKind,
    message: string,
  ) {
    super(message);
    this.name = 'AdminDecisionClientError';
  }
}

export function isAdminDecisionEligible(detail: ConstatDetailView | null): boolean {
  return (
    detail?.status === 'submitted' &&
    detail.approvalStatus === 'accepted' &&
    detail.adminReviewStatus === 'pending'
  );
}

export function mapAdminDecisionResponse(value: unknown): AdminDecisionResult {
  if (typeof value !== 'object' || value === null) throw invalidResponse();
  const response = value as Record<string, unknown>;
  if (response['success'] !== true || typeof response['idempotent'] !== 'boolean') {
    throw invalidResponse();
  }
  const decision = response['idempotent'] ? response['existingDecision'] : response['decision'];
  if (decision !== 'approved' && decision !== 'rejected') throw invalidResponse();
  return { decision, idempotent: response['idempotent'] };
}

export function mapAdminDecisionError(error: unknown): AdminDecisionClientError {
  const code = String((error as Partial<FunctionsError>)?.code ?? '').replace(/^functions\//, '');
  if (code === 'invalid-argument') {
    return new AdminDecisionClientError('invalid', 'La demande de décision est invalide.');
  }
  if (code === 'unauthenticated' || code === 'permission-denied') {
    return new AdminDecisionClientError('denied', 'Votre session ne permet plus cette action.');
  }
  if (code === 'not-found') {
    return new AdminDecisionClientError('not-found', 'Ce constat n’est plus disponible.');
  }
  if (code === 'aborted') {
    return new AdminDecisionClientError(
      'conflict',
      'Ce constat a déjà reçu une décision différente.',
    );
  }
  if (code === 'failed-precondition') {
    return new AdminDecisionClientError(
      'stale',
      'Le constat a changé. Les données vont être actualisées.',
    );
  }
  return new AdminDecisionClientError(
    'unavailable',
    'Le service de décision est momentanément indisponible.',
  );
}

function requireConstatId(value: string): string {
  const constatId = value.trim();
  if (!constatId) {
    throw new AdminDecisionClientError('invalid', 'Identifiant du constat invalide.');
  }
  return constatId;
}

function invalidResponse(): AdminDecisionClientError {
  return new AdminDecisionClientError('unavailable', 'Réponse de décision invalide.');
}
