import { CommonModule } from '@angular/common';
import { ChangeDetectorRef, Component, OnDestroy, OnInit, inject } from '@angular/core';
import { FormBuilder, ReactiveFormsModule } from '@angular/forms';
import { ActivatedRoute, Router } from '@angular/router';
import { Subscription } from 'rxjs';

import {
  InsuranceChangeRequestView,
  InsuranceChangeStatus,
} from '../../core/models/insurance-change-request.model';
import {
  InsuranceChangeQueueService,
  InsuranceQueueError,
} from '../../core/services/insurance-change-queue.service';
import {
  InsuranceChangeReviewService,
  InsuranceReviewClientError,
  InsuranceReviewState,
  isInsuranceReviewEligible,
} from '../../core/services/insurance-change-review.service';

@Component({
  selector: 'app-insurance-page',
  standalone: true,
  imports: [CommonModule, ReactiveFormsModule],
  templateUrl: './insurance-page.component.html',
  styleUrl: './insurance-page.component.scss',
})
export class InsurancePageComponent implements OnInit, OnDestroy {
  private readonly fb = inject(FormBuilder);
  private readonly queue = inject(InsuranceChangeQueueService);
  private readonly review = inject(InsuranceChangeReviewService);
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);
  private readonly cdr = inject(ChangeDetectorRef);
  private readonly subscriptions = new Subscription();

  loading = true;
  error: InsuranceQueueError | null = null;
  limited = false;
  requests: readonly InsuranceChangeRequestView[] = [];
  selectedId: string | null = null;
  currentPage = 1;
  readonly pageSize = 8;
  readonly filtersForm = this.fb.nonNullable.group({ search: '', status: '' });
  reviewState: InsuranceReviewState = { status: 'idle', result: null };
  reviewDialog: 'approve' | 'reject' | null = null;
  rejectComment = '';
  rejectValidation = false;
  reviewError: string | null = null;

  ngOnInit(): void {
    this.subscriptions.add(
      this.route.paramMap.subscribe((params) => {
        const id = params.get('requestId');
        if (id !== this.selectedId) this.resetReviewUi();
        this.selectedId = id;
        this.cdr.markForCheck();
      }),
    );
    this.subscriptions.add(
      this.queue.watch().subscribe((state) => {
        this.loading = state.loading;
        this.error = state.error;
        this.limited = state.limited;
        this.requests = state.data;
        this.cdr.markForCheck();
      }),
    );
    this.subscriptions.add(
      this.review.watch().subscribe((state) => {
        this.reviewState = state;
        if (state.status === 'idle') {
          this.reviewDialog = null;
          this.rejectComment = '';
          this.rejectValidation = false;
          this.reviewError = null;
        }
        this.cdr.markForCheck();
      }),
    );
  }

  ngOnDestroy(): void {
    this.review.clear();
    this.subscriptions.unsubscribe();
  }

  get selectedRequest(): InsuranceChangeRequestView | null {
    return this.requests.find((request) => request.id === this.selectedId) ?? null;
  }

  get canReview(): boolean {
    return isInsuranceReviewEligible(this.selectedRequest);
  }

  filteredRequests(): readonly InsuranceChangeRequestView[] {
    const { search, status } = this.filtersForm.getRawValue();
    const needle = search.trim().toLocaleLowerCase('fr');
    return this.requests.filter((request) => {
      const searchable = [
        request.id,
        request.userId,
        request.userEmail,
        request.userFullName,
        request.oldInsuranceNumber,
        request.requestedInsuranceNumber,
      ]
        .filter((value): value is string => value !== null)
        .join(' ')
        .toLocaleLowerCase('fr');
      return (!status || request.status === status) && (!needle || searchable.includes(needle));
    });
  }

  paginatedRequests(): readonly InsuranceChangeRequestView[] {
    const start = (this.currentPage - 1) * this.pageSize;
    return this.filteredRequests().slice(start, start + this.pageSize);
  }

  totalPages(): number {
    return Math.max(1, Math.ceil(this.filteredRequests().length / this.pageSize));
  }

  applyFilters(): void {
    this.currentPage = 1;
  }

  resetFilters(): void {
    this.filtersForm.reset({ search: '', status: '' });
    this.currentPage = 1;
  }

  setPage(page: number): void {
    this.currentPage = Math.min(Math.max(page, 1), this.totalPages());
  }

  selectRequest(id: string): void {
    void this.router.navigate(['/app/insurance', id]);
  }

  closeDetail(): void {
    void this.router.navigate(['/app/insurance']);
  }

  retry(): void {
    this.queue.retry();
  }

  openApproveDialog(): void {
    if (!this.canReview || this.reviewState.status === 'submitting') return;
    this.review.clear();
    this.reviewDialog = 'approve';
  }

  openRejectDialog(): void {
    if (!this.canReview || this.reviewState.status === 'submitting') return;
    this.review.clear();
    this.rejectComment = '';
    this.rejectValidation = false;
    this.reviewDialog = 'reject';
  }

  setRejectComment(event: Event): void {
    this.rejectComment = (event.target as HTMLTextAreaElement).value;
    if (this.rejectComment.trim()) this.rejectValidation = false;
  }

  cancelReview(): void {
    if (this.reviewState.status === 'submitting') return;
    this.resetReviewUi();
  }

  confirmReview(): void {
    const request = this.selectedRequest;
    if (!request || !this.canReview || this.reviewState.status === 'submitting') return;
    if (this.reviewDialog === 'reject' && !this.rejectComment.trim()) {
      this.rejectValidation = true;
      return;
    }
    if (!this.reviewDialog) return;

    this.reviewError = null;
    const operation =
      this.reviewDialog === 'approve'
        ? this.review.approve(request.id)
        : this.review.reject(request.id, this.rejectComment);
    void operation
      .then(() => {
        this.reviewDialog = null;
        this.rejectComment = '';
        this.rejectValidation = false;
        this.queue.retry();
      })
      .catch((error: unknown) => {
        const safeError =
          error instanceof InsuranceReviewClientError
            ? error
            : new InsuranceReviewClientError(
                'unavailable',
                'Le service de révision est momentanément indisponible.',
              );
        this.reviewError = safeError.message;
        if (['stale', 'conflict', 'not-found'].includes(safeError.kind)) this.queue.retry();
        this.cdr.markForCheck();
      });
  }

  statusLabel(status: InsuranceChangeStatus): string {
    return {
      pending: 'En attente',
      approved: 'Approuvée',
      rejected: 'Rejetée',
      unknown: 'Statut inconnu',
    }[status];
  }

  dateLabel(value: Date | null): string {
    return value
      ? new Intl.DateTimeFormat('fr-TN', { dateStyle: 'medium', timeStyle: 'short' }).format(value)
      : 'Non renseignée';
  }

  private resetReviewUi(): void {
    this.review.clear();
    this.reviewDialog = null;
    this.rejectComment = '';
    this.rejectValidation = false;
    this.reviewError = null;
  }
}
