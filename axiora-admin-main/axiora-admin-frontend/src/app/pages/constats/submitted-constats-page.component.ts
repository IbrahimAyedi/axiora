import { CommonModule } from '@angular/common';
import { Router } from '@angular/router';
import { Component, inject, signal } from '@angular/core';
import { FastifyAdminSession } from '../../core/services/fastify-admin.providers';
import { ConstatDetailService } from '../../core/services/constat-detail.service';
import { ConstatEvidenceService } from '../../core/services/constat-evidence.service';

type Submitted = { owner_uid: string; id: string; approval_status: string; reference_number: string | null; submitted_at: string;
  coverage_at_accident?: string | null };
const partyStatus: Record<string, string> = {
  none: 'En attente d’identification de la partie B',
  pending: 'En attente de confirmation B',
  accepted: 'Confirmé par B',
  rejected: 'Refusé par B',
  correction: 'Correction demandée'
};

@Component({
  standalone: true,
  imports: [CommonModule],
  template: `
    <h1>Constats soumis</h1>
    <button type="button" (click)="load()" [disabled]="loading()">Actualiser</button>
    @if (loading()) { <p role="status">Chargement…</p> }
    @if (failed()) { <p role="alert">La liste est indisponible.</p> }
    @for (row of rows(); track row.owner_uid + '/' + row.id) {
      <p><button type="button" (click)="open(row)">{{ row.reference_number || row.id }}</button>
        {{ statusLabel(row.approval_status) }} · {{ row.submitted_at | date:'short' }}
        @if (row.coverage_at_accident === 'expired' || row.coverage_at_accident === 'not_started') {
          <strong> · Hors période déclarée de couverture</strong>
        }
      </p>
    } @empty {
      @if (!loading() && !failed()) { <p>Aucun constat soumis.</p> }
    }
    @if (detail.watch() | async; as state) {
      @if (state.status === 'loading') { <p role="status">Chargement du constat…</p> }
      @if (state.status !== 'idle' && state.status !== 'success' && state.status !== 'loading') {
        <p role="alert">Le constat est indisponible.</p>
      }
      @if (state.data; as data) {
        <h2>{{ data.referenceNumber || data.id }}</h2>
        <p>{{ statusLabel(data.approvalStatus) }}</p>
        <p>{{ data.accidentLocation }}</p><p>{{ data.accidentDescription }}</p>
        @for (proof of data.evidence; track proof.scanId) {
          <button type="button" (click)="evidence.load(proof)">Ouvrir {{ proof.scanId }}</button>
        }
      }
    }
    @if (evidence.watch() | async; as result) {
      @if (result.objectUrl) { <img [src]="result.objectUrl" alt="Preuve du constat" style="max-width:100%"> }
      @if (result.status === 'loading') { <p role="status">Chargement de la preuve…</p> }
      @if (result.status !== 'idle' && result.status !== 'loading' && !result.objectUrl) {
        <p role="alert">La preuve est indisponible.</p>
      }
    }
  `
})
export class SubmittedConstatsPageComponent {
  private readonly session = inject(FastifyAdminSession);
  private readonly router = inject(Router);
  readonly detail = inject(ConstatDetailService);
  readonly evidence = inject(ConstatEvidenceService);
  readonly rows = signal<Submitted[]>([]);
  readonly loading = signal(false);
  readonly failed = signal(false);
  private generation = 0;

  statusLabel(status: string | null | undefined) {
    return status ? partyStatus[status] ?? status : '';
  }

  ngOnInit() { void this.load(); }
  ngOnDestroy() {
    this.generation++;
    this.detail.clear();
    this.evidence.clear();
  }

  async load() {
    const generation = ++this.generation;
    this.loading.set(true);
    this.failed.set(false);
    try {
      const result = await this.session.request('/admin/submitted');
      if (!Array.isArray(result?.data)) throw new Error('Invalid submitted queue');
      if (generation === this.generation) this.rows.set(result.data);
    } catch {
      if (generation === this.generation) {
        this.rows.set([]);
        this.failed.set(true);
      }
    } finally {
      if (generation === this.generation) this.loading.set(false);
    }
  }

  open(row: Submitted) {
    if (row.approval_status === 'accepted') {
      void this.router.navigate(['/app/constats', row.owner_uid, row.id]);
      return;
    }
    this.evidence.clear();
    void this.detail.load(row.owner_uid, row.id, `users/${row.owner_uid}/constats/${row.id}`);
  }
}
