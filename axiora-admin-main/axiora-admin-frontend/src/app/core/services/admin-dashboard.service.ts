import { Injectable, inject } from '@angular/core';
import { Observable, combineLatest, map, shareReplay } from 'rxjs';

import { AdminDashboardViewModel, buildAdminDashboard } from '../models/admin-dashboard.model';
import { AdminNotificationService } from './admin-notification.service';
import { AdminUserDirectoryService } from './admin-user-directory.service';
import { ApprovedConstatQueueService } from './approved-constat-queue.service';
import { InsuranceChangeQueueService } from './insurance-change-queue.service';

@Injectable({ providedIn: 'root' })
export class AdminDashboardService {
  private readonly constats = inject(ApprovedConstatQueueService);
  private readonly insurance = inject(InsuranceChangeQueueService);
  private readonly users = inject(AdminUserDirectoryService);
  private readonly notifications = inject(AdminNotificationService);

  private readonly dashboard = combineLatest({
    constats: this.constats.watch(),
    insurance: this.insurance.watch(),
    users: this.users.watch(),
    notifications: this.notifications.watch(),
  }).pipe(map(buildAdminDashboard), shareReplay({ bufferSize: 1, refCount: true }));

  watch(): Observable<AdminDashboardViewModel> {
    return this.dashboard;
  }

  retry(): void {
    this.constats.retry();
    this.insurance.retry();
    this.users.retry();
    this.notifications.retry();
  }
}
