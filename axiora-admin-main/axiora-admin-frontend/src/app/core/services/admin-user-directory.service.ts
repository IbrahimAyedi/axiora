import { Injectable, InjectionToken, inject } from '@angular/core';
import { collection, documentId, limit, onSnapshot, orderBy, query } from 'firebase/firestore';
import { BehaviorSubject, Observable } from 'rxjs';

import { FIRESTORE } from '../firebase/firebase-client';
import { AdminUserView, mapAdminUser } from '../models/admin-user.model';
import { AuthService } from './auth.service';

export type UserDirectoryError = 'permission-denied' | 'unavailable';
export interface UserDirectoryState {
  readonly loading: boolean;
  readonly data: readonly AdminUserView[];
  readonly error: UserDirectoryError | null;
  readonly limited: boolean;
}
export interface UserDirectorySnapshotDoc {
  readonly id: string;
  data(): unknown;
}
export interface UserDirectorySource {
  listen(
    onNext: (docs: readonly UserDirectorySnapshotDoc[]) => void,
    onError: (code: string) => void,
  ): () => void;
}

export const USER_DIRECTORY_LIMIT = 50;
export const USER_DIRECTORY_SOURCE = new InjectionToken<UserDirectorySource>(
  'USER_DIRECTORY_SOURCE',
  {
    providedIn: 'root',
    factory: () => {
      const firestore = inject(FIRESTORE);
      return {
        listen: (onNext, onError) =>
          onSnapshot(
            query(
              collection(firestore, 'users'),
              orderBy(documentId(), 'asc'),
              limit(USER_DIRECTORY_LIMIT),
            ),
            (snapshot) => onNext(snapshot.docs),
            (error) => onError(error.code),
          ),
      };
    },
  },
);

const INITIAL_STATE: UserDirectoryState = { loading: true, data: [], error: null, limited: false };

@Injectable({ providedIn: 'root' })
export class AdminUserDirectoryService {
  private readonly source = inject(USER_DIRECTORY_SOURCE);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<UserDirectoryState>(INITIAL_STATE);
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

  watch(): Observable<UserDirectoryState> {
    return new Observable((subscriber) => {
      this.watchers += 1;
      if (!this.unsubscribe && this.auth.currentState().status === 'authenticated') this.begin();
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
    if (this.auth.currentState().status === 'authenticated') this.begin();
  }

  private begin(): void {
    this.state.next(INITIAL_STATE);
    const generation = ++this.generation;
    this.unsubscribe = this.source.listen(
      (docs) => {
        if (generation !== this.generation || this.auth.currentState().status !== 'authenticated')
          return;
        this.state.next({
          loading: false,
          data: docs.map((doc) => mapAdminUser(doc.id, doc.data())),
          error: null,
          limited: docs.length >= USER_DIRECTORY_LIMIT,
        });
      },
      (code) => {
        if (generation !== this.generation || this.auth.currentState().status !== 'authenticated')
          return;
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
