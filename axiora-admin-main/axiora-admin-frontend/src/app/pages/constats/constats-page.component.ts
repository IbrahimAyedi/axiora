import { CommonModule } from '@angular/common';
import { ChangeDetectorRef, Component, OnDestroy, OnInit, inject } from '@angular/core';
import { FormBuilder, ReactiveFormsModule } from '@angular/forms';
import { ActivatedRoute, Router } from '@angular/router';
import { Subscription } from 'rxjs';

import { ApprovedConstatView } from '../../core/models/approved-constat.model';
import { ConstatDetailView, EvidenceReference } from '../../core/models/constat-detail.model';
import {
  ApprovedConstatQueueService,
  QueueErrorKind,
} from '../../core/services/approved-constat-queue.service';
import { FastifyAdminSession } from '../../core/services/fastify-admin.providers';
import { AuthService } from '../../core/services/auth.service';
import { ConstatDetailService, DetailState } from '../../core/services/constat-detail.service';
import {
  ConstatEvidenceService,
  EvidencePreviewState,
  EvidenceState,
} from '../../core/services/constat-evidence.service';
import {
  AdminDecisionClientError,
  AdminDecisionService,
  AdminDecisionState,
  isAdminDecisionEligible,
} from '../../core/services/admin-decision.service';

@Component({
  selector: 'app-constats-page',
  standalone: true,
  imports: [CommonModule, ReactiveFormsModule],
  templateUrl: './constats-page.component.html',
  styleUrl: './constats-page.component.scss',
})
export class ConstatsPageComponent implements OnInit, OnDestroy {
  private readonly fb = inject(FormBuilder);
  private readonly fastifyMode = inject(AuthService) instanceof FastifyAdminSession;
  private readonly queue = inject(ApprovedConstatQueueService);
  private readonly detailService = inject(ConstatDetailService);
  private readonly evidenceService = inject(ConstatEvidenceService);
  private readonly decisionService = inject(AdminDecisionService);
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);
  private readonly cdr = inject(ChangeDetectorRef);
  private readonly subscriptions = new Subscription();

  loading = true;
  error: QueueErrorKind | null = null;
  limited = false;
  constats: readonly ApprovedConstatView[] = [];
  selectedId: string | null = null;
  selectedOwner: string | null = null;
  currentPage = 1;
  readonly pageSize = 8;
  readonly filtersForm = this.fb.nonNullable.group({ search: '', reviewStatus: '' });
  detailState: DetailState = { status: 'idle', data: null };
  evidenceState: EvidenceState = {
    status: 'idle',
    objectUrl: null,
    contentType: null,
    label: null,
    scanId: null,
  };
  readonly evidencePreviews = new Map<string, EvidencePreviewState>();
  decisionState: AdminDecisionState = { status: 'idle', result: null };
  decisionDialog: 'approve' | 'reject' | null = null;
  rejectComment = '';
  rejectValidation = false;
  decisionError: string | null = null;
  private detailKey: string | null = null;
  private selectedEvidence: EvidenceReference | null = null;

  ngOnInit(): void {
    this.subscriptions.add(
      this.route.paramMap.subscribe((params) => {
        const nextId = params.get('constatId');
        const nextOwner = params.get('ownerUid');
        if (nextId !== this.selectedId || nextOwner !== this.selectedOwner) {
          this.detailKey = null;
          this.detailService.clear();
          this.evidenceService.clear();
          this.selectedEvidence = null;
          this.evidencePreviews.clear();
          this.resetDecisionUi();
        }
        this.selectedId = nextId;
        this.selectedOwner = nextOwner;
        this.syncDetail();
        this.cdr.markForCheck();
      }),
    );
    this.subscriptions.add(
      this.queue.watch().subscribe((state) => {
        this.loading = state.loading;
        this.error = state.error;
        this.limited = state.limited;
        this.constats = state.data;
        this.syncDetail();
        this.cdr.markForCheck();
      }),
    );
    this.subscriptions.add(
      this.detailService.watch().subscribe((state) => {
        this.detailState = state;
        if (state.data) void this.loadEvidencePreviews(state.data.evidence);
        this.cdr.markForCheck();
      }),
    );
    this.subscriptions.add(
      this.evidenceService.watch().subscribe((state) => {
        this.evidenceState = state;
        this.cdr.markForCheck();
      }),
    );
    this.subscriptions.add(
      this.decisionService.watch().subscribe((state) => {
        this.decisionState = state;
        if (state.status === 'idle') {
          this.decisionDialog = null;
          this.rejectComment = '';
          this.rejectValidation = false;
          this.decisionError = null;
        }
        this.cdr.markForCheck();
      }),
    );
  }

  ngOnDestroy(): void {
    this.detailService.clear();
    this.evidenceService.clear();
    this.decisionService.clear();
    this.subscriptions.unsubscribe();
  }

  get selectedConstat(): ApprovedConstatView | null {
    const matches = this.constats.filter((item) => item.id === this.selectedId &&
      (!this.selectedOwner || item.ownerUid === this.selectedOwner));
    return matches.length === 1 ? matches[0] : null;
  }

  filteredConstats(): readonly ApprovedConstatView[] {
    const { search, reviewStatus } = this.filtersForm.getRawValue();
    const needle = search.trim().toLocaleLowerCase('fr');
    return this.constats.filter((item) => {
      const searchable = [
        item.referenceNumber,
        item.id,
        item.partyAName,
        item.partyBName,
        item.partyAVehicle,
        item.partyBVehicle,
      ]
        .filter((value): value is string => value !== null)
        .join(' ')
        .toLocaleLowerCase('fr');
      return (
        (!reviewStatus || item.adminReviewStatus === reviewStatus) &&
        (!needle || searchable.includes(needle))
      );
    });
  }

  paginatedConstats(): readonly ApprovedConstatView[] {
    const start = (this.currentPage - 1) * this.pageSize;
    return this.filteredConstats().slice(start, start + this.pageSize);
  }

  totalPages(): number {
    return Math.max(1, Math.ceil(this.filteredConstats().length / this.pageSize));
  }
  applyFilters(): void {
    this.currentPage = 1;
  }
  resetFilters(): void {
    this.filtersForm.reset({ search: '', reviewStatus: '' });
    this.currentPage = 1;
  }
  setPage(page: number): void {
    this.currentPage = Math.min(Math.max(page, 1), this.totalPages());
  }
  selectConstat(id: string, ownerUid: string | null): void {
    const params = this.fastifyMode && ownerUid ? [ownerUid, id] : [id];
    void this.router.navigate(['/app/constats', ...params]);
  }
  closeDetail(): void {
    void this.router.navigate(['/app/constats']);
  }
  retry(): void {
    this.queue.retry();
  }

  retryDetail(): void {
    this.detailKey = null;
    this.syncDetail();
  }

  openEvidence(reference: EvidenceReference): void {
    this.selectedEvidence = reference;
    void this.evidenceService.load(reference);
  }

  openAnnotation(reference: EvidenceReference): void {
    this.openEvidence({
      ...reference,
      contentType: 'image/jpeg',
      label: reference.label + ' — image annotée',
      variant: 'annotation',
    });
  }

  closeEvidence(): void {
    this.selectedEvidence = null;
    this.evidenceService.clear();
  }

  previewFor(scanId: string): EvidencePreviewState {
    return this.evidencePreviews.get(scanId) ?? { status: 'loading', objectUrl: null };
  }

  retryEvidence(): void {
    if (this.selectedEvidence) void this.evidenceService.load(this.selectedEvidence);
  }

  get canDecide(): boolean {
    return isAdminDecisionEligible(this.detail);
  }

  openApproveDialog(): void {
    if (!this.canDecide || this.decisionState.status === 'submitting') return;
    this.decisionService.clear();
    this.decisionDialog = 'approve';
  }

  openRejectDialog(): void {
    if (!this.canDecide || this.decisionState.status === 'submitting') return;
    this.decisionService.clear();
    this.rejectComment = '';
    this.rejectValidation = false;
    this.decisionDialog = 'reject';
  }

  setRejectComment(event: Event): void {
    this.rejectComment = (event.target as HTMLTextAreaElement).value;
    if (this.rejectComment.trim()) this.rejectValidation = false;
  }

  cancelDecision(): void {
    if (this.decisionState.status === 'submitting') return;
    this.resetDecisionUi();
  }

  confirmDecision(): void {
    const id = this.detail?.id;
    if (!id || !this.canDecide || this.decisionState.status === 'submitting') return;
    if (this.decisionDialog === 'reject' && !this.rejectComment.trim()) {
      this.rejectValidation = true;
      return;
    }
    if (!this.decisionDialog) return;

    this.decisionError = null;
    const operation =
      this.decisionDialog === 'approve'
        ? this.decisionService.approve(id, this.detail?.ownerUid)
        : this.decisionService.reject(id, this.rejectComment, this.detail?.ownerUid);
    void operation
      .then(() => {
        this.decisionDialog = null;
        this.rejectComment = '';
        this.rejectValidation = false;
        this.refreshAfterDecision();
      })
      .catch((error: unknown) => {
        const safeError =
          error instanceof AdminDecisionClientError
            ? error
            : new AdminDecisionClientError(
                'unavailable',
                'Le service de décision est momentanément indisponible.',
              );
        this.decisionError = safeError.message;
        if (['conflict', 'stale', 'not-found'].includes(safeError.kind)) {
          this.refreshAfterDecision();
        }
        this.cdr.markForCheck();
      });
  }

  get detail(): ConstatDetailView | null {
    return this.detailState.data;
  }

  scanTypeLabel(value: string): string {
    return (
      {
        insurance: 'Attestation d\u2019assurance',
        carte_grise: 'Carte grise',
        driver_license: 'Permis de conduire',
        vehicle_photo: 'Photo du véhicule',
      }[value] ?? 'Document scanné'
    );
  }

  yesNo(value: boolean | null): string {
    return value === null ? 'Non renseigné' : value ? 'Oui' : 'Non';
  }

  reviewLabel(status: ApprovedConstatView['adminReviewStatus']): string {
    return {
      pending: 'En attente',
      approved: 'Approuvé',
      rejected: 'Rejeté',
      unknown: 'Statut inconnu',
    }[status];
  }

  dateLabel(value: Date | null): string {
    return value
      ? new Intl.DateTimeFormat('fr-TN', { dateStyle: 'medium', timeStyle: 'short' }).format(value)
      : 'Non renseignée';
  }

  private syncDetail(): void {
    const mirror = this.selectedConstat;
    if (!this.selectedId || !mirror || !mirror.ownerUid) return;
    const key = [
      mirror.ownerUid,
      mirror.id,
      mirror.sourceMasterPath ?? '',
      mirror.adminReviewStatus,
      mirror.adminReviewedAt?.toISOString() ?? '',
    ].join(':');
    if (key === this.detailKey) return;
    this.detailKey = key;
    void this.detailService.load(mirror.ownerUid, mirror.id, mirror.sourceMasterPath);
  }

  private async loadEvidencePreviews(references: readonly EvidenceReference[]): Promise<void> {
    await Promise.all(
      references.map(async (reference) => {
        if (this.evidencePreviews.has(reference.scanId)) return;
        this.evidencePreviews.set(reference.scanId, { status: 'loading', objectUrl: null });
        this.cdr.markForCheck();
        const preview = await this.evidenceService.loadPreview(reference);
        this.evidencePreviews.set(reference.scanId, preview);
        this.cdr.markForCheck();
      }),
    );
  }

  private refreshAfterDecision(): void {
    this.queue.retry();
    this.detailKey = null;
    this.syncDetail();
  }

  private resetDecisionUi(): void {
    this.decisionService.clear();
    this.decisionDialog = null;
    this.rejectComment = '';
    this.rejectValidation = false;
    this.decisionError = null;
  }
}
