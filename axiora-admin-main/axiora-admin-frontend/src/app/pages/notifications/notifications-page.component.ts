import { CommonModule } from '@angular/common';
import { ChangeDetectorRef, Component, OnDestroy, OnInit, inject } from '@angular/core';
import { FormBuilder, ReactiveFormsModule } from '@angular/forms';
import { Router } from '@angular/router';
import { Subscription } from 'rxjs';

import {
  AdminNotificationType,
  AdminNotificationView,
  notificationRoute,
} from '../../core/models/admin-notification.model';
import {
  AdminNotificationError,
  AdminNotificationService,
} from '../../core/services/admin-notification.service';

@Component({
  selector: 'app-notifications-page',
  standalone: true,
  imports: [CommonModule, ReactiveFormsModule],
  templateUrl: './notifications-page.component.html',
  styleUrl: './notifications-page.component.scss',
})
export class NotificationsPageComponent implements OnInit, OnDestroy {
  private readonly notifications = inject(AdminNotificationService);
  private readonly router = inject(Router);
  private readonly fb = inject(FormBuilder);
  private readonly cdr = inject(ChangeDetectorRef);
  private readonly subscription = new Subscription();
  loading = true;
  error: AdminNotificationError | null = null;
  actionError = '';
  limited = false;
  unreadCount = 0;
  items: readonly AdminNotificationView[] = [];
  currentPage = 1;
  readonly pageSize = 10;
  readonly filtersForm = this.fb.nonNullable.group({ search: '', state: '' });

  ngOnInit(): void {
    this.subscription.add(
      this.notifications.watch().subscribe((state) => {
        this.loading = state.loading;
        this.error = state.error;
        this.limited = state.limited;
        this.unreadCount = state.unreadCount;
        this.items = state.data;
        this.cdr.markForCheck();
      }),
    );
  }
  ngOnDestroy(): void {
    this.subscription.unsubscribe();
  }
  filteredItems(): readonly AdminNotificationView[] {
    const { search, state } = this.filtersForm.getRawValue();
    const needle = search.trim().toLocaleLowerCase('fr');
    return this.items.filter((item) => {
      const searchable = [
        item.title,
        item.message,
        item.rawType,
        item.constatId,
        item.insuranceRequestId,
      ]
        .filter(Boolean)
        .join(' ')
        .toLocaleLowerCase('fr');
      return (
        (!state || (state === 'unread' ? !item.read : item.read)) &&
        (!needle || searchable.includes(needle))
      );
    });
  }
  paginatedItems(): readonly AdminNotificationView[] {
    const start = (this.currentPage - 1) * this.pageSize;
    return this.filteredItems().slice(start, start + this.pageSize);
  }
  totalPages(): number {
    return Math.max(1, Math.ceil(this.filteredItems().length / this.pageSize));
  }
  applyFilters(): void {
    this.currentPage = 1;
  }
  resetFilters(): void {
    this.filtersForm.reset({ search: '', state: '' });
    this.currentPage = 1;
  }
  setPage(page: number): void {
    this.currentPage = Math.min(Math.max(page, 1), this.totalPages());
  }
  retry(): void {
    this.notifications.retry();
  }
  routeFor(item: AdminNotificationView): readonly string[] | null {
    return notificationRoute(item);
  }
  async markRead(item: AdminNotificationView): Promise<void> {
    if (item.read) return;
    this.actionError = '';
    try {
      await this.notifications.markRead(item.id);
    } catch {
      this.actionError = 'Impossible de marquer cette notification comme lue.';
      this.cdr.markForCheck();
    }
  }
  async open(item: AdminNotificationView): Promise<void> {
    const route = notificationRoute(item);
    if (!route) return;
    if (!item.read) await this.markRead(item);
    await this.router.navigate([...route]);
  }
  typeLabel(type: AdminNotificationType): string {
    return {
      constat_request: 'Demande de constat',
      constat_response: 'Réponse au constat',
      admin_approval: 'Constat approuvé',
      admin_rejection: 'Constat rejeté',
      insurance_change_approved: 'Assurance approuvée',
      insurance_change_rejected: 'Assurance rejetée',
      unknown: 'Type inconnu',
    }[type];
  }
  dateLabel(value: Date | null): string {
    return value
      ? new Intl.DateTimeFormat('fr-TN', { dateStyle: 'medium', timeStyle: 'short' }).format(value)
      : 'Date non disponible';
  }
}
