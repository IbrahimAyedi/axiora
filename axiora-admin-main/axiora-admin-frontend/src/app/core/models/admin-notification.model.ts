export type AdminNotificationType =
  | 'constat_request'
  | 'constat_response'
  | 'admin_approval'
  | 'admin_rejection'
  | 'insurance_change_approved'
  | 'insurance_change_rejected'
  | 'unknown';

export interface AdminNotificationView {
  readonly id: string;
  readonly recipientUid: string | null;
  readonly type: AdminNotificationType;
  readonly rawType: string | null;
  readonly title: string;
  readonly message: string;
  readonly read: boolean;
  readonly createdAt: Date | null;
  readonly readAt: null;
  readonly constatId: string | null;
  readonly ownerUid: string | null;
  readonly insuranceRequestId: string | null;
  readonly malformed: boolean;
}

const KNOWN_TYPES = new Set<AdminNotificationType>([
  'constat_request',
  'constat_response',
  'admin_approval',
  'admin_rejection',
  'insurance_change_approved',
  'insurance_change_rejected',
]);
const SAFE_ID = /^[A-Za-z0-9_-]{1,256}$/;

function recordOf(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : {};
}

function text(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const clean = value.trim();
  return clean || null;
}

function date(value: unknown): Date | null {
  let candidate: unknown = value;
  if (value !== null && typeof value === 'object' && 'toDate' in value) {
    const toDate = (value as { toDate?: unknown }).toDate;
    if (typeof toDate === 'function') {
      try {
        candidate = toDate.call(value);
      } catch {
        return null;
      }
    }
  }
  const parsed =
    candidate instanceof Date ? new Date(candidate.getTime()) : new Date(String(candidate));
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function notificationType(value: string | null): AdminNotificationType {
  return value && KNOWN_TYPES.has(value as AdminNotificationType)
    ? (value as AdminNotificationType)
    : 'unknown';
}

function insuranceRequestId(id: string, type: AdminNotificationType): string | null {
  const decision =
    type === 'insurance_change_approved'
      ? 'approved'
      : type === 'insurance_change_rejected'
        ? 'rejected'
        : null;
  if (!decision) return null;
  const prefix = `notif_insurance_${decision}_`;
  const relatedId = id.startsWith(prefix) ? id.slice(prefix.length) : '';
  return SAFE_ID.test(relatedId) ? relatedId : null;
}

export function isSafeNotificationResourceId(value: string | null): value is string {
  return value !== null && SAFE_ID.test(value);
}

export function mapAdminNotification(id: string, value: unknown): AdminNotificationView {
  const data = recordOf(value);
  const embeddedId = text(data['id']);
  const recipientUid = text(data['userId']);
  const rawType = text(data['type']);
  const type = notificationType(rawType);
  const createdAt = date(data['createdAt']);
  const read = data['read'] === true;
  return {
    id,
    recipientUid,
    type,
    rawType,
    title: text(data['title']) ?? 'Notification sans titre',
    message: text(data['body']) ?? 'Aucun message disponible.',
    read,
    createdAt,
    readAt: null,
    constatId: text(data['constatId']),
    ownerUid: text(data['ownerUid']),
    insuranceRequestId: insuranceRequestId(id, type),
    malformed:
      embeddedId !== id ||
      recipientUid === null ||
      rawType === null ||
      createdAt === null ||
      typeof data['read'] !== 'boolean',
  };
}

export function notificationRoute(notification: AdminNotificationView): readonly string[] | null {
  if (
    (notification.type === 'admin_approval' || notification.type === 'admin_rejection') &&
    isSafeNotificationResourceId(notification.constatId)
  ) {
    return ['/app/constats', notification.constatId];
  }
  if (
    (notification.type === 'insurance_change_approved' ||
      notification.type === 'insurance_change_rejected') &&
    isSafeNotificationResourceId(notification.insuranceRequestId)
  ) {
    return ['/app/insurance', notification.insuranceRequestId];
  }
  return null;
}
