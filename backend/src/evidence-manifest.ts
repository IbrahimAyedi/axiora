import type { AuthClient } from './auth.js';

// Called only after aggregate authorization, inside its read transaction.
export async function evidenceManifest(client: AuthClient, owner: string, constatId: string) {
  const result = await client.query<Record<string, unknown>>(`SELECT s.id, s.scan_type, s.created_at,
      l.purpose, l.position, f.storage_provider, f.storage_key, f.content_type, f.sha256, f.byte_length,
      a.metadata AS damage
    FROM axiora.constat_scan_links l
    JOIN axiora.document_scans s ON s.owner_uid = l.owner_uid AND s.id = l.scan_id
    JOIN axiora.evidence_files f ON f.owner_uid = s.owner_uid AND f.id = s.file_id
    LEFT JOIN LATERAL (
      SELECT result->'metadata' AS metadata FROM axiora.ai_analyses
      WHERE owner_uid = s.owner_uid AND scan_id = s.id AND kind = 'damage'
        AND status = 'completed' AND jsonb_typeof(result->'metadata') = 'object'
      ORDER BY created_at DESC, id DESC LIMIT 1
    ) a ON s.scan_type = 'vehicle_photo'
    WHERE l.owner_uid = $1 AND l.constat_id = $2 AND f.state = 'ready'
    ORDER BY l.position, s.id`, [owner, constatId]);
  return result.rows.map(row => ({
    id: row.id, userId: owner, scanType: row.scan_type, purpose: row.purpose,
    status: 'completed', uploadStatus: 'uploaded', source: 'local-backend',
    ...(row.damage ? { extractedData: row.damage } : {}),
    createdAt: row.created_at,
    evidence: { version: 1, constatId, storageProvider: row.storage_provider,
      storageKey: row.storage_key, contentType: row.content_type,
      sha256: row.sha256, byteLength: Number(row.byte_length) }
  }));
}
