import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it, vi } from 'vitest';

import { EvidenceReference } from '../models/constat-detail.model';
import { AdminAuthState, AuthService } from './auth.service';
import {
  ConstatEvidenceService,
  EVIDENCE_CALLER,
  EVIDENCE_OBJECT_URLS,
  EvidenceCaller,
  mapEvidenceError,
} from './constat-evidence.service';

const PNG =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a5YkAAAAASUVORK5CYII=';
const ADMIN: AdminAuthState = {
  status: 'authenticated',
  user: { uid: 'admin', email: 'admin@example.test', displayName: 'Admin', role: 'admin' },
  message: null,
};
const REFERENCE: EvidenceReference = {
  ownerUid: 'owner',
  constatId: 'constat',
  scanId: 'photo-1',
  label: 'Avant du véhicule',
  contentType: 'image/png',
  status: 'completed',
};

describe('ConstatEvidenceService', () => {
  let authState: BehaviorSubject<AdminAuthState>;
  let read: ReturnType<typeof vi.fn<EvidenceCaller['read']>>;
  let create: ReturnType<typeof vi.fn>;
  let revoke: ReturnType<typeof vi.fn>;
  let service: ConstatEvidenceService;

  beforeEach(() => {
    authState = new BehaviorSubject(ADMIN);
    read = vi.fn(async () => ({ base64: PNG, contentType: 'image/png' }));
    create = vi.fn(() => 'blob:synthetic-evidence');
    revoke = vi.fn();
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: EVIDENCE_CALLER, useValue: { read } },
        { provide: EVIDENCE_OBJECT_URLS, useValue: { create, revoke } },
        { provide: AuthService, useValue: { state$: authState.asObservable() } },
      ],
    });
    service = TestBed.inject(ConstatEvidenceService);
  });

  it('maps the canonical callable request and creates an in-memory image Blob', async () => {
    let latest = service['state'].value;
    service.watch().subscribe((state) => (latest = state));
    await service.load(REFERENCE);

    expect(read).toHaveBeenCalledWith({
      ownerUid: 'owner',
      constatId: 'constat',
      scanId: 'photo-1',
    });
    expect(create).toHaveBeenCalledOnce();
    const blob = create.mock.calls[0][0] as Blob;
    expect(blob.type).toBe('image/png');
    expect(blob.size).toBeGreaterThan(0);
    expect(latest).toMatchObject({ status: 'success', objectUrl: 'blob:synthetic-evidence' });
  });

  it('loads secure in-memory previews and reuses them when opening the viewer', async () => {
    const preview = await service.loadPreview(REFERENCE);
    expect(preview).toMatchObject({ status: 'success', objectUrl: 'blob:synthetic-evidence' });
    expect(read).toHaveBeenCalledOnce();

    await service.load(REFERENCE);
    expect(read).toHaveBeenCalledOnce();
    expect(service['state'].value.objectUrl).toBe('blob:synthetic-evidence');
  });

  it('revokes the previous object URL when evidence or constat changes', async () => {
    create.mockReturnValueOnce('blob:first').mockReturnValueOnce('blob:second');
    await service.load(REFERENCE);
    await service.load({ ...REFERENCE, constatId: 'other-constat', scanId: 'photo-2' });
    expect(revoke).toHaveBeenCalledWith('blob:first');

    service.clear();
    expect(revoke).toHaveBeenCalledWith('blob:second');
  });

  it('clears loaded private evidence on logout', async () => {
    await service.load(REFERENCE);
    authState.next({ status: 'unauthenticated', user: null, message: null });
    expect(revoke).toHaveBeenCalledWith('blob:synthetic-evidence');
    let latest = service['state'].value;
    service
      .watch()
      .subscribe((state) => (latest = state))
      .unsubscribe();
    expect(latest.status).toBe('idle');
  });

  it('rejects unsupported or mismatched MIME values without creating a URL', async () => {
    read.mockResolvedValueOnce({ base64: PNG, contentType: 'application/pdf' });
    await service.load(REFERENCE);
    expect(create).not.toHaveBeenCalled();
    expect(service['state'].value.status).toBe('unsupported');

    read.mockResolvedValueOnce({ base64: PNG, contentType: 'image/jpeg' });
    await service.load(REFERENCE);
    expect(service['state'].value.status).toBe('unavailable');
  });

  it('maps callable failures without exposing raw messages', async () => {
    read.mockRejectedValueOnce({ code: 'functions/permission-denied', message: 'private path' });
    await service.load(REFERENCE);
    expect(service['state'].value.status).toBe('denied');
    expect(mapEvidenceError({ code: 'functions/not-found' })).toBe('not-found');
    expect(mapEvidenceError({ code: 'functions/failed-precondition' })).toBe('unavailable');
  });

  it('offers no upload, write, public URL, or arbitrary storage-path operation', () => {
    const operations = Object.getOwnPropertyNames(ConstatEvidenceService.prototype);
    for (const forbidden of ['upload', 'write', 'save', 'storagePath', 'downloadUrl']) {
      expect(operations).not.toContain(forbidden);
    }
  });
});
