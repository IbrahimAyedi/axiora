import { Injectable, InjectionToken, inject } from '@angular/core';
import { collection, doc, limit, onSnapshot, orderBy, query, updateDoc } from 'firebase/firestore';
import { BehaviorSubject, Observable } from 'rxjs';

import { FIRESTORE } from '../firebase/firebase-client';
import {
  AdminNotificationView,
  isSafeNotificationResourceId,
  mapAdminNotification,
} from '../models/admin-notification.model';
import { AuthService } from './auth.service';

export type AdminNotificationError = 'permission-denied' | 'unavailable';
export interface AdminNotificationState {
  readonly loading: boolean;
  readonly data: readonly AdminNotificationView[];
  readonly unreadCount: number;
  readonly error: AdminNotificationError | null;
  readonly limited: boolean;
}
export interface NotificationSnapshotDoc {
  readonly id: string;
  data(): unknown;
}
export interface AdminNotificationSource {
  listen(
    uid: string,
    onNext: (docs: readonly NotificationSnapshotDoc[]) => void,
    onError: (code: string) => void,
  ): () => void;
  markRead(uid: string, notificationId: string): Promise<void>;
}

export const ADMIN_NOTIFICATION_LIMIT = 50;
export const ADMIN_NOTIFICATION_SOURCE = new InjectionToken<AdminNotificationSource>(
  'ADMIN_NOTIFICATION_SOURCE',
  {
    providedIn: 'root',
    factory: () => {
      const firestore = inject(FIRESTORE);
      return {
        listen: (uid, onNext, onError) =>
          onSnapshot(
            query(
              collection(firestore, 'users', uid, 'notifications'),
              orderBy('createdAt', 'desc'),
              limit(ADMIN_NOTIFICATION_LIMIT),
            ),
            (snapshot) => onNext(snapshot.docs),
            (error) => onError(error.code),
          ),
        markRead: (uid, notificationId) =>
          updateDoc(doc(firestore, 'users', uid, 'notifications', notificationId), { read: true }),
      };
    },
  },
);

const INITIAL_STATE: AdminNotificationState = {
  loading: true,
  data: [],
  unreadCount: 0,
  error: null,
  limited: false,
};

@Injectable({ providedIn: 'root' })
export class AdminNotificationService {
  private readonly source = inject(ADMIN_NOTIFICATION_SOURCE);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<AdminNotificationState>(INITIAL_STATE);
  private unsubscribe: (() => void) | null = null;
  private watchers = 0;
  private generation = 0;
  private activeUid: string | null = null;

  constructor() {
    this.auth.state$.subscribe((authState) => {
      const uid = authState.status === 'authenticated' ? (authState.user?.uid ?? null) : null;
      if (uid) {
        if (this.activeUid && this.activeUid !== uid) {
          this.stop();
          this.state.next(INITIAL_STATE);
        }
        if (this.watchers > 0 && !this.unsubscribe) this.begin(uid);
      } else {
        this.stop();
        this.state.next(INITIAL_STATE);
      }
    });
  }

  watch(): Observable<AdminNotificationState> {
    return new Observable((subscriber) => {
      this.watchers += 1;
      const uid = this.currentUid();
      if (!this.unsubscribe && uid) this.begin(uid);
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
    const uid = this.currentUid();
    if (uid) this.begin(uid);
  }

  async markRead(notificationId: string): Promise<void> {
    const uid = this.currentUid();
    if (!uid || !isSafeNotificationResourceId(notificationId))
      throw new Error('notification-unavailable');
    const notification = this.state.value.data.find((item) => item.id === notificationId);
    if (
      !notification ||
      notification.recipientUid !== uid ||
      notification.read ||
      notification.malformed
    )
      throw new Error('notification-unavailable');
    try {
      await this.source.markRead(uid, notificationId);
    } catch {
      throw new Error('notification-update-failed');
    }
  }

  private currentUid(): string | null {
    const state = this.auth.currentState();
    return state.status === 'authenticated' ? (state.user?.uid ?? null) : null;
  }

  private begin(uid: string): void {
    this.state.next(INITIAL_STATE);
    this.activeUid = uid;
    const generation = ++this.generation;
    this.unsubscribe = this.source.listen(
      uid,
      (docs) => {
        if (generation !== this.generation || this.currentUid() !== uid) return;
        const data = docs.map((item) => mapAdminNotification(item.id, item.data()));
        this.state.next({
          loading: false,
          data,
          unreadCount: data.filter((item) => !item.read).length,
          error: null,
          limited: docs.length >= ADMIN_NOTIFICATION_LIMIT,
        });
      },
      (code) => {
        if (generation !== this.generation || this.currentUid() !== uid) return;
        this.state.next({
          loading: false,
          data: [],
          unreadCount: 0,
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
    this.activeUid = null;
  }
}
