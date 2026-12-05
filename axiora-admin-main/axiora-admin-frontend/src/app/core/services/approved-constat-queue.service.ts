import { Injectable, InjectionToken, inject } from '@angular/core';
import { collection, limit, onSnapshot, orderBy, query } from 'firebase/firestore';
import { BehaviorSubject, Observable } from 'rxjs';

import { FIRESTORE } from '../firebase/firebase-client';
import { ApprovedConstatView, mapApprovedConstat } from '../models/approved-constat.model';
import { AuthService } from './auth.service';

export type QueueErrorKind = 'permission-denied' | 'unavailable';

export interface QueueState {
  readonly loading: boolean;
  readonly data: readonly ApprovedConstatView[];
  readonly error: QueueErrorKind | null;
  /** True when the initial-load limit was reached, so older constats are not shown. */
  readonly limited: boolean;
}

/**
 * Initial-load protection only (not pagination).
 *
 * Ordering field: `mirroredAt`. `onConstatAccepted` is the only writer of approved_constats
 * (client writes are denied by rules) and always creates the mirror with an ISO-8601 UTC string
 * `mirroredAt`, so it is present on every canonical mirror and orders lexicographically ==
 * chronologically. `submittedAt` and `approvalRespondedAt` are nullable/optional and would
 * silently drop documents from an ordered query. Single-field index is automatic; no composite
 * index is required.
 */
export const QUEUE_ORDER_FIELD = 'mirroredAt';
export const QUEUE_LIMIT = 50;

export interface QueueSnapshotDoc {
  readonly id: string;
  data(): unknown;
}

export interface QueueListenRequest {
  readonly orderField: string;
  readonly limit: number;
}

/** Thin seam over the Firestore query so listener lifecycle can be tested without the SDK. */
export interface QueueSource {
  listen(
    request: QueueListenRequest,
    onNext: (docs: readonly QueueSnapshotDoc[]) => void,
    onError: (code: string) => void,
  ): () => void;
}

export const QUEUE_SOURCE = new InjectionToken<QueueSource>('QUEUE_SOURCE', {
  providedIn: 'root',
  factory: () => {
    const firestore = inject(FIRESTORE);
    return {
      listen: (request, onNext, onError) =>
        onSnapshot(
          query(
            collection(firestore, 'approved_constats'),
            orderBy(request.orderField, 'desc'),
            limit(request.limit),
          ),
          (snapshot) => onNext(snapshot.docs),
          (error) => onError(error.code),
        ),
    };
  },
});

const INITIAL_QUEUE_STATE: QueueState = { loading: true, data: [], error: null, limited: false };

@Injectable({ providedIn: 'root' })
export class ApprovedConstatQueueService {
  private readonly source = inject(QUEUE_SOURCE);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<QueueState>(INITIAL_QUEUE_STATE);
  private unsubscribe: (() => void) | null = null;
  private watchers = 0;
  private listenerGeneration = 0;

  constructor() {
    // Any non-admin session (logout, denial, session change passes through 'loading')
    // destroys the Firestore listener and discards cached admin data.
    this.auth.state$.subscribe((authState) => {
      if (authState.status === 'authenticated') {
        if (this.watchers > 0 && !this.unsubscribe) this.begin();
      } else {
        this.stop();
        this.state.next(INITIAL_QUEUE_STATE);
      }
    });
  }

  /**
   * Reference-counted: the Firestore listener lives only while at least one consumer is
   * subscribed and the session is an authenticated admin.
   */
  watch(): Observable<QueueState> {
    return new Observable<QueueState>((subscriber) => {
      this.watchers += 1;
      if (!this.unsubscribe && this.isAdminSession()) this.begin();
      const subscription = this.state.subscribe(subscriber);
      return () => {
        subscription.unsubscribe();
        this.watchers -= 1;
        if (this.watchers === 0) {
          this.stop();
          this.state.next(INITIAL_QUEUE_STATE);
        }
      };
    });
  }

  retry(): void {
    this.stop();
    if (this.isAdminSession()) this.begin();
  }

  private isAdminSession(): boolean {
    return this.auth.currentState().status === 'authenticated';
  }

  private begin(): void {
    this.state.next(INITIAL_QUEUE_STATE);
    this.start();
  }

  private start(): void {
    const generation = ++this.listenerGeneration;
    this.unsubscribe = this.source.listen(
      { orderField: QUEUE_ORDER_FIELD, limit: QUEUE_LIMIT },
      (docs) => {
        if (generation !== this.listenerGeneration || !this.isAdminSession()) return;
        const data = docs
          .map((item) => mapApprovedConstat(item.id, item.data()))
          .sort(
            (left, right) => (right.mirroredAt?.getTime() ?? 0) - (left.mirroredAt?.getTime() ?? 0),
          );
        this.state.next({ loading: false, data, error: null, limited: docs.length >= QUEUE_LIMIT });
      },
      (code) => {
        if (generation !== this.listenerGeneration || !this.isAdminSession()) return;
        this.state.next({
          loading: false,
          data: [],
          error: code === 'permission-denied' ? 'permission-denied' : 'unavailable',
          limited: false,
        });
        this.stop();
      },
    );
  }


  private stop(): void {
    // Bumping the generation ignores any callback already in flight from the old listener.
    this.listenerGeneration += 1;
    this.unsubscribe?.();
    this.unsubscribe = null;
  }
}
