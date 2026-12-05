export type AdminUserRole = 'admin' | 'user' | 'unassigned' | 'unknown';

export interface AdminUserView {
  readonly id: string;
  readonly embeddedUid: string | null;
  readonly firstName: string | null;
  readonly lastName: string | null;
  readonly displayName: string;
  readonly email: string | null;
  readonly phone: string | null;
  readonly insuranceNumber: string | null;
  readonly role: AdminUserRole;
  readonly createdAt: Date | null;
  readonly malformed: boolean;
}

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

function role(value: unknown): AdminUserRole {
  if (value === undefined || value === null || value === '') return 'unassigned';
  if (value === 'admin') return 'admin';
  if (value === 'user') return 'user';
  return 'unknown';
}

export function mapAdminUser(id: string, value: unknown): AdminUserView {
  const data = recordOf(value);
  const embeddedUid = text(data['uid']);
  const firstName = text(data['firstName']);
  const lastName = text(data['lastName']);
  const fullName = text(data['fullName']);
  const email = text(data['email']);
  const displayName =
    [firstName, lastName].filter(Boolean).join(' ') || fullName || email || 'Utilisateur sans nom';

  return {
    id,
    embeddedUid,
    firstName,
    lastName,
    displayName,
    email,
    phone: text(data['phone']),
    insuranceNumber: text(data['insuranceNumber']),
    role: role(data['role']),
    createdAt: date(data['createdAt']),
    malformed: embeddedUid === null || embeddedUid !== id,
  };
}
