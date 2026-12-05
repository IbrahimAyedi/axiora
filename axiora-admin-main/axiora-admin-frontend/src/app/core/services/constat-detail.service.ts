import { Injectable, InjectionToken, inject } from '@angular/core';
import { doc, getDoc } from 'firebase/firestore';
import { BehaviorSubject, Observable } from 'rxjs';

import { FIRESTORE } from '../firebase/firebase-client';
import { ConstatDetailView, mapConstatDetail } from '../models/constat-detail.model';
import { AuthService } from './auth.service';

export type DetailErrorKind = 'not-found' | 'permission-denied' | 'unavailable';

export interface DetailState {
  readonly status: 'idle' | 'loading' | 'success' | DetailErrorKind;
  readonly data: ConstatDetailView | null;
}

export interface DetailSourceResult {
  readonly master: unknown;
  readonly scans: readonly unknown[];
}

export interface DetailSource {
  read(ownerUid: string, constatId: string): Promise<DetailSourceResult | null>;
}

const SAFE_ID = /^[A-Za-z0-9_.-]{1,128}$/;
const INITIAL_STATE: DetailState = { status: 'idle', data: null };

export const CONSTAT_DETAIL_SOURCE = new InjectionToken<DetailSource>('CONSTAT_DETAIL_SOURCE', {
  providedIn: 'root',
  factory: () => {
    const firestore = inject(FIRESTORE);
    return {
      async read(ownerUid, constatId) {
        const masterSnapshot = await getDoc(
          doc(firestore, 'users', ownerUid, 'constats', constatId),
        );
        if (!masterSnapshot.exists()) return null;
        const master = masterSnapshot.data();
        const ids = new Set<string>();
        for (const field of ['photoScanIds', 'supportingDocumentScanIds']) {
          const value = master[field];
          if (!Array.isArray(value)) continue;
          for (const id of value) if (typeof id === 'string' && SAFE_ID.test(id)) ids.add(id);
        }
        const scans = await Promise.all(
          [...ids].map(async (scanId) => {
            const snapshot = await getDoc(doc(firestore, 'users', ownerUid, 'scans', scanId));
            return snapshot.exists() ? { id: snapshot.id, ...snapshot.data() } : null;
          }),
        );
        return { master, scans: scans.filter((scan) => scan !== null) };
      },
    };
  },
});

@Injectable({ providedIn: 'root' })
export class ConstatDetailService {
  private readonly source = inject(CONSTAT_DETAIL_SOURCE);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<DetailState>(INITIAL_STATE);
  private generation = 0;

  constructor() {
    this.auth.state$.subscribe((authState) => {
      if (authState.status !== 'authenticated') this.clear();
    });
  }

  watch(): Observable<DetailState> {
    return this.state.asObservable();
  }

  async load(ownerUid: string, constatId: string, sourceMasterPath: string | null): Promise<void> {
    this.clear();
    const generation = this.generation;
    if (
      !SAFE_ID.test(ownerUid) ||
      !SAFE_ID.test(constatId) ||
      sourceMasterPath !== `users/${ownerUid}/constats/${constatId}`
    ) {
      this.state.next({ status: 'not-found', data: null });
      return;
    }
    this.state.next({ status: 'loading', data: null });
    try {
      const result = await this.source.read(ownerUid, constatId);
      if (generation !== this.generation) return;
      if (!result) {
        this.state.next({ status: 'not-found', data: null });
        return;
      }
      const detail = mapConstatDetail(constatId, result.master, result.scans);
      if (!detail || detail.ownerUid !== ownerUid) {
        this.state.next({ status: 'not-found', data: null });
        return;
      }
      this.state.next({ status: 'success', data: detail });
    } catch (error) {
      if (generation !== this.generation) return;
      const code = (error as { code?: unknown })?.code;
      this.state.next({
        status: code === 'permission-denied' ? 'permission-denied' : 'unavailable',
        data: null,
      });
    }
  }

  clear(): void {
    this.generation += 1;
    this.state.next(INITIAL_STATE);
  }
}
