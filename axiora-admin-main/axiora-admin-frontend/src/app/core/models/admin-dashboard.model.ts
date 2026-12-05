import { AdminNotificationState } from '../services/admin-notification.service';
import { UserDirectoryState } from '../services/admin-user-directory.service';
import { QueueState } from '../services/approved-constat-queue.service';
import { InsuranceQueueState } from '../services/insurance-change-queue.service';

export type DashboardMetricScope = 'exact' | 'bounded' | 'unavailable';
export type DashboardSourceStatus = 'loading' | 'ready' | 'permission-denied' | 'unavailable';
export type DashboardSourceKey = 'constats' | 'insurance' | 'users' | 'notifications';

export interface DashboardMetric {
  readonly value: number | null;
  readonly scope: DashboardMetricScope;
}

export interface DashboardSourceSummary {
  readonly status: DashboardSourceStatus;
  readonly loaded: number;
  readonly limited: boolean;
}

export interface DashboardDistributionItem {
  readonly key: string;
  readonly label: string;
  readonly value: number;
}

export interface DashboardDistribution {
  readonly scope: DashboardMetricScope;
  readonly items: readonly DashboardDistributionItem[];
}

export interface DashboardActivityItem {
  readonly key: string;
  readonly kind: 'constat' | 'insurance' | 'notification';
  readonly label: string;
  readonly detail: string;
  readonly occurredAt: Date;
  readonly route: readonly string[];
}

export interface AdminDashboardViewModel {
  readonly loading: boolean;
  readonly partialFailure: boolean;
  readonly allEmpty: boolean;
  readonly sources: Readonly<Record<DashboardSourceKey, DashboardSourceSummary>>;
  readonly pendingConstats: DashboardMetric;
  readonly pendingInsurance: DashboardMetric;
  readonly users: DashboardMetric;
  readonly unreadNotifications: DashboardMetric;
  readonly constatDistribution: DashboardDistribution;
  readonly insuranceDistribution: DashboardDistribution;
  readonly userDistribution: DashboardDistribution;
  readonly recentActivity: readonly DashboardActivityItem[];
}

export interface DashboardInputs {
  readonly constats: QueueState;
  readonly insurance: InsuranceQueueState;
  readonly users: UserDirectoryState;
  readonly notifications: AdminNotificationState;
}

function source(state: {
  loading: boolean;
  error: string | null;
  data: readonly unknown[];
  limited: boolean;
}): DashboardSourceSummary {
  return {
    status: state.loading
      ? 'loading'
      : state.error === 'permission-denied'
        ? 'permission-denied'
        : state.error
          ? 'unavailable'
          : 'ready',
    loaded: state.error || state.loading ? 0 : state.data.length,
    limited: !state.error && !state.loading && state.limited,
  };
}

function scope(state: {
  loading: boolean;
  error: string | null;
  limited: boolean;
}): DashboardMetricScope {
  return state.loading || state.error ? 'unavailable' : state.limited ? 'bounded' : 'exact';
}

function metric(
  state: { loading: boolean; error: string | null; limited: boolean },
  value: number,
): DashboardMetric {
  const metricScope = scope(state);
  return { value: metricScope === 'unavailable' ? null : value, scope: metricScope };
}

function distribution(
  state: { loading: boolean; error: string | null; limited: boolean },
  items: readonly DashboardDistributionItem[],
): DashboardDistribution {
  return { scope: scope(state), items: state.loading || state.error ? [] : items };
}

export function buildAdminDashboard(inputs: DashboardInputs): AdminDashboardViewModel {
  const sources = {
    constats: source(inputs.constats),
    insurance: source(inputs.insurance),
    users: source(inputs.users),
    notifications: source(inputs.notifications),
  } as const;
  const readySources = Object.values(sources).filter((item) => item.status === 'ready');
  const partialFailure = Object.values(sources).some(
    (item) => item.status === 'permission-denied' || item.status === 'unavailable',
  );
  const count = (values: readonly { status: string }[], status: string) =>
    values.filter((item) => item.status === status).length;
  const constatCount = (status: string) =>
    inputs.constats.data.filter((item) => item.adminReviewStatus === status).length;
  const roleCount = (role: string) => inputs.users.data.filter((item) => item.role === role).length;

  const activity: DashboardActivityItem[] = [];
  if (!inputs.constats.error) {
    for (const item of inputs.constats.data) {
      const occurredAt = item.adminReviewedAt ?? item.mirroredAt;
      if (!occurredAt) continue;
      activity.push({
        key: `constat-${item.id}`,
        kind: 'constat',
        label: 'Constat',
        detail: `${item.referenceNumber ?? item.id} · ${item.adminReviewStatus}`,
        occurredAt,
        route: ['/app/constats', item.id],
      });
    }
  }
  if (!inputs.insurance.error) {
    for (const item of inputs.insurance.data) {
      const occurredAt = item.reviewedAt ?? item.createdAt;
      if (!occurredAt) continue;
      activity.push({
        key: `insurance-${item.id}`,
        kind: 'insurance',
        label: 'Demande d’assurance',
        detail: `${item.id} · ${item.status}`,
        occurredAt,
        route: ['/app/insurance', item.id],
      });
    }
  }
  if (!inputs.notifications.error) {
    for (const item of inputs.notifications.data) {
      if (!item.createdAt) continue;
      activity.push({
        key: `notification-${item.id}`,
        kind: 'notification',
        label: 'Notification administrateur',
        detail: item.rawType ?? 'type inconnu',
        occurredAt: item.createdAt,
        route: ['/app/notifications'],
      });
    }
  }
  activity.sort((left, right) => right.occurredAt.getTime() - left.occurredAt.getTime());

  return {
    loading: readySources.length === 0 && !partialFailure,
    partialFailure,
    allEmpty:
      sources.constats.status === 'ready' &&
      sources.insurance.status === 'ready' &&
      sources.notifications.status === 'ready' &&
      sources.constats.loaded === 0 &&
      sources.insurance.loaded === 0 &&
      sources.notifications.loaded === 0,
    sources,
    pendingConstats: metric(inputs.constats, constatCount('pending')),
    pendingInsurance: metric(inputs.insurance, count(inputs.insurance.data, 'pending')),
    users: metric(inputs.users, inputs.users.data.length),
    unreadNotifications: metric(inputs.notifications, inputs.notifications.unreadCount),
    constatDistribution: distribution(inputs.constats, [
      { key: 'pending', label: 'En attente', value: constatCount('pending') },
      { key: 'approved', label: 'Approuvés', value: constatCount('approved') },
      { key: 'rejected', label: 'Rejetés', value: constatCount('rejected') },
      { key: 'unknown', label: 'Inconnus', value: constatCount('unknown') },
    ]),
    insuranceDistribution: distribution(inputs.insurance, [
      { key: 'pending', label: 'En attente', value: count(inputs.insurance.data, 'pending') },
      { key: 'approved', label: 'Approuvées', value: count(inputs.insurance.data, 'approved') },
      { key: 'rejected', label: 'Rejetées', value: count(inputs.insurance.data, 'rejected') },
      { key: 'unknown', label: 'Inconnues', value: count(inputs.insurance.data, 'unknown') },
    ]),
    userDistribution: distribution(inputs.users, [
      { key: 'admin', label: 'Administrateurs', value: roleCount('admin') },
      { key: 'user', label: 'Utilisateurs', value: roleCount('user') },
      { key: 'unassigned', label: 'Non attribués', value: roleCount('unassigned') },
      { key: 'unknown', label: 'Rôle inconnu', value: roleCount('unknown') },
    ]),
    recentActivity: activity.slice(0, 8),
  };
}
