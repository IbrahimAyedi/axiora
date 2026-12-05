import { Injectable, InjectionToken, inject } from '@angular/core';
import { collection, limit, onSnapshot, orderBy, query } from 'firebase/firestore';
import { BehaviorSubject, Observable } from 'rxjs';

import { FIRESTORE } from '../firebase/firebase-client';
import {
  InsuranceChangeRequestView,
  mapInsuranceChangeRequest,
} from '../models/insurance-change-request.model';
import { AuthService } from './auth.service';

export type InsuranceQueueError = 'permission-denied' | 'unavailable';

export interface InsuranceQueueState {
  readonly loading: boolean;
  readonly data: readonly InsuranceChangeRequestView[];
  readonly error: InsuranceQueueError | null;
  readonly limited: boolean;
}

export interface InsuranceQueueSnapshotDoc {
  readonly id: string;
  data(): unknown;
}

export interface InsuranceQueueSource {
  listen(
    onNext: (docs: readonly InsuranceQueueSnapshotDoc[]) => void,
    onError: (code: string) => void,
  ): () => void;
}

export const INSURANCE_QUEUE_LIMIT = 50;

export const INSURANCE_QUEUE_SOURCE = new InjectionToken<InsuranceQueueSource>(
  'INSURANCE_QUEUE_SOURCE',
  {
    providedIn: 'root',
    factory: () => {
      const firestore = inject(FIRESTORE);
      return {
        listen: (onNext, onError) =>
          onSnapshot(
            query(
              collection(firestore, 'insurance_change_requests'),
              orderBy('createdAt', 'desc'),
              limit(INSURANCE_QUEUE_LIMIT),
            ),
            (snapshot) => onNext(snapshot.docs),
            (error) => onError(error.code),
          ),
      };
    },
  },
);

const INITIAL_STATE: InsuranceQueueState = {
  loading: true,
  data: [],
  error: null,
  limited: false,
};

@Injectable({ providedIn: 'root' })
export class InsuranceChangeQueueService {
  private readonly source = inject(INSURANCE_QUEUE_SOURCE);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<InsuranceQueueState>(INITIAL_STATE);
  private unsubscribe: (() => void) | null = null;
  private watchers = 0;
  private generation = 0;

  constructor() {
    this.auth.state$.subscribe((authState) => {
      if (authState.status === 'authenticated') {
        if (this.watchers > 0 && !this.unsubscribe) this.begin();
      } else {
        this.stop();
        this.state.next(INITIAL_STATE);
      }
    });
  }

  watch(): Observable<InsuranceQueueState> {
    return new Observable((subscriber) => {
      this.watchers += 1;
      if (!this.unsubscribe && this.isAdmin()) this.begin();
      const subscription = this.state.subscribe(subscriber);
      return () => {
        subscription.unsubscribe();
        this.watchers -= 1;
        if (this.watchers === 0) {
          this.stop();
          this.state.next(INITIAL_STATE);
        }
      };
    });
  }

  retry(): void {
    this.stop();
    if (this.isAdmin()) this.begin();
  }

  private isAdmin(): boolean {
    return this.auth.currentState().status === 'authenticated';
  }

  private begin(): void {
    this.state.next(INITIAL_STATE);
    const generation = ++this.generation;
    this.unsubscribe = this.source.listen(
      (docs) => {
        if (generation !== this.generation || !this.isAdmin()) return;
        const data = docs
          .map((item) => mapInsuranceChangeRequest(item.id, item.data()))
          .sort(
            (left, right) => (right.createdAt?.getTime() ?? 0) - (left.createdAt?.getTime() ?? 0),
          );
        this.state.next({
          loading: false,
          data,
          error: null,
          limited: docs.length >= INSURANCE_QUEUE_LIMIT,
        });
      },
      (code) => {
        if (generation !== this.generation || !this.isAdmin()) return;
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
    this.generation += 1;
    this.unsubscribe?.();
    this.unsubscribe = null;
  }
}
