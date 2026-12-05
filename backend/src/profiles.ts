import { createHash } from 'node:crypto';
import type { AuthClient, AuthPool } from './auth.js';
import { ConstatError } from './constats.js';
import { insuranceContract } from './insurance-contract.js';
import { confirmedVehicleOwnerNote, flutterProfile, profileColumn, profileProjection, resolveInitialProfiles } from './profile-capture.js';
import { primaryInput, profileInput, requireProfileCreation, requireProfileMatch } from './profile-input.js';

export const profileKinds = ['driver', 'vehicle', 'insurance'] as const;
export type ProfileKind = typeof profileKinds[number];
type Data = Record<string, unknown>;
export interface ProfileService {
  confirm(owner: string, kind: ProfileKind, id: string, ifMatch?: string, scanId?: string, ownerName?: string): Promise<Data>;
  get(owner: string, kind: ProfileKind, id: string): Promise<Data>;
  primary(owner: string): Promise<Data>;
  patchPrimary(owner: string, payload: Data, ifMatch?: string): Promise<Data>;
  create(owner: string, kind: ProfileKind, id: string, payload: Data, ifNoneMatch?: string): Promise<Data>;
  patch(owner: string, kind: ProfileKind, id: string, payload: Data, ifMatch?: string): Promise<Data>;
}
export const profileRepresentation = (resource: Data) => JSON.stringify(resource);
export const profileETag = (resource: Data) => '"' + createHash('sha256').update(profileRepresentation(resource)).digest('hex') + '"';
// Per-owner transaction lock covers the absent selection row as well. Hash
// collisions only serialize unrelated users; ownership remains enforced in SQL.
export const lockProfilesSQL = 'SELECT pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended($1, 53223))';

export function createProfileService(pool: AuthPool): ProfileService {
  async function read<T>(operation: (client: import('./auth.js').AuthClient) => Promise<T>) {
    const client = await pool.connect();
    try { return await operation(client); }
    finally { client.release(); }
  }
  function identity(kind: ProfileKind, id: string) {
    if (!profileKinds.includes(kind)) throw new ConstatError(400, 'Invalid profile kind');
    if (typeof id !== 'string' || !id.trim() || id.length > 1024 || /[\u0000-\u001f\u007f]/.test(id))
      throw new ConstatError(400, 'Invalid profile identifier');
  }
  async function profile(client: AuthClient, owner: string, kind: ProfileKind, id: string): Promise<Data> {
    const { rows } = await client.query<{ profile: Data; is_primary: boolean }>(`SELECT
      ${profileProjection(kind, 'p')} AS profile,
      EXISTS (SELECT 1 FROM axiora.user_primary_profiles u
        WHERE u.owner_uid = p.owner_uid AND u.${kind}_profile_id = p.id) AS is_primary
      FROM axiora.${kind}_profiles p WHERE p.owner_uid = $1 AND p.id = $2`, [owner, id]);
    const row = rows[0];
    if (!row || row.profile.owner_uid !== owner || row.profile.id !== id) throw new ConstatError(404, 'Profile not found');
    return { profile: flutterProfile(kind, row.profile, owner, row.is_primary) };
  }
  async function primary(client: AuthClient, owner: string): Promise<Data> {
    const { ids, snapshots, selectionUpdatedAt } = await resolveInitialProfiles(client, owner);
    return { primary: Object.fromEntries(profileKinds.map((kind, index) =>
      [kind, { id: ids[index], profile: snapshots[index] }])), selectionUpdatedAt };
  }
  async function transaction(operation: (client: AuthClient) => Promise<Data>) {
    let client: AuthClient | undefined, broken: Error | undefined;
    try {
      client = await pool.connect(); await client.query('BEGIN');
      const result = await operation(client); await client.query('COMMIT'); return result;
    } catch (error) {
      if (client) try { await client.query('ROLLBACK'); } catch { broken = new Error('Profile rollback failed'); }
      if (error instanceof ConstatError && !broken) throw error;
      // FK/check details can contain private values: never forward PostgreSQL messages.
      if (!broken && error && typeof error === 'object' && 'code' in error && ['23503', '23514', '22008', '22007'].includes(String(error.code)))
        throw new ConstatError(409, 'Profile relations or values require reconciliation');
      throw new ConstatError(500, 'Profiles unavailable');
    } finally { client?.release(broken); }
  }
  async function relations(client: AuthClient, owner: string, data: Data) {
    for (const [column, table] of [['document_scan_id', 'document_scans'], ['insurance_profile_id', 'insurance_profiles']]) {
      const ref = data[column];
      if (ref !== undefined && ref !== null) {
        const found = await client.query(`SELECT id FROM axiora.${table} WHERE owner_uid = $1 AND id = $2 FOR KEY SHARE`, [owner, ref]);
        if (!found.rows.length) throw new ConstatError(409, 'Profile relation unavailable');
      }
    }
  }
  function dateOrder(kind: ProfileKind, data: Data) {
    const [start, end] = kind === 'driver' ? ['license_issue_date', 'license_expiry_date'] : ['start_date', 'end_date'];
    if (data[start] != null && data[end] != null && String(data[start]) > String(data[end])) throw new ConstatError(400, 'Invalid profile date range');
  }
  async function declareContract(client: AuthClient, owner: string, value: string) {
    const unavailable = () => new ConstatError(409, 'Insurance contract could not be registered');
    const contract = insuranceContract(value, unavailable);
    const key = await client.query<{ key: string }>(
      'SELECT axiora.canonical_insurance_contract($1) AS key', [contract.entered]);
    if (key.rows[0]?.key !== contract.normalized) throw unavailable();

    const active = await client.query<{ key: string }>(
      `SELECT axiora.canonical_insurance_contract(normalized_number) AS key
       FROM axiora.insurance_user_links WHERE owner_uid = $1 AND status = 'active' FOR SHARE`, [owner]);
    if (active.rows.length) {
      if (active.rows.length !== 1 || active.rows[0].key !== contract.normalized) throw unavailable();
      return;
    }

    // Registry constraints arbitrate concurrent declarations across owners, including
    // numbers reserved by replaced links. An owner with history needs reconciliation.
    const inserted = await client.query(
      `INSERT INTO axiora.insurance_user_links (owner_uid, normalized_number, original_number, status)
       SELECT $1, $2, $3, 'active'
       WHERE NOT EXISTS (SELECT 1 FROM axiora.insurance_user_links WHERE owner_uid = $1)
       ON CONFLICT DO NOTHING RETURNING owner_uid`, [owner, contract.normalized, contract.entered]);
    if (inserted.rowCount !== 1) throw unavailable();
  }
  return {
    async confirm(owner,kind,id,ifMatch,scanId,ownerName) {
      identity(kind,id);
      if (ownerName !== undefined && (kind !== 'vehicle' || scanId === undefined ||
        typeof ownerName !== 'string' || ownerName.length > 512 || ownerName.includes('\0')))
        throw new ConstatError(400, 'Invalid confirmed vehicle owner');
      return transaction(async client=>{
        await client.query(lockProfilesSQL,[owner]);
        const locked=await client.query(`SELECT id FROM axiora.${kind}_profiles WHERE owner_uid=$1 AND id=$2 FOR UPDATE`,[owner,id]);
        if(!locked.rows.length)throw new ConstatError(404,'Profile not found');
        const before=await profile(client,owner,kind,id);requireProfileMatch(ifMatch,profileETag(before));
        if(scanId!==undefined) {
          if(!/^[A-Za-z0-9_-]{1,128}$/.test(scanId))throw new ConstatError(400,'Invalid scan identity');
          const scanType={driver:'driver_license',vehicle:'carte_grise',insurance:'insurance'}[kind];
          await client.query(`INSERT INTO axiora.document_scans(owner_uid,id,scan_type,processing_status,upload_status,source)
            VALUES($1,$2,$3,'completed','local','human-confirmation') ON CONFLICT(owner_uid,id) DO NOTHING`,[owner,scanId,scanType]);
          const scan=await client.query<Data>('SELECT scan_type FROM axiora.document_scans WHERE owner_uid=$1 AND id=$2 FOR KEY SHARE',[owner,scanId]);
          if(scan.rows[0]?.scan_type!==scanType)throw new ConstatError(409,'Scan kind mismatch');
          if (ownerName !== undefined) {
            const saved = await client.query(`UPDATE axiora.document_scans SET notes=$3
              WHERE owner_uid=$1 AND id=$2 AND (notes IS NULL OR starts_with(notes,$4))`,
            [owner,scanId,confirmedVehicleOwnerNote + ownerName.trim(),confirmedVehicleOwnerNote]);
            if (saved.rowCount !== 1) throw new ConstatError(409,'Scan already has notes');
          }
        }
        await client.query(`UPDATE axiora.${kind}_profiles SET verification_status='confirmed'${scanId!==undefined?', document_scan_id=$3':''} WHERE owner_uid=$1 AND id=$2`,scanId!==undefined?[owner,id,scanId]:[owner,id]);
        return profile(client,owner,kind,id);
      });
    },
    async get(owner, kind, id) {
      identity(kind, id);
      return read(client => profile(client, owner, kind, id));
    },
    async primary(owner) {
      return read(client => primary(client, owner));
    },
    async patchPrimary(owner, payload, ifMatch) {
      const data = primaryInput(payload);
      return transaction(async client => {
        await client.query(lockProfilesSQL, [owner]);
        const current = await primary(client, owner);
        const oldTag = profileETag(current); requireProfileMatch(ifMatch, oldTag);
        for (const kind of profileKinds) {
          const ref = data[`${kind}_profile_id`];
          if (ref !== undefined && ref !== null) {
            const found = await client.query(`SELECT id FROM axiora.${kind}_profiles WHERE owner_uid = $1 AND id = $2 FOR KEY SHARE`, [owner, ref]);
            if (!found.rows.length) throw new ConstatError(409, 'Primary profile unavailable');
          }
        }
        const keys = Object.keys(data);
        const updated = await client.query(`INSERT INTO axiora.user_primary_profiles (owner_uid, ${keys.join(', ')})
          VALUES ($1, ${keys.map((_, index) => `$${index + 2}`).join(', ')})
          ON CONFLICT (owner_uid) DO UPDATE SET ${keys.map(key => `${key} = EXCLUDED.${key}`).join(', ')} RETURNING owner_uid`,
        [owner, ...Object.values(data)]);
        if (updated.rowCount !== 1) throw new ConstatError(409, 'Primary selection requires reconciliation');
        const result = await primary(client, owner);
        if (profileETag(result) === oldTag) throw new ConstatError(409, 'Selection timestamp requires reconciliation');
        return result;
      });
    },
    async create(owner, kind, id, payload, ifNoneMatch) {
      identity(kind, id); requireProfileCreation(ifNoneMatch);
      const data = profileInput(kind, payload, true); dateOrder(kind, data);
      return transaction(async client => {
        if (kind === 'insurance') await client.query(lockProfilesSQL, [owner]);
        // DO NOTHING handles concurrent attempts without ever overwriting the winner.
        // Existing own resource is a failed creation precondition, including retries.
        const existing = await client.query(`SELECT id FROM axiora.${kind}_profiles WHERE owner_uid = $1 AND id = $2`, [owner, id]);
        if (existing.rows.length) throw new ConstatError(412, 'Profile already exists; read it before retrying');
        await relations(client, owner, data);
        if (kind === 'insurance' && typeof data.contract_number === 'string' && data.contract_number.trim()) {
          await declareContract(client, owner, data.contract_number);
        }
        const keys = Object.keys(data);
        const inserted = await client.query(`INSERT INTO axiora.${kind}_profiles (owner_uid, id${keys.map(key => `, ${key}`).join('')})
          VALUES ($1, $2${keys.map((_, index) => `, $${index + 3}`).join('')})
          ON CONFLICT (owner_uid, id) DO NOTHING RETURNING id`, [owner, id, ...Object.values(data)]);
        if (inserted.rowCount !== 1) throw new ConstatError(412, 'Profile already exists; read it before retrying');
        return profile(client, owner, kind, id);
      });
    },
    async patch(owner, kind, id, payload, ifMatch) {
      identity(kind, id);
      const data = profileInput(kind, payload, false);
      return transaction(async client => {
        // Primary ETags include selected profile content. Coordinate both writers
        // so selection If-Match cannot miss a concurrent H2-A profile modification.
        await client.query(lockProfilesSQL, [owner]);
        const locked = await client.query(`SELECT id FROM axiora.${kind}_profiles WHERE owner_uid = $1 AND id = $2 FOR UPDATE`, [owner, id]);
        if (!locked.rows.length) throw new ConstatError(404, 'Profile not found');
        const current = await profile(client, owner, kind, id);
        const oldTag = profileETag(current); requireProfileMatch(ifMatch, oldTag);
        if (kind === 'insurance' && Object.hasOwn(data, 'contract_number')) {
          const storedNumber = (current.profile as Data).contractNumber;
          const entered = typeof data.contract_number === 'string' ? data.contract_number : '';
          if (typeof storedNumber === 'string' && storedNumber.trim()) {
            const immutable = () => new ConstatError(409, 'Insurance contract requires administrative review');
            if (insuranceContract(entered, immutable).normalized !== insuranceContract(storedNumber, immutable).normalized)
              throw immutable();
            data.contract_number = storedNumber;
          }
          if (entered.trim()) await declareContract(client, owner, entered);
        }
        const dates = kind === 'driver' ? ['licenseIssueDate', 'licenseExpiryDate'] : ['startDate', 'endDate'];
        const stored = Object.fromEntries(dates.map(key => {
          const value = (current.profile as Data)[key];
          return [profileColumn(key), value == null ? null : String(value).slice(0, 10)];
        }));
        dateOrder(kind, { ...stored, ...data });
        await relations(client, owner, data);
        const keys = Object.keys(data);
        const updated = await client.query(`UPDATE axiora.${kind}_profiles SET ${keys.map((key, index) => `${key} = $${index + 3}`).join(', ')}, verification_status = 'unverified'
          WHERE owner_uid = $1 AND id = $2`, [owner, id, ...Object.values(data)]);
        if (updated.rowCount !== 1) throw new ConstatError(409, 'Profile update requires reconciliation');
        const result = await profile(client, owner, kind, id);
        // Existing SQL trigger owns updated_at. Fail closed if its timestamp cannot
        // distinguish this write, including a no-op under a coarse server clock.
        if (profileETag(result) === oldTag) throw new ConstatError(409, 'Profile timestamp requires reconciliation');
        return result;
      });
    }
  };
}
