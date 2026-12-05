import { CommonModule } from '@angular/common';
import { Component, inject } from '@angular/core';
import { RouterLink } from '@angular/router';

import {
  DashboardDistribution,
  DashboardMetric,
  DashboardMetricScope,
  DashboardSourceStatus,
} from '../../core/models/admin-dashboard.model';
import { AdminDashboardService } from '../../core/services/admin-dashboard.service';

@Component({
  selector: 'app-dashboard-page',
  standalone: true,
  imports: [CommonModule, RouterLink],
  templateUrl: './dashboard-page.component.html',
  styleUrl: './dashboard-page.component.scss',
})
export class DashboardPageComponent {
  private readonly dashboard = inject(AdminDashboardService);
  readonly dashboard$ = this.dashboard.watch();
  readonly sourcePalette = [
    { key: 'constats', label: 'Constats' },
    { key: 'insurance', label: 'Assurance' },
    { key: 'users', label: 'Utilisateurs' },
    { key: 'notifications', label: 'Notifications' },
  ] as const;
  retry(): void {
    this.dashboard.retry();
  }
  metricValue(metric: DashboardMetric): string {
    return metric.value === null ? '—' : String(metric.value);
  }
  scopeLabel(scope: DashboardMetricScope): string {
    return {
      exact: 'Exact dans la source',
      bounded: 'Fenêtre chargée (max. 50)',
      unavailable: 'Indisponible',
    }[scope];
  }
  sourceLabel(status: DashboardSourceStatus): string {
    return {
      loading: 'Chargement',
      ready: 'Disponible',
      'permission-denied': 'Accès refusé',
      unavailable: 'Indisponible',
    }[status];
  }
  barWidth(distribution: DashboardDistribution, value: number): number {
    const maximum = Math.max(1, ...distribution.items.map((item) => item.value));
    return (value / maximum) * 100;
  }
  dateLabel(value: Date): string {
    return new Intl.DateTimeFormat('fr-TN', { dateStyle: 'medium', timeStyle: 'short' }).format(
      value,
    );
  }
}
