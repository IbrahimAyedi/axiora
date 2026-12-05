import { Injectable, InjectionToken, OnDestroy, inject } from '@angular/core';
import { FunctionsError, httpsCallable } from 'firebase/functions';
import { BehaviorSubject, Observable, Subscription } from 'rxjs';

import { FIREBASE_FUNCTIONS } from '../firebase/firebase-client';
import { InsuranceChangeRequestView } from '../models/insurance-change-request.model';
import { AuthService } from './auth.service';

export type InsuranceReviewDecision = 'approved' | 'rejected';
export type InsuranceReviewErrorKind =
  'invalid' | 'denied' | 'not-found' | 'stale' | 'conflict' | 'unavailable';

export interface InsuranceReviewRequest {
  readonly requestId: string;
  readonly adminComment?: string;
}

export interface InsuranceReviewResult {
  readonly decision: InsuranceReviewDecision;
  readonly idempotent: boolean;
}

export interface InsuranceReviewState {
  readonly status: 'idle' | 'submitting' | 'success' | InsuranceReviewErrorKind;
  readonly result: InsuranceReviewResult | null;
}

export interface InsuranceReviewCaller {
  approve(request: InsuranceReviewRequest): Promise<unknown>;
  reject(request: InsuranceReviewRequest): Promise<unknown>;
}

export const INSURANCE_REVIEW_CALLER = new InjectionToken<InsuranceReviewCaller>(
  'INSURANCE_REVIEW_CALLER',
  {
    providedIn: 'root',
    factory: () => {
      const functions = inject(FIREBASE_FUNCTIONS);
      const approve = httpsCallable<InsuranceReviewRequest, unknown>(
        functions,
        'approveInsuranceChange',
      );
      const reject = httpsCallable<InsuranceReviewRequest, unknown>(
        functions,
        'rejectInsuranceChange',
      );
      return {
        approve: async (request) => (await approve(request)).data,
        reject: async (request) => (await reject(request)).data,
      };
    },
  },
);

const INITIAL_STATE: InsuranceReviewState = { status: 'idle', result: null };

@Injectable({ providedIn: 'root' })
export class InsuranceChangeReviewService implements OnDestroy {
  private readonly caller = inject(INSURANCE_REVIEW_CALLER);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<InsuranceReviewState>(INITIAL_STATE);
  private readonly authSubscription: Subscription;
  private active: Promise<InsuranceReviewResult> | null = null;
  private generation = 0;

  constructor() {
    this.authSubscription = this.auth.state$.subscribe((authState) => {
      if (authState.status !== 'authenticated') this.clear();
    });
  }

  watch(): Observable<InsuranceReviewState> {
    return this.state.asObservable();
  }

  approve(requestId: string): Promise<InsuranceReviewResult> {
    const request = { requestId: requireRequestId(requestId) };
    return this.submit('approved', () => this.caller.approve(request));
  }

  reject(requestId: string, adminComment: string): Promise<InsuranceReviewResult> {
    const comment = adminComment.trim();
    if (!comment) {
      const error = new InsuranceReviewClientError('invalid', 'Un motif de rejet est obligatoire.');
      this.state.next({ status: 'invalid', result: null });
      return Promise.reject(error);
    }
    const request = { requestId: requireRequestId(requestId), adminComment: comment };
    return this.submit('rejected', () => this.caller.reject(request));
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

  private submit(
    decision: InsuranceReviewDecision,
    call: () => Promise<unknown>,
  ): Promise<InsuranceReviewResult> {
    if (this.active) return this.active;
    const generation = this.generation;
    this.state.next({ status: 'submitting', result: null });
    const operation = call()
      .then((value): InsuranceReviewResult => {
        mapInsuranceReviewResponse(value, decision);
        return { decision, idempotent: (value as { idempotent: boolean }).idempotent };
      })
      .then((result) => {
        if (generation === this.generation) this.state.next({ status: 'success', result });
        return result;
      })
      .catch((error: unknown) => {
        const mapped =
          error instanceof InsuranceReviewClientError ? error : mapInsuranceReviewError(error);
        if (generation === this.generation) this.state.next({ status: mapped.kind, result: null });
        throw mapped;
      })
      .finally(() => {
        if (this.active === operation) this.active = null;
      });
    this.active = operation;
    return operation;
  }
}

export class InsuranceReviewClientError extends Error {
  constructor(
    readonly kind: InsuranceReviewErrorKind,
    message: string,
  ) {
    super(message);
    this.name = 'InsuranceReviewClientError';
  }
}

export function isInsuranceReviewEligible(request: InsuranceChangeRequestView | null): boolean {
  return request?.status === 'pending' && !request.malformed;
}

export function mapInsuranceReviewResponse(value: unknown, expectedDecision?: InsuranceReviewDecision): void {
  if (typeof value !== 'object' || value === null) throw invalidResponse();
  const response = value as Record<string, unknown>;
  if (response['success'] !== true || (response['idempotent'] !== false &&
    !(response['idempotent'] === true && expectedDecision && response['decision'] === expectedDecision)) ||
    (expectedDecision && response['decision'] !== undefined && response['decision'] !== expectedDecision)) throw invalidResponse();
}

export function mapInsuranceReviewError(error: unknown): InsuranceReviewClientError {
  const code = String((error as Partial<FunctionsError>)?.code ?? '').replace(/^functions\//, '');
  if (code === 'invalid-argument') {
    return new InsuranceReviewClientError('invalid', 'La demande de révision est invalide.');
  }
  if (code === 'unauthenticated' || code === 'permission-denied') {
    return new InsuranceReviewClientError('denied', 'Votre session ne permet plus cette action.');
  }
  if (code === 'not-found') {
    return new InsuranceReviewClientError('not-found', 'Cette demande n’est plus disponible.');
  }
  if (code === 'failed-precondition') {
    return new InsuranceReviewClientError(
      'stale',
      'Cette demande a déjà été traitée ou ses données ont changé.',
    );
  }
  if (code === 'already-exists' || code === 'aborted') {
    return new InsuranceReviewClientError(
      'conflict',
      'Le nouveau numéro est déjà attribué ou une révision concurrente a abouti.',
    );
  }
  return new InsuranceReviewClientError(
    'unavailable',
    'Le service de révision est momentanément indisponible.',
  );
}

function requireRequestId(value: string): string {
  const requestId = value.trim();
  if (!requestId) throw new InsuranceReviewClientError('invalid', 'Identifiant invalide.');
  return requestId;
}

function invalidResponse(): InsuranceReviewClientError {
  return new InsuranceReviewClientError('unavailable', 'Réponse de révision invalide.');
}
