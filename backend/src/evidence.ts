import { createHash, randomUUID } from 'node:crypto';
import { link, lstat, mkdir, open, readFile, rm } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import type { AuthClient, AuthPool } from './auth.js';
import { ConstatError } from './constats.js';

const MAX_BYTES = 8 * 1024 * 1024;
const scanTypes = new Set(['insurance', 'carte_grise', 'driver_license', 'vehicle_photo', 'other']);
const purposes = new Set(['photo', 'supporting_document']);

export interface EvidenceUpload {
  readonly correctionRequestId?: string;
  readonly scanId: string;
  readonly scanType: string;
  readonly purpose: string;
  readonly position: number;
  readonly contentType: string;
  readonly base64: string;
}

export interface EvidenceResource {
  readonly version: 1;
  readonly constatId: string;
  readonly storageProvider: 'local';
  readonly storageKey: string;
  readonly contentType: string;
  readonly sha256: string;
  readonly byteLength: number;
}

export interface EvidenceService {
  upload(owner: string, constatId: string, input: EvidenceUpload): Promise<EvidenceResource>;
  read(owner: string, constatId: string, scanId: string, actor?: string, annotation?: boolean): Promise<{ resource: EvidenceResource; bytes: Buffer }>;
  recordDamageAnalysis?(owner: string, constatId: string, scanId: string, input: DamageArchive): Promise<void>;
}

export interface DamageArchive {
  sourceHash: string;
  requestId: string;
  metadata: Record<string, unknown>;
  annotation: Buffer;
}

function safeId(value: string): boolean {
  return /^[A-Za-z0-9_-]{1,128}$/.test(value);
}

function decodeContent(value: string, contentType: string): Buffer {
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(value) || value.length % 4 !== 0) {
    throw new ConstatError(400, 'Invalid evidence input');
  }
  const bytes = Buffer.from(value, 'base64');
  if (!bytes.length || bytes.length > MAX_BYTES || bytes.toString('base64') !== value) {
    throw new ConstatError(400, 'Invalid evidence input');
  }
  const valid = contentType === 'image/jpeg'
    ? bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff
    : contentType === 'image/png'
      ? bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))
      : contentType === 'image/webp'
        ? bytes.subarray(0, 4).toString('ascii') === 'RIFF'
          && bytes.subarray(8, 12).toString('ascii') === 'WEBP'
        : false;
  if (!valid) throw new ConstatError(400, 'Evidence content does not match its type');
  return bytes;
}

function resource(owner: string, constatId: string, scanId: string, contentType: string, hash: string, length: number): EvidenceResource {
  return {
    version: 1,
    constatId,
    storageProvider: 'local',
    storageKey: `constat_evidence/v1/${owner}/${constatId}/${scanId}/original`,
    contentType,
    sha256: hash,
    byteLength: length
  };
}

async function transaction<T>(pool: AuthPool, operation: (client: AuthClient) => Promise<T>): Promise<T> {
  const client = await pool.connect();
  let broken: Error | undefined;
  try {
    await client.query('BEGIN');
    const result = await operation(client);
    await client.query('COMMIT');
    return result;
  } catch (error) {
    try { await client.query('ROLLBACK'); } catch { broken = new Error('Evidence rollback failed'); }
    if (error instanceof ConstatError && !broken) throw error;
    throw new ConstatError(500, 'Evidence unavailable');
  } finally {
    client.release(broken);
  }
}

// File-first protocol: a committed ready row always follows publication and verification.
// A crash/rollback can leave an unreferenced final file. Never delete it here: a retry
// with identical bytes adopts it; conflicting bytes fail closed. No cross-store atomicity
// is claimed. Temp files left by process termination require offline maintenance only.
export async function publishEvidenceBytes(target: string, bytes: Buffer): Promise<void> {
  await mkdir(dirname(target), { recursive: true });
  const temporary = `${target}.${randomUUID()}.tmp`;
  let owned = false;
  try {
    const handle = await open(temporary, 'wx', 0o600);
    owned = true;
    try { await handle.writeFile(bytes); await handle.sync(); } finally { await handle.close(); }
    try {
      // Hard-link publication is atomic and never replaces an existing name. Same volume.
      // Unsupported filesystems fail closed; do not fall back to overwrite-capable rename.
      await link(temporary, target);
    } catch (error) {
      if (!(error && typeof error === 'object' && 'code' in error && error.code === 'EEXIST')) throw error;
    }
    const info = await lstat(target);
    if (!info.isFile() || info.isSymbolicLink() || !(await readFile(target)).equals(bytes)) {
      throw new ConstatError(409, 'Evidence file conflict');
    }
    const published = await open(target, 'r+');
    try { await published.sync(); } finally { await published.close(); }
    // Directory fsync is available on POSIX. Node/Windows does not expose a portable
    // directory flush: file durability is verified, power-loss guarantees remain OS-bound.
    if (process.platform !== 'win32') {
      const directory = await open(dirname(target), 'r');
      try { await directory.sync(); } finally { await directory.close(); }
    }
  } finally {
    if (owned) await rm(temporary, { force: true });
  }
}

export function createEvidenceService(pool: AuthPool, root = resolve(process.env.AXIORA_EVIDENCE_ROOT ?? '.local/evidence-storage')): EvidenceService {
  const pathFor = (owner: string, constatId: string, scanId: string) =>
    join(root, owner, constatId, `${scanId}.bin`);

  return {
    async upload(owner, constatId, input) {
      if (!safeId(owner) || !safeId(constatId) || !safeId(input.scanId) || (input.correctionRequestId !== undefined && !safeId(input.correctionRequestId))
        || !scanTypes.has(input.scanType) || !purposes.has(input.purpose)
        || !Number.isInteger(input.position) || input.position < 0 || input.position > 2000
        || !['image/jpeg', 'image/png', 'image/webp'].includes(input.contentType)) {
        throw new ConstatError(400, 'Invalid evidence input');
      }
      const bytes = decodeContent(input.base64, input.contentType);
      const hash = createHash('sha256').update(bytes).digest('hex');
      const target = pathFor(owner, constatId, input.scanId);
      const metadata = resource(owner, constatId, input.scanId, input.contentType, hash, bytes.length);
      return transaction(pool, async client => {
        // Lock first, including the absent scan case. V004 child writes use this same
        // parent lock, serializing uploads and submission without relying on gap locks.
        const constat = await client.query<{ status: string; approval_status: string }>(
          `SELECT status, approval_status FROM axiora.constats WHERE owner_uid = $1 AND id = $2
            AND to_jsonb(constats)->>'discarded_at' IS NULL FOR UPDATE`, [owner, constatId]);
        if (!constat.rows[0]) throw new ConstatError(404, 'Constat not found');
        if (constat.rows[0].status !== 'draft') {
          if (constat.rows[0].status !== 'submitted' || constat.rows[0].approval_status !== 'correction' || !input.correctionRequestId)
            throw new ConstatError(409, 'Constat is not editable');
          const correction=await client.query('SELECT id FROM axiora.constat_corrections WHERE owner_uid=$1 AND constat_id=$2 AND id=$3 AND resolved_at IS NULL',[owner,constatId,input.correctionRequestId]);
          if (!correction.rows.length) throw new ConstatError(409,'Active correction required for evidence');
        }
        const result = await client.query<{ sha256: string; byte_length: number; content_type: string; purpose: string; position: number; scan_type: string; state: string }>(
          `SELECT f.sha256, f.byte_length, f.content_type, f.state, l.purpose, l.position, s.scan_type
             FROM axiora.constat_scan_links l
             JOIN axiora.document_scans s ON s.owner_uid = l.owner_uid AND s.id = l.scan_id
             JOIN axiora.evidence_files f ON f.owner_uid = s.owner_uid AND f.id = s.file_id
            WHERE l.owner_uid = $1 AND l.constat_id = $2 AND l.scan_id = $3`, [owner, constatId, input.scanId]);
        const existing = result.rows[0];
        if (existing && (existing.state !== 'ready' || existing.sha256 !== hash
          || existing.content_type !== input.contentType || Number(existing.byte_length) !== bytes.length
          || existing.purpose !== input.purpose || Number(existing.position) !== input.position || existing.scan_type !== input.scanType)) {
          throw new ConstatError(409, 'Evidence identifier already has different content or metadata');
        }
        // Replays also verify/repair a missing file using the authenticated, hash-matched
        // bytes. Rollback leaves only an orphan, never committed metadata without bytes.
        await publishEvidenceBytes(target, bytes);
        if (existing) return metadata;
        const fileId = randomUUID();
        await client.query(
          `INSERT INTO axiora.evidence_files
            (id, owner_uid, storage_provider, storage_key, sha256, byte_length, content_type, evidence_version, state)
           VALUES ($1, $2, 'local', $3, $4, $5, $6, 1, 'ready')`,
          [fileId, owner, metadata.storageKey, hash, bytes.length, input.contentType]);
        await client.query(
          `INSERT INTO axiora.document_scans
            (owner_uid, id, scan_type, processing_status, upload_status, source, file_id)
           VALUES ($1, $2, $3, 'completed', 'uploaded', 'local-backend', $4)`,
          [owner, input.scanId, input.scanType, fileId]);
        await client.query(
          `INSERT INTO axiora.constat_scan_links
            (owner_uid, constat_id, scan_id, purpose, "position", linked_revision)
           SELECT $1, $2, $3, $4, $5, current_revision FROM axiora.constats WHERE owner_uid = $1 AND id = $2`,
          [owner, constatId, input.scanId, input.purpose, input.position]);
        // New evidence changes the reviewed aggregate. Invalidate old A consent and ETags.
        await client.query(`UPDATE axiora.official_form_parties SET signature='[]'::jsonb WHERE owner_uid=$1 AND constat_id=$2 AND side='A'`,[owner,constatId]);
        await client.query(`UPDATE axiora.constats SET version=version+1,updated_at=clock_timestamp() WHERE owner_uid=$1 AND id=$2`,[owner,constatId]);
        return metadata;
      });
    },
    async recordDamageAnalysis(owner, constatId, scanId, input) {
      const annotation = decodeContent(input.annotation.toString('base64'), 'image/jpeg');
      await transaction(pool, async client => {
        const link = await client.query(`SELECT 1
          FROM axiora.constats c
          JOIN axiora.constat_scan_links l ON l.owner_uid = c.owner_uid AND l.constat_id = c.id
          JOIN axiora.document_scans s ON s.owner_uid = l.owner_uid AND s.id = l.scan_id
          JOIN axiora.evidence_files f ON f.owner_uid = s.owner_uid AND f.id = s.file_id
          JOIN axiora.official_form_parties p ON p.owner_uid = c.owner_uid AND p.constat_id = c.id AND p.side = 'A'
          WHERE c.owner_uid = $1 AND c.id = $2 AND s.id = $3 AND f.sha256 = $4
            AND l.purpose = 'photo' AND s.scan_type = 'vehicle_photo' AND f.state = 'ready'
            AND c.status = 'draft' AND c.approval_status = 'none' AND c.submitted_at IS NULL
            AND to_jsonb(c)->>'discarded_at' IS NULL
            AND jsonb_array_length(p.signature) = 0 FOR UPDATE OF c`,
        [owner, constatId, scanId, input.sourceHash]);
        if (!link.rows.length) throw new ConstatError(409, 'Photo absent or draft no longer editable');
        const current = await client.query(`SELECT 1 FROM axiora.ai_analyses
          WHERE owner_uid = $1 AND scan_id = $2 AND kind = 'damage' AND request_id = $3`,
        [owner, scanId, input.requestId]);
        if (current.rows.length) return;
        await client.query(`INSERT INTO axiora.ai_analyses
          (id, owner_uid, scan_id, kind, request_id, status, engine, contract_version, result, completed_at)
          VALUES ($1,$2,$3,'damage',$4,'completed','PanelPilot','1',$5::jsonb,clock_timestamp())`,
        [randomUUID(), owner, scanId, input.requestId, JSON.stringify({
          metadata: input.metadata, annotation: annotation.toString('base64'),
        })]);
      });
    },
    async read(owner, constatId, scanId, actor = owner, annotation = false) {
      if (!safeId(owner) || !safeId(constatId) || !safeId(scanId)) throw new ConstatError(404, 'Evidence not found');
      const row = await transaction(pool, async client => {
        if (actor !== owner) {
          const access = await client.query(`SELECT 1 FROM axiora.constats c
            JOIN axiora.constat_parties p ON p.owner_uid = c.owner_uid AND p.constat_id = c.id
            WHERE c.owner_uid = $1 AND c.id = $2 AND c.status = 'submitted'
              AND p.side = 'B' AND p.user_uid = $3`, [owner, constatId, actor]);
          if (!access.rows.length) throw new ConstatError(404, 'Evidence not found');
        }
        const result = await client.query<{ storage_key: string; content_type: string; sha256: string; byte_length: number }>(
          `SELECT f.storage_key, f.content_type, f.sha256, f.byte_length
             FROM axiora.constat_scan_links l
             JOIN axiora.document_scans s ON s.owner_uid = l.owner_uid AND s.id = l.scan_id
             JOIN axiora.evidence_files f ON f.owner_uid = s.owner_uid AND f.id = s.file_id
            WHERE l.owner_uid = $1 AND l.constat_id = $2 AND l.scan_id = $3 AND f.state = 'ready'
              AND EXISTS (SELECT 1 FROM axiora.constats c
                WHERE c.owner_uid = l.owner_uid AND c.id = l.constat_id AND to_jsonb(c)->>'discarded_at' IS NULL)`,
          [owner, constatId, scanId]);
        if (!result.rows[0]) throw new ConstatError(404, 'Evidence not found');
        if (annotation) {
          const stored = await client.query<{ image: string }>(`SELECT result->>'annotation' AS image
            FROM axiora.ai_analyses WHERE owner_uid = $1 AND scan_id = $2 AND kind = 'damage'
              AND status = 'completed' AND jsonb_typeof(result->'annotation') = 'string'
            ORDER BY created_at DESC, id DESC LIMIT 1`, [owner, scanId]);
          if (!stored.rows[0]?.image) throw new ConstatError(404, 'Evidence not found');
          return { ...result.rows[0], annotation: stored.rows[0].image };
        }
        return result.rows[0];
      });
      if ('annotation' in row) {
        const bytes = decodeContent(row.annotation, 'image/jpeg');
        return {
          resource: resource(owner, constatId, scanId, 'image/jpeg', createHash('sha256').update(bytes).digest('hex'), bytes.length),
          bytes
        };
      }
      const file = await readFile(join(root, owner, constatId, `${scanId}.bin`)).catch(() => {
        throw new ConstatError(404, 'Evidence not found');
      });
      const hash = createHash('sha256').update(file).digest('hex');
      if (hash !== row.sha256 || file.length !== Number(row.byte_length)) {
        throw new ConstatError(409, 'Evidence integrity check failed');
      }
      return { resource: resource(owner, constatId, scanId, row.content_type, row.sha256, Number(row.byte_length)), bytes: file };
    }
  };
}

