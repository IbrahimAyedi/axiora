import assert from 'node:assert/strict';
import type { AuthClient, AuthQueryResult } from '../auth.js';

type Row = Record<string, unknown>;
// In-memory SQL boundary only. No pg import, environment file or database connection.
export class DraftDatabase implements AuthClient {
  rows = new Map<string, Row>();
  forms = new Map<string, Row>();
  parties = new Map<string, Row>();
  revisions = new Map<string, Row>();
  circumstances = new Map<string, Row>();
  witnesses = new Map<string, Row>();
  primaryProfiles = new Map<string, Row>();
  queries: Array<{ text: string; values: readonly unknown[] }> = [];
  fail = '';
  failRollback = false;
  discarded = false;
  releases = 0;
  private before?: string;
  private discardedDrafts = new Set<string>();
  auditedDrafts = new Set<string>();
  async connect() { return this; }
  release(error?: Error) { this.releases++; this.discarded = !!error; }
  async query<T = Row>(sql: string, values: readonly unknown[] = []): Promise<AuthQueryResult<T>> {
    assert.equal(values.length, Math.max(0, ...[...sql.matchAll(/\$(\d+)/g)].map(m => Number(m[1]))));
    this.queries.push({ text: sql, values });
    if (this.fail && sql.includes(this.fail) || this.failRollback && sql === 'ROLLBACK') throw new Error('synthetic-private-sql-error');
    let rows: Row[] = [];
    let rowCount = 0;
    const key = `${values[0]}/${values[1]}`;
    if (sql.startsWith('BEGIN')) {
      this.before = JSON.stringify([...[this.rows, this.forms, this.parties, this.revisions, this.circumstances, this.witnesses].map(m => [...m])]);
    } else if (sql === 'ROLLBACK' && this.before) {
      const maps = JSON.parse(this.before).map((items: [string, Row][]) => new Map(items));
      [this.rows, this.forms, this.parties, this.revisions, this.circumstances, this.witnesses] = maps;
    } else if (sql === 'COMMIT') {
      for (const k of this.rows.keys()) {
        assert.ok(this.revisions.has(k), 'revision zero required at commit');
        assert.ok(this.parties.has(`${k}/A`), 'party A required at commit');
      }
    } else if (sql.startsWith('INSERT INTO axiora.constats ')) {
      this.rows.set(key, { id: values[1], status: 'draft', approval_status: 'none', submitted_at: null,
        version: 1, current_revision: 0, latitude: null, longitude: null }); rowCount = 1;
      const columns = sql.match(/\(([^)]+)\)/)![1].split(',').map(s => s.trim());
      for (let i = 2; i < columns.length; i++) this.rows.get(key)![columns[i]] = values[i];
    } else if (sql.startsWith('INSERT INTO axiora.constat_parties ')) {
      this.parties.set(`${key}/A`, { user_uid: values[0] });
      this.parties.set(`${key}/B`, { user_uid: null }); rowCount = 2;
    } else if (sql.startsWith('INSERT INTO axiora.official_forms ')) {
      this.forms.set(key, { schema_version: 1, complementary: {}, has_injuries: false, has_other_material_damage: false, sketch: [] }); rowCount = 1;
    } else if (sql.startsWith('INSERT INTO axiora.official_form_parties ')) {
      for (const side of ['A', 'B']) Object.assign(this.parties.get(`${key}/${side}`)!, { side, signature: [], owner_details: {} }); rowCount = 2;
    } else if (sql.startsWith('INSERT INTO axiora.constat_revisions')) {
      this.revisions.set(key, { content: values[2], hash: values[3] }); rowCount = 1;
    } else if (sql.startsWith('DELETE FROM axiora.constat_')) {
      const map = sql.includes('constat_witnesses') ? this.witnesses : this.circumstances;
      for (const [k,row] of map) if (k.startsWith(key+'/') && (values.length===2 || row.side===values[2])) map.delete(k);
    } else if (sql.startsWith('INSERT INTO axiora.constat_party_circumstances')) {
      this.circumstances.set(`${key}/${values[2]}/${values[3]}`,{side:values[2],circumstance_code:values[3]}); rowCount=1;
    } else if (sql.startsWith('INSERT INTO axiora.constat_witnesses')) {
      this.witnesses.set(`${key}/${values[2]}`,{name:values[3],address:values[4],phone_number:values[5],passenger_of:values[6]});rowCount=1;
    } else if (sql.startsWith('UPDATE axiora.constat_parties SET profile_owner_uid')) {
      const row = this.parties.get(`${key}/A`);
      if (row) {
        for (const [index, column] of ['profile_owner_uid', 'driver_profile_id', 'vehicle_profile_id', 'insurance_profile_id',
          'driver_snapshot', 'vehicle_snapshot', 'insurance_snapshot'].entries()) {
          row[column] = index >= 4 && values[index + 2] !== null ? JSON.parse(values[index + 2] as string) : values[index + 2];
        }
        rowCount = 1;
      }
    } else if (sql.startsWith('UPDATE axiora.')) {
      assert.match(sql, /WHERE owner_uid = \$1 AND (?:constat_id|id) = \$2/);
      const main = sql.startsWith('UPDATE axiora.constats ');
      const row = main ? this.rows.get(key) : sql.startsWith('UPDATE axiora.official_forms ')
        ? this.forms.get(key) : this.parties.get(`${key}/${values.at(-1)}`);
      if (row && (!main || row.status === 'draft' && row.approval_status === 'none' && !row.submitted_at && !row.finalized)) {
        for (const match of sql.matchAll(/(\w+) = \$(\d+)/g)) {
          if (sql.indexOf(match[0]) > sql.indexOf('WHERE')) continue;
          const value = values[Number(match[2]) - 1];
          row[match[1]] = ['sketch', 'signature', 'complementary'].includes(match[1]) ? JSON.parse(value as string) : value;
        }
        if (main) row.version = Number(row.version) + 1;
        rowCount = 1;
      }
    } else if (sql.startsWith('SELECT axiora.discard_unsubmitted_constat(')) {
      const row = this.rows.get(key);
      if (row && (row.status !== 'draft' || row.approval_status !== 'none')) {
        throw Object.assign(new Error('Synthetic protection'), { code: '23514' });
      }
      if (row) {
        if (this.auditedDrafts.has(key)) row.discarded_at = '2026-11-14T00:00:00Z';
        else this.rows.delete(key);
        this.discardedDrafts.add(key);
      }
      rows = [{ discarded: this.discardedDrafts.has(key) }];
      rowCount = 1;
    } else if (sql.startsWith('SELECT')) {
      if (sql.includes('FROM axiora.user_primary_profiles u')) {
        assert.match(sql, /WHERE u.owner_uid = \$1/);
        return { rows: structuredClone(this.primaryProfiles.has(String(values[0])) ? [this.primaryProfiles.get(String(values[0]))!] : []) as T[], rowCount: this.primaryProfiles.has(String(values[0])) ? 1 : 0 };
      }
      assert.match(sql, /WHERE \(?(?:l\.)?owner_uid\s*=\s*\$1/);
      if (sql.includes('row_to_json(f)')) {
        const row = this.parties.get(`${key}/A`);
        rows = [{
          form: this.forms.get(key) ?? null,
          parties: ['A', 'B'].map(side => this.parties.get(`${key}/${side}`)).filter(Boolean),
          circumstances: [...this.circumstances].filter(([k])=>k.startsWith(key+'/')).map(([,r])=>r),
          witnesses: [...this.witnesses].filter(([k])=>k.startsWith(key+'/')).map(([,r])=>r),
          capture: row ? Object.fromEntries(['profile_owner_uid', 'driver_profile_id', 'vehicle_profile_id', 'insurance_profile_id',
            'driver_snapshot', 'vehicle_snapshot', 'insurance_snapshot'].map(k => [k, row[k] ?? null])) : null,
        }];
      } else if (sql.includes('LIMIT $2 OFFSET $3')) {
        rows = [...this.rows].filter(([k, row]) => {
          const own = k.startsWith(`${values[0]}/`);
          const received = row.status === 'submitted' && this.parties.get(`${k}/B`)?.user_uid === values[0];
          return (own || received) && !row.discarded_at;
        }).map(([k, row]) => ({ ...row, party_b_owner_uid: k.startsWith(`${values[0]}/`) ? null : k.split('/')[0] }))
          .slice(Number(values[2]), Number(values[2]) + Number(values[1]));
      } else if (sql.includes('FROM axiora.constat_parties')) {
        const row = this.parties.get(`${key}/A`);
        if (row) rows = [Object.fromEntries(['profile_owner_uid', 'driver_profile_id', 'vehicle_profile_id', 'insurance_profile_id',
          'driver_snapshot', 'vehicle_snapshot', 'insurance_snapshot'].map(k => [k, row[k] ?? null]))];
      } else if (sql.includes('FROM axiora.constat_scan_links')) {
        rows = [];
      } else if (sql.includes('FROM axiora.constat_party_circumstances')) {
        rows = [...this.circumstances].filter(([k])=>k.startsWith(key+'/')).map(([,r])=>r);
      } else if (sql.includes('FROM axiora.constat_witnesses')) {
        rows = [...this.witnesses].filter(([k])=>k.startsWith(key+'/')).map(([,r])=>r);
      } else if (sql.includes('FROM axiora.official_form_parties')) {
        rows = ['A', 'B'].map(side => this.parties.get(`${key}/${side}`)).filter(Boolean) as Row[];
      } else if (sql.includes('FROM axiora.official_forms')) {
        if (this.forms.has(key)) rows = [this.forms.get(key)!];
      } else {
        const row = this.rows.get(key);
        if (row && (!sql.includes("'discarded_at' IS NULL") || !row.discarded_at)) rows = [row];
      }
      if (sql.includes('FOR UPDATE')) rows = rows.map(row => ({ ...row, is_editable: !row.finalized }));
      rows = structuredClone(rows); rowCount = rows.length;
    } else throw new Error('Unexpected statement');
    return { rows: rows as T[], rowCount };
  }
}
