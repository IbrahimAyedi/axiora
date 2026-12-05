import { Injectable, InjectionToken, OnDestroy, inject } from '@angular/core';
import { FunctionsError, httpsCallable } from 'firebase/functions';
import { BehaviorSubject, Observable, Subscription } from 'rxjs';

import { FIREBASE_FUNCTIONS } from '../firebase/firebase-client';
import { EvidenceReference } from '../models/constat-detail.model';
import { AuthService } from './auth.service';

export type EvidenceStatus =
  'idle' | 'loading' | 'success' | 'not-found' | 'denied' | 'unavailable' | 'unsupported';

export interface EvidenceState {
  readonly status: EvidenceStatus;
  readonly objectUrl: string | null;
  readonly contentType: string | null;
  readonly label: string | null;
  readonly scanId: string | null;
}

export interface EvidencePreviewState {
  readonly status: EvidenceStatus;
  readonly objectUrl: string | null;
}

export interface EvidenceResponse {
  readonly base64?: unknown;
  readonly contentType?: unknown;
}

export interface EvidenceCaller {
  read(data: { ownerUid: string; constatId: string; scanId: string; variant?: 'annotation' }): Promise<unknown>;
}

export interface EvidenceObjectUrls {
  create(blob: Blob): string;
  revoke(url: string): void;
}

const SAFE_ID = /^[A-Za-z0-9_.-]{1,128}$/;
const IMAGE_TYPES = new Set(['image/jpeg', 'image/png', 'image/webp']);
const MAX_BASE64_LENGTH = 11_184_812;
const INITIAL_STATE: EvidenceState = {
  status: 'idle',
  objectUrl: null,
  contentType: null,
  label: null,
  scanId: null,
};

export const EVIDENCE_CALLER = new InjectionToken<EvidenceCaller>('EVIDENCE_CALLER', {
  providedIn: 'root',
  factory: () => {
    const functions = inject(FIREBASE_FUNCTIONS);
    const callable = httpsCallable<
      { ownerUid: string; constatId: string; scanId: string },
      EvidenceResponse
    >(functions, 'readConstatEvidence');
    return { read: async (data) => (await callable(data)).data };
  },
});

export const EVIDENCE_OBJECT_URLS = new InjectionToken<EvidenceObjectUrls>('EVIDENCE_OBJECT_URLS', {
  providedIn: 'root',
  factory: () => ({
    create: (blob) => URL.createObjectURL(blob),
    revoke: (url) => URL.revokeObjectURL(url),
  }),
});

@Injectable({ providedIn: 'root' })
export class ConstatEvidenceService implements OnDestroy {
  private readonly caller = inject(EVIDENCE_CALLER);
  private readonly urls = inject(EVIDENCE_OBJECT_URLS);
  private readonly auth = inject(AuthService);
  private readonly state = new BehaviorSubject<EvidenceState>(INITIAL_STATE);
  private readonly authSubscription: Subscription;
  private readonly previewUrls = new Map<string, string>();
  private generation = 0;
  private activeUrl: string | null = null;

  constructor() {
    this.authSubscription = this.auth.state$.subscribe((authState) => {
      if (authState.status !== 'authenticated') this.clear();
    });
  }

  watch(): Observable<EvidenceState> {
    return this.state.asObservable();
  }

  async loadPreview(reference: EvidenceReference): Promise<EvidencePreviewState> {
    const cachedUrl = this.previewUrls.get(reference.scanId);
    if (cachedUrl) return { status: 'success', objectUrl: cachedUrl };

    const generation = this.generation;
    if (
      !SAFE_ID.test(reference.ownerUid) ||
      !SAFE_ID.test(reference.constatId) ||
      !SAFE_ID.test(reference.scanId)
    ) {
      return { status: 'not-found', objectUrl: null };
    }
    if (!IMAGE_TYPES.has(reference.contentType)) {
      return { status: 'unsupported', objectUrl: null };
    }
    try {
      const response = await this.readEvidence(reference);
      if (generation !== this.generation) return { status: 'unavailable', objectUrl: null };
      if (!IMAGE_TYPES.has(response.contentType)) {
        return { status: 'unsupported', objectUrl: null };
      }
      if (response.contentType !== reference.contentType || !validBase64(response.base64)) {
        return { status: 'unavailable', objectUrl: null };
      }
      const objectUrl = this.urls.create(
        new Blob([decodeBase64(response.base64)], { type: response.contentType }),
      );
      if (generation !== this.generation) {
        this.urls.revoke(objectUrl);
        return { status: 'unavailable', objectUrl: null };
      }
      this.previewUrls.set(reference.scanId, objectUrl);
      return { status: 'success', objectUrl };
    } catch (error) {
      return { status: mapEvidenceError(error), objectUrl: null };
    }
  }

  async load(reference: EvidenceReference): Promise<void> {
    this.release();
    const generation = ++this.generation;
    if (
      !SAFE_ID.test(reference.ownerUid) ||
      !SAFE_ID.test(reference.constatId) ||
      !SAFE_ID.test(reference.scanId)
    ) {
      this.state.next({
        ...INITIAL_STATE,
        status: 'not-found',
        label: reference.label,
        scanId: reference.scanId,
      });
      return;
    }
    if (!IMAGE_TYPES.has(reference.contentType)) {
      this.state.next({
        ...INITIAL_STATE,
        status: 'unsupported',
        label: reference.label,
        scanId: reference.scanId,
      });
      return;
    }
    const previewUrl = reference.variant ? undefined : this.previewUrls.get(reference.scanId);
    if (previewUrl) {
      this.state.next({
        status: 'success',
        objectUrl: previewUrl,
        contentType: reference.contentType,
        label: reference.label,
        scanId: reference.scanId,
      });
      return;
    }
    this.state.next({
      status: 'loading',
      objectUrl: null,
      contentType: reference.contentType,
      label: reference.label,
      scanId: reference.scanId,
    });
    try {
      const response = await this.readEvidence(reference);
      if (generation !== this.generation) return;
      const responseContentType =
        typeof response.contentType === 'string' ? response.contentType : '';
      if (!IMAGE_TYPES.has(responseContentType)) {
        this.state.next({
          ...INITIAL_STATE,
          status: 'unsupported',
          label: reference.label,
          scanId: reference.scanId,
        });
        return;
      }
      if (responseContentType !== reference.contentType || !validBase64(response.base64)) {
        this.state.next({
          ...INITIAL_STATE,
          status: 'unavailable',
          label: reference.label,
          scanId: reference.scanId,
        });
        return;
      }
      const bytes = decodeBase64(response.base64);
      const blob = new Blob([bytes], { type: responseContentType });
      const objectUrl = this.urls.create(blob);
      if (generation !== this.generation) {
        this.urls.revoke(objectUrl);
        return;
      }
      this.activeUrl = objectUrl;
      this.state.next({
        status: 'success',
        objectUrl,
        contentType: responseContentType,
        label: reference.label,
        scanId: reference.scanId,
      });
    } catch (error) {
      if (generation !== this.generation) return;
      this.state.next({
        ...INITIAL_STATE,
        status: mapEvidenceError(error),
        label: reference.label,
        scanId: reference.scanId,
      });
    }
  }

  clear(): void {
    this.generation += 1;
    this.release();
    for (const url of this.previewUrls.values()) this.urls.revoke(url);
    this.previewUrls.clear();
    this.state.next(INITIAL_STATE);
  }

  ngOnDestroy(): void {
    this.clear();
    this.authSubscription.unsubscribe();
    this.state.complete();
  }

  private release(): void {
    if (this.activeUrl) this.urls.revoke(this.activeUrl);
    this.activeUrl = null;
  }

  private async readEvidence(
    reference: EvidenceReference,
  ): Promise<EvidenceResponse & { contentType: string }> {
    const response = (await this.caller.read({
      ownerUid: reference.ownerUid,
      constatId: reference.constatId,
      scanId: reference.scanId,
      ...(reference.variant ? { variant: reference.variant } : {}),
    })) as EvidenceResponse;
    const contentType = typeof response.contentType === 'string' ? response.contentType : '';
    return { base64: response.base64, contentType };
  }
}

function validBase64(value: unknown): value is string {
  return (
    typeof value === 'string' &&
    value.length > 0 &&
    value.length <= MAX_BASE64_LENGTH &&
    value.length % 4 === 0 &&
    /^[A-Za-z0-9+/]+={0,2}$/.test(value)
  );
}

function decodeBase64(value: string): Uint8Array<ArrayBuffer> {
  const binary = atob(value);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return bytes;
}

export function mapEvidenceError(
  error: unknown,
): Exclude<EvidenceStatus, 'idle' | 'loading' | 'success' | 'unsupported'> {
  const code = String((error as Partial<FunctionsError>)?.code ?? '').replace(/^functions\//, '');
  if (code === 'permission-denied' || code === 'unauthenticated') return 'denied';
  if (code === 'not-found' || code === 'invalid-argument') return 'not-found';
  return 'unavailable';
}
