import type { AuthClient } from './auth.js';
import { ConstatError } from './constats.js';

type Row = Record<string, unknown>;
export const profileFields = {
  driver: 'fullName licenseNumber firstName lastName birthPlace nationalId dateOfBirth licenseIssueDate licenseExpiryDate licenseCategory driverDocumentScanId phoneNumber address',
  vehicle: 'insuranceProfileId plateNumber vin brand model firstRegistrationDate registrationDocumentScanId color',
  insurance: 'contractNumber insuranceNumber attestationNumber companyName companyCode insuredFullName policyHolderName insuredAddress contractType policyType usage intermediaryNumber classNumber startDate endDate issueDate issueTime issuePlace agency assistanceName assistancePhone assistanceWhatsapp vehicleMake vehicleModelOrType vehicleSerialNumber vehicleRegistration fiscalPower engineCapacity remarks documentScanId'
} as const;
export const profileCivilDates = new Set('dateOfBirth licenseIssueDate licenseExpiryDate firstRegistrationDate startDate endDate issueDate'.split(' '));
const aliases: Record<string, string> = { insuranceNumber: 'contract_number', policyHolderName: 'insured_full_name', policyType: 'contract_type',
  driverDocumentScanId: 'document_scan_id', registrationDocumentScanId: 'document_scan_id' };
export const profileColumn = (key: string) => aliases[key] ?? key.replace(/[A-Z]/g, c => '_' + c.toLowerCase());
export const confirmedVehicleOwnerNote = 'axiora:confirmed-vehicle-owner:';
// Fixed projections: never select OCR payloads, document URLs or future profile columns.
export const profileProjection = (kind: keyof typeof profileFields, alias: string) => {
  const columns = [...new Set(['owner_uid', 'id', 'verification_status', ...profileFields[kind].split(' ').map(profileColumn)])];
  const vehicleOwner = kind === 'vehicle' ? `,
    (SELECT nullif(substr(s.notes, ${confirmedVehicleOwnerNote.length + 1}), '') FROM axiora.document_scans s
     WHERE (s.owner_uid,s.id)=(${alias}.owner_uid,${alias}.document_scan_id) AND s.scan_type='carte_grise'
       AND starts_with(s.notes, '${confirmedVehicleOwnerNote}')) AS owner_name` : '';
  return `(SELECT row_to_json(p) FROM (SELECT ${columns.map(c => `${alias}.${c}`).join(', ')}${vehicleOwner},
    to_char(${alias}.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS created_at,
    to_char(${alias}.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS updated_at
    WHERE ${alias}.id IS NOT NULL) p)`;
};
// One statement uses one MVCC snapshot for primary selection, all profiles and all links.
export const captureProfilesSQL = `SELECT u.driver_profile_id, u.vehicle_profile_id, u.insurance_profile_id,
  to_char(u.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS selection_updated_at,
  ${profileProjection('driver', 'd')} AS driver, ${profileProjection('vehicle', 'v')} AS vehicle, ${profileProjection('insurance', 'i')} AS insurance,
  (d.document_scan_id IS NULL OR ds.id IS NOT NULL) AND
  (v.document_scan_id IS NULL OR vs.id IS NOT NULL) AND
  (i.document_scan_id IS NULL OR ins.id IS NOT NULL) AND
  (v.insurance_profile_id IS NULL OR vi.id IS NOT NULL) AS links_valid
  FROM axiora.user_primary_profiles u
  LEFT JOIN axiora.driver_profiles d ON d.owner_uid = u.owner_uid AND d.id = u.driver_profile_id
  LEFT JOIN axiora.vehicle_profiles v ON v.owner_uid = u.owner_uid AND v.id = u.vehicle_profile_id
  LEFT JOIN axiora.insurance_profiles i ON i.owner_uid = u.owner_uid AND i.id = u.insurance_profile_id
  LEFT JOIN axiora.document_scans ds ON ds.owner_uid = u.owner_uid AND ds.id = d.document_scan_id
  LEFT JOIN axiora.document_scans vs ON vs.owner_uid = u.owner_uid AND vs.id = v.document_scan_id
  LEFT JOIN axiora.document_scans ins ON ins.owner_uid = u.owner_uid AND ins.id = i.document_scan_id
  LEFT JOIN axiora.insurance_profiles vi ON vi.owner_uid = u.owner_uid AND vi.id = v.insurance_profile_id
  WHERE u.owner_uid = $1`;

export function flutterProfile(kind: keyof typeof profileFields, row: Row, owner: string, isPrimary = true): Row {
  const result: Row = { id: row.id, userId: owner };
  for (const key of profileFields[kind].split(' ')) {
    const value = row[profileColumn(key)] ?? null;
    // SQL DATE stays a calendar date, encoded like a local Dart midnight, without UTC conversion.
    if (profileCivilDates.has(key) && value !== null && !/^\d{4}-\d{2}-\d{2}$/.test(String(value))) {
      throw new ConstatError(409, 'Primary profile dates require reconciliation');
    }
    result[key] = profileCivilDates.has(key) && value !== null ? `${value}T00:00:00.000` : value;
  }
  if (kind === 'vehicle' && typeof row.owner_name === 'string') result.ownerName = row.owner_name;
  // Required Dart strings cannot be null; mirror the model's fromJson defaults.
  for (const key of kind === 'driver' ? ['fullName'] : kind === 'vehicle' ? ['plateNumber'] : ['contractNumber', 'insuranceNumber', 'companyName']) {
    result[key] ??= '';
  }
  result.isPrimary = isPrimary; // Derived exclusively from user_primary_profiles.
  result.verificationStatus = row.verification_status;
  for (const key of ['createdAt', 'updatedAt']) {
    // Keep PostgreSQL microseconds; Dart emits 3 digits when the final 3 are zero.
    const value = row[profileColumn(key)];
    if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/.test(value)) {
      throw new ConstatError(409, 'Primary profile dates require reconciliation');
    }
    result[key] = value.replace(/(\.\d{3})000Z$/, '$1Z');
  }
  return result;
}

export async function resolveInitialProfiles(client: AuthClient, owner: string) {
  const { rows } = await client.query<Row>(captureProfilesSQL, [owner]);
  const row = rows[0];
  const snapshots: Array<Row | null> = [];
  const ids: unknown[] = [];
  for (const kind of ['driver', 'vehicle', 'insurance'] as const) {
    const ref = row?.[`${kind}_profile_id`] ?? null;
    const profile = row?.[kind] as Row | null | undefined;
    if (ref !== null && (!profile || profile.owner_uid !== owner || profile.id !== ref)) {
      throw new ConstatError(409, 'Primary profiles require reconciliation');
    }
    ids.push(ref);
    snapshots.push(ref === null ? null : flutterProfile(kind, profile!, owner));
  }
  if (row && row.links_valid !== true) throw new ConstatError(409, 'Primary profiles require reconciliation');
  return { ids, snapshots, isAutoFilled: snapshots.some(snapshot => snapshot !== null), selectionUpdatedAt: row?.selection_updated_at ?? null };
}

export async function captureInitialProfiles(client: AuthClient, owner: string, id: string,
  capture: Awaited<ReturnType<typeof resolveInitialProfiles>>) {
  const { ids, snapshots } = capture;
  const result = await client.query(`UPDATE axiora.constat_parties SET profile_owner_uid = $3,
    driver_profile_id = $4, vehicle_profile_id = $5, insurance_profile_id = $6,
    driver_snapshot = $7, vehicle_snapshot = $8, insurance_snapshot = $9
    WHERE owner_uid = $1 AND constat_id = $2 AND side = 'A'`,
  [owner, id, ids.some(value => value !== null) ? owner : null, ...ids,
    ...snapshots.map(snapshot => snapshot === null ? null : JSON.stringify(snapshot))]);
  if (result.rowCount !== 1) throw new ConstatError(409, 'Draft party requires reconciliation');
}
