import { evidenceManifest } from './evidence-manifest.js';
import { createHash, randomUUID } from 'node:crypto';
import type { AuthClient, AuthPool } from './auth.js';
import { captureInitialProfiles, resolveInitialProfiles } from './profile-capture.js';

export class ConstatError extends Error {
  readonly statusCode: number;
  readonly code?: string;
  constructor(statusCode: number, message: string, code?: string) {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
  }
}
type Data = Record<string, unknown>;
// These exact UTF-8 bytes are served by all single-resource routes (no response schema/encoding).
export function constatRepresentation(constat: Data): string { return JSON.stringify({ constat }); }
export function constatETag(constat: Data): string {
  return '"' + createHash('sha256').update(constatRepresentation(constat), 'utf8').digest('hex') + '"';
}
function requireMatch(header: string | undefined, current: Data) {
  if (header === undefined) throw new ConstatError(428, 'If-Match required; read the constat and retry with its ETag');
  const value = header.trim();
  // Bounded single entity-tag profile; lists and wildcard deliberately unsupported.
  if (value.length > 512 || !/^(?:W\/)?"[\x21\x23-\x7e\x80-\xff]*"$/.test(value)) {
    throw new ConstatError(400, 'If-Match requires one concrete entity-tag; lists and wildcard unsupported');
  }
  if (value.startsWith('W/') || value !== constatETag(current)) {
    throw new ConstatError(412, 'Constat changed; read it again before retrying');
  }
}
const text = { type: ['string', 'null'], maxLength: 4000, pattern: '^[^\\u0000]*$' };
const date = { type: ['string', 'null'], format: 'date' };
const coordinate = (min: number, max: number) => ({ type: ['number', 'null'], minimum: min, maximum: max });
const object = (properties: Data) => ({ type: 'object', additionalProperties: false, properties });
const points = { type: 'array', maxItems: 2000, items: {
  ...object({ x: { type: 'number', minimum: 0, maximum: 1 }, y: { type: 'number', minimum: 0, maximum: 1 }, startsStroke: { type: 'boolean' } }),
  required: ['x', 'y']
} };
export const mainFields = {
  accident_at: { type: ['string', 'null'], format: 'date-time' },
  accident_location: text, accident_description: text, notes: text,
  latitude: coordinate(-90, 90), longitude: coordinate(-180, 180)
};
export const circumstanceIds = [
  'PARKED', 'LEAVING_PARKING', 'ENTERING_PARKING', 'EXITING_PRIVATE_PLACE', 'ENTERING_PRIVATE_PLACE',
  'STOPPED_IN_TRAFFIC', 'SAME_LANE_SIDESWIPE', 'REAR_END_SAME_LANE', 'SAME_DIRECTION_DIFFERENT_LANE',
  'CHANGING_LANE', 'OVERTAKING', 'TURNING_RIGHT', 'TURNING_LEFT', 'REVERSING', 'ENTERING_ONCOMING_LANE',
  'COMING_FROM_RIGHT_AT_JUNCTION', 'FAILED_TO_OBSERVE_PRIORITY'
] as const;
// Only keys actually read by the Flutter review screen; no required fields.
const injuredPersonFields = Object.fromEntries(
  'firstName lastName description address injuryDetails careFacility'.split(' ').map(key => [key, text]));
export const complementaryFields = {
  injuredPeople: { type: 'array', items: object(injuredPersonFields) },
  ...Object.fromEntries(('detailedAccidentCircumstances otherMaterialDamageDetails authorityStation authorityType reportNumber '
    + 'driverCapacity usualGarage tripPurpose expertiseGarage expertisePhone creditorOrganization loadedWeight '
    + 'otherVehicleRegistration specialVehicleDetails specialInsuranceCompany specialInsurancePolicy '
    + 'otherDamageOwnerName otherDamageOwnerAddress declarationPlace').split(' ').map(key => [key, text])),
  ...Object.fromEntries(('policeIntervened hasGardeNationaleReport hasPoliceReport isStolenVehicle isPledgedVehicle '
    + 'isHeavyVehicle collidedWithOtherVehicle').split(' ').map(key => [key, { type: 'boolean' }])),
  isHabitualDriver: { type: ['boolean', 'null'] }, isEmployeeOfInsured: { type: ['boolean', 'null'] },
  driverDateOfBirth: date, expertiseAvailableAt: date, declarationDate: date,
  insuredSignature: points,
  habitualDriverDetails: object({ description: text }), expertiseDetails: object({ description: text })
};
const witnessesSchema = { type: 'array', maxItems: 100, items: object({
  name: text, address: text, phone_number: text, passenger_of: { type: 'string', enum: ['none', 'A', 'B'] }
}) };
export const partyFields = {
  ...Object.fromEntries(('driver_first_name driver_last_name driver_full_name driver_address license_number '
    + 'insured_first_name insured_last_name insured_address insured_phone_number insured_profession '
    + 'plate_number brand vehicle_type_or_model coming_from going_to company_name insurance_number agency '
    + 'apparent_damage observations').split(' ').map(key => [key, text])),
  license_issue_date: date, insurance_valid_from: date, insurance_valid_to: date,
  initial_impact_x: coordinate(0, 1), initial_impact_y: coordinate(0, 1), signature: points,
  circumstance_ids: { type: 'array', maxItems: 17, uniqueItems: true, items: { type: 'string', enum: circumstanceIds } }
};
export const formFields = { has_injuries: { type: 'boolean' }, has_other_material_damage: { type: 'boolean' }, sketch: points, complementary: object(complementaryFields) };
export const draftSchema = object({
  ...mainFields,
  official_form: object({ ...formFields, witnesses: witnessesSchema, party_a: object(partyFields), party_b: object(partyFields) })
});
export const idSchema = { type: 'string', minLength: 1, maxLength: 128, pattern: '^[A-Za-z0-9_-]+$' };

function assertPair(data: Data, a: string, b: string) {
  if ((data[a] == null) !== (data[b] == null)) throw new ConstatError(400, 'Invalid draft input');
}
function validateMerged(main: Data, parties: Data[]) {
  assertPair(main, 'latitude', 'longitude');
  for (const party of parties) {
    assertPair(party, 'initial_impact_x', 'initial_impact_y');
    if (party.insurance_valid_from && party.insurance_valid_to
      && String(party.insurance_valid_to) < String(party.insurance_valid_from)) {
      throw new ConstatError(400, 'Invalid draft input');
    }
  }
}
function selected(data: Data, fields: Data): Data {
  return Object.fromEntries(Object.keys(fields).filter(key => Object.hasOwn(data, key)).map(key => [key, data[key]]));
}
const mainProjection = 'id, reference_number, status, approval_status, accident_at, accident_location, accident_description, notes, latitude, longitude, version, current_revision, schema_version, client_request_id, submitted_at, approval_requested_at, approval_response, approval_responded_at, created_at, updated_at';
const partyColumns = Object.fromEntries(Object.entries(partyFields).filter(([key]) => key !== 'circumstance_ids'));
const partyProjection = [...Object.keys(partyColumns), 'owner_details'].map(key => ['license_issue_date', 'insurance_valid_from', 'insurance_valid_to'].includes(key)
  ? `${key}::text AS ${key}` : key).join(', ');
const editable = `status = 'draft' AND approval_status = 'none' AND submitted_at IS NULL
  AND NOT EXISTS (SELECT 1 FROM axiora.constat_admin_decisions d WHERE d.owner_uid = constats.owner_uid AND d.constat_id = constats.id)`;

// SQL identifiers below come exclusively from the fixed field maps, never from a request key.
async function updateFields(client: AuthClient, table: string, owner: string, id: string, data: Data, fields: Data, side?: string) {
  const patch = selected(data, fields);
  const keys = Object.keys(patch);
  if (!keys.length) return;
  const values: unknown[] = [owner, id, ...keys.map(key => patch[key] !== null && typeof patch[key] === 'object' ? JSON.stringify(patch[key]) : patch[key])];
  const sidePredicate = side ? ` AND side = $${values.push(side)}` : '';
  const result = await client.query(`UPDATE axiora.${table} SET ${keys.map((key, index) => `${key} = $${index + 3}`).join(', ')}
    WHERE owner_uid = $1 AND constat_id = $2${sidePredicate}`, values);
  if (result.rowCount !== 1) throw new ConstatError(409, 'Draft form requires reconciliation');
}

export function createConstatService(pool: AuthPool) {
  async function transaction<T>(write: boolean, operation: (client: AuthClient) => Promise<T>): Promise<T> {
    let client: AuthClient | undefined;
    let broken: Error | undefined;
    try {
      client = await pool.connect();
      await client.query(write ? 'BEGIN' : 'BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const result = await operation(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      if (client) {
        try { await client.query('ROLLBACK'); } catch { broken = new Error('Draft rollback failed'); }
      }
      if (error instanceof ConstatError && !broken) throw error;
      throw new ConstatError(500, 'Constats unavailable');
    } finally { client?.release(broken); }
  }
  async function read(client: AuthClient, owner: string, id: string): Promise<Data> {
    const result = await client.query<Data>(`SELECT ${mainProjection}, is_auto_filled, to_jsonb(constats)->>'discarded_at' AS discarded_at
      FROM axiora.constats WHERE owner_uid = $1 AND id = $2`, [owner, id]);
    const row = result.rows[0];
    if (!row) throw new ConstatError(404, 'Constat not found');
    const { discarded_at, ...constat } = row;
    if (discarded_at != null) throw new ConstatError(410, 'Draft discarded');
    const { rows: [detail] } = await client.query<{
      form: Data | null; parties: Data[]; circumstances: Data[]; witnesses: Data[]; capture: Data | null;
    }>(`SELECT
      (SELECT row_to_json(f) FROM (SELECT schema_version, has_injuries, has_other_material_damage, sketch, complementary
        FROM axiora.official_forms WHERE owner_uid = $1 AND constat_id = $2) f) AS form,
      ARRAY(SELECT row_to_json(p) FROM (SELECT side, ${partyProjection} FROM axiora.official_form_parties
        WHERE owner_uid = $1 AND constat_id = $2 ORDER BY side) p) AS parties,
      ARRAY(SELECT row_to_json(c) FROM (SELECT side, circumstance_code FROM axiora.constat_party_circumstances
        WHERE owner_uid = $1 AND constat_id = $2 ORDER BY circumstance_code) c) AS circumstances,
      ARRAY(SELECT row_to_json(w) FROM (SELECT name, address, phone_number, passenger_of FROM axiora.constat_witnesses
        WHERE owner_uid = $1 AND constat_id = $2 ORDER BY position) w) AS witnesses,
      (SELECT row_to_json(a) FROM (SELECT profile_owner_uid, driver_profile_id, vehicle_profile_id, insurance_profile_id,
          driver_snapshot, vehicle_snapshot, insurance_snapshot FROM axiora.constat_parties
        WHERE owner_uid = $1 AND constat_id = $2 AND side = 'A') a) AS capture`, [owner, id]);
    let extra: Data = {};
    if (result.rows[0].status === 'submitted') {
      const b = await client.query<Data>(`SELECT user_uid, target_insurance_snapshot->>'coverageAtAccident' AS coverage_at_accident,
        (SELECT decision FROM axiora.constat_admin_decisions WHERE owner_uid=$1 AND constat_id=$2) AS admin_review_status
        FROM axiora.constat_parties WHERE owner_uid=$1 AND constat_id=$2 AND side='B'`,[owner,id]);
      const corrections = await client.query<Data>(`SELECT id,cycle,requested_by,reason,requested_at,resolved_by,resolved_at,base_revision,resolved_revision
        FROM axiora.constat_corrections WHERE owner_uid=$1 AND constat_id=$2 ORDER BY cycle`,[owner,id]);
      extra = {party_b_uid:b.rows[0]?.user_uid,admin_review_status:b.rows[0]?.admin_review_status,corrections:corrections.rows};
      if (b.rows[0]?.coverage_at_accident != null) extra.coverage_at_accident = b.rows[0].coverage_at_accident;
    }
    return { ...constat, ...extra, media: await evidenceManifest(client, owner, id), party_a_profiles: detail.capture, official_form: detail.form ? {
      ...detail.form, witnesses: detail.witnesses,
      ...Object.fromEntries(detail.parties.map(({ side, ...party }) => [side === 'A' ? 'party_a' : 'party_b', { ...party,
        circumstance_ids: circumstanceIds.filter(code => detail.circumstances.some(r => r.side === side && r.circumstance_code === code)) }]))
    } : null };
  }
  async function apply(client: AuthClient, owner: string, id: string, payload: Data, current: Data, initial = false, predicate = editable) {
    const form = (payload.official_form ?? {}) as Data;
    const oldForm = (current.official_form ?? {}) as Data;
    validateMerged({ ...current, ...selected(payload, mainFields) }, ['party_a', 'party_b'].map(key => ({
      ...(oldForm[key] as Data ?? {}), ...(form[key] as Data ?? {})
    })));
    const patch = selected(payload, mainFields);
    const keys = Object.keys(patch);
    if (!initial) {
      const result = await client.query(`UPDATE axiora.constats SET version = version + 1${keys.map((key, i) => `, ${key} = $${i + 3}`).join('')}
        WHERE owner_uid = $1 AND id = $2 AND ${predicate}`, [owner, id, ...Object.values(patch)]);
      if (result.rowCount !== 1) throw new ConstatError(409, 'Constat is not an editable draft');
    }
    const formPatch = { ...form };
    if (Object.hasOwn(form, 'complementary')) {
      // Merge only supplied keys, retaining legacy JSON keys without accepting them from clients.
      const incoming = form.complementary as Data;
      const old = (oldForm.complementary ?? {}) as Data;
      if (Object.hasOwn(incoming, 'injuredPeople') && (incoming.injuredPeople as Data[]).length > 0) {
        // No stable person ID exists. Never merge unknown medical data by array position,
        // nor silently discard it through a replacement with a closed-schema DTO.
        const previous = old.injuredPeople;
        if (previous !== undefined && (!Array.isArray(previous) || previous.some(person =>
          !person || typeof person !== 'object' || Array.isArray(person)
          || Object.keys(person).some(key => !Object.hasOwn(injuredPersonFields, key))))) {
          throw new ConstatError(409, 'Historical injured-person data requires reconciliation');
        }
      }
      const merged = { ...old, ...incoming };
      for (const key of ['habitualDriverDetails', 'expertiseDetails']) {
        if (Object.hasOwn(incoming, key)) merged[key] = { ...(old[key] as Data ?? {}), ...(incoming[key] as Data) };
      }
      formPatch.complementary = merged;
    }
    await updateFields(client, 'official_forms', owner, id, formPatch, formFields);
    for (const [key, side] of [['party_a', 'A'], ['party_b', 'B']]) {
      const party = (form[key] ?? {}) as Data;
      await updateFields(client, 'official_form_parties', owner, id, party, partyColumns, side);
      if (Object.hasOwn(party, 'circumstance_ids')) {
        await client.query('DELETE FROM axiora.constat_party_circumstances WHERE owner_uid = $1 AND constat_id = $2 AND side = $3', [owner, id, side]);
        for (const code of party.circumstance_ids as string[]) {
          await client.query(`INSERT INTO axiora.constat_party_circumstances(owner_uid,constat_id,side,circumstance_code)
            VALUES($1,$2,$3,$4)`, [owner, id, side, code]);
        }
      }
    }
    if (Object.hasOwn(form, 'witnesses')) {
      await client.query('DELETE FROM axiora.constat_witnesses WHERE owner_uid = $1 AND constat_id = $2', [owner, id]);
      for (const [position, witness] of (form.witnesses as Data[]).entries()) {
        await client.query(`INSERT INTO axiora.constat_witnesses(owner_uid,constat_id,position,name,address,phone_number,passenger_of)
          VALUES($1,$2,$3,$4,$5,$6,$7)`, [owner, id, position, witness.name ?? null, witness.address ?? null,
          witness.phone_number ?? null, witness.passenger_of ?? 'none']);
      }
    }
  }
  return {
    discard: (owner: string, id: string) => transaction(true, async client => {
      try {
        const result = await client.query<{ discarded: boolean }>(
          'SELECT axiora.discard_unsubmitted_constat($1, $2) AS discarded', [owner, id]);
        if (!result.rows[0]?.discarded) throw new ConstatError(404, 'Constat not found');
      } catch (error) {
        const code = (error as { code?: string })?.code;
        if (code === '23514' || code === '23503') {
          throw new ConstatError(409, 'Constat cannot be discarded');
        }
        if (code === '42883' || code === '42501') {
          throw new ConstatError(503, 'Draft discard unavailable');
        }
        throw error;
      }
    }),
    create: (owner: string, payload: Data) => transaction(true, async client => {
      const id = randomUUID();
      const form = (payload.official_form ?? {}) as Data;
      validateMerged(payload, [(form.party_a ?? {}) as Data, (form.party_b ?? {}) as Data]);
      const capture = await resolveInitialProfiles(client, owner);
      const patch = { ...selected(payload, mainFields), is_auto_filled: capture.isAutoFilled };
      const keys = Object.keys(patch);
      await client.query(`INSERT INTO axiora.constats (owner_uid, id${keys.map(key => `, ${key}`).join('')})
        VALUES ($1, $2${keys.map((_, index) => `, $${index + 3}`).join('')})`, [owner, id, ...Object.values(patch)]);
      await client.query(`INSERT INTO axiora.constat_parties (owner_uid, constat_id, side, user_uid)
        VALUES ($1, $2, 'A', $1), ($1, $2, 'B', NULL)`, [owner, id]);
      await captureInitialProfiles(client, owner, id, capture);
      await client.query('INSERT INTO axiora.official_forms (owner_uid, constat_id, schema_version) VALUES ($1, $2, 1)', [owner, id]);
      await client.query(`INSERT INTO axiora.official_form_parties (owner_uid, constat_id, side)
        VALUES ($1, $2, 'A'), ($1, $2, 'B')`, [owner, id]);
      await apply(client, owner, id, payload, {}, true);
      const draft = await read(client, owner, id);
      // Revision zero is the immutable initial draft snapshot, not a submission.
      const content = JSON.stringify(draft);
      await client.query(`INSERT INTO axiora.constat_revisions
        (owner_uid, constat_id, revision, content, schema_version, content_sha256, created_by)
        VALUES ($1, $2, 0, $3, 1, $4, $1)`, [owner, id, content, createHash('sha256').update(content).digest('hex')]);
      return draft;
    }),
    recapture: (owner: string, id: string, kind: 'driver' | 'vehicle' | 'insurance', ifMatch?: string) => transaction(true, async client => {
      if (!['driver','vehicle','insurance'].includes(kind)) throw new ConstatError(400,'Invalid recapture kind');
      const locked=await client.query<Data>(`SELECT status,approval_status FROM axiora.constats WHERE owner_uid=$1 AND id=$2 AND to_jsonb(constats)->>'discarded_at' IS NULL FOR UPDATE`,[owner,id]);
      if (!locked.rows[0]) throw new ConstatError(404,'Constat not found');
      if (locked.rows[0].status!=='draft' || locked.rows[0].approval_status!=='none') throw new ConstatError(409,'Recapture requires an editable draft');
      const before=await read(client,owner,id);requireMatch(ifMatch,before);
      const capture=await resolveInitialProfiles(client,owner);
      const index=['driver','vehicle','insurance'].indexOf(kind), profile=capture.snapshots[index];
      if (!profile || profile.verificationStatus !== 'confirmed') throw new ConstatError(409,'Confirmed primary profile required');
      await client.query(`UPDATE axiora.constat_parties SET profile_owner_uid=$1, ${kind}_profile_id=$3, ${kind}_snapshot=$4
        WHERE owner_uid=$1 AND constat_id=$2 AND side='A'`,[owner,id,capture.ids[index],JSON.stringify(profile)]);
      await client.query(`UPDATE axiora.official_form_parties SET signature='[]'::jsonb WHERE owner_uid=$1 AND constat_id=$2 AND side='A'`,[owner,id]);
      await client.query(`UPDATE axiora.constats SET version=version+1,is_auto_filled=true,updated_at=clock_timestamp() WHERE owner_uid=$1 AND id=$2`,[owner,id]);
      await client.query(`INSERT INTO axiora.workflow_events(id,owner_uid,constat_id,actor_uid,event_type,aggregate_version,from_state,to_state,metadata)
        SELECT $3,$1,$2,$1,'profile_recaptured',version,'draft','draft',$4 FROM axiora.constats WHERE owner_uid=$1 AND id=$2`,
        [owner,id,randomUUID(),JSON.stringify({kind,profileId:capture.ids[index]})]);
      return read(client,owner,id);
    }),
    resubmitCorrection: (owner: string,id: string,payload: Data,requestId: string,baseRevision: number,signature: unknown,requestKey: string,ifMatch?: string,recapture: Array<{kind: string;id:string;updatedAt:string}> = []) => transaction(true,async client=>{
      if (!requestKey || requestKey.trim().length<16 || requestKey.length>256 || !Array.isArray(signature) || !signature.length || signature.length>2000
        || signature.some(p=>!p || typeof p.x!=='number' || typeof p.y!=='number' || !(p.x>=0&&p.x<=1&&p.y>=0&&p.y<=1) || (p.startsStroke!==undefined && typeof p.startsStroke!=='boolean')))
        throw new ConstatError(400,'A new signature and stable request key are required');
      const form=(payload.official_form??{}) as Data;
      if (Object.hasOwn(form,'party_b')) throw new ConstatError(403,'A cannot rewrite party B during correction');
      const locked=await client.query<Data>(`SELECT * FROM axiora.constats WHERE owner_uid=$1 AND id=$2 AND to_jsonb(constats)->>'discarded_at' IS NULL FOR UPDATE`,[owner,id]);
      const c=locked.rows[0];if(!c)throw new ConstatError(404,'Constat not found');
      const canonical=(value: any): any => Array.isArray(value)?value.map(canonical):value && typeof value==='object'?Object.fromEntries(Object.keys(value).sort().map(k=>[k,canonical(value[k])])):value;
      const fingerprint=createHash('sha256').update(JSON.stringify(canonical({payload,requestId,baseRevision,signature,recapture}))).digest('hex');
      const operation='constat_correction:'+id;
      const replay=await client.query<Data>(`SELECT request_sha256,response_body FROM axiora.api_idempotency WHERE actor_uid=$1 AND operation=$2 AND request_key=$3`,[owner,operation,requestKey]);
      if(replay.rows[0]) {if(replay.rows[0].request_sha256!==fingerprint)throw new ConstatError(409,'Idempotency key reused with different correction');return replay.rows[0].response_body as Data;}
      if(c.status!=='submitted'||c.approval_status!=='correction')throw new ConstatError(409,'Constat is not awaiting correction');
      if(c.current_revision!==baseRevision)throw new ConstatError(412,'Correction revision changed');
      const before=await read(client,owner,id);requireMatch(ifMatch,before);
      const correction=await client.query<Data>(`SELECT id,cycle FROM axiora.constat_corrections WHERE owner_uid=$1 AND constat_id=$2 AND id=$3 AND resolved_at IS NULL AND base_revision=$4 FOR UPDATE`,[owner,id,requestId,baseRevision]);
      if(!correction.rows[0])throw new ConstatError(409,'Active correction does not match');
      if(recapture.length>3 || new Set(recapture.map(r=>r.kind)).size!==recapture.length)throw new ConstatError(400,'Invalid correction recapture');
      if(recapture.length) {
        const captures=await resolveInitialProfiles(client,owner);
        for(const requested of recapture) {
          const i=['driver','vehicle','insurance'].indexOf(requested.kind);
          const selected=i<0?null:captures.snapshots[i];
          if(!selected || selected.verificationStatus!=='confirmed' || captures.ids[i]!==requested.id || selected.updatedAt!==requested.updatedAt)
            throw new ConstatError(412,'Confirmed recapture profile changed');
          await client.query(`UPDATE axiora.constat_parties SET profile_owner_uid=$1, ${requested.kind}_profile_id=$3, ${requested.kind}_snapshot=$4 WHERE owner_uid=$1 AND constat_id=$2 AND side='A'`,[owner,id,requested.id,JSON.stringify(selected)]);
        }
      }
      // Apply the reviewed payload, but never permit a client to carry forward an old B signature.
      const reviewed={...payload,official_form:{...form,party_a:{...(form.party_a as Data??{}),signature}}};
      await apply(client,owner,id,reviewed,before,false,"status='submitted' AND approval_status='correction'");
      await client.query(`UPDATE axiora.official_form_parties SET signature='[]'::jsonb WHERE owner_uid=$1 AND constat_id=$2 AND side='B'`,[owner,id]);
      await client.query(`UPDATE axiora.constat_parties SET confirmed_at=NULL,confirmed_by=NULL,confirmed_revision=NULL,rejected_at=NULL,rejected_by=NULL,rejection_reason=NULL,
        driver_snapshot=CASE WHEN driver_snapshot IS NULL THEN NULL ELSE driver_snapshot - 'signature' END
        WHERE owner_uid=$1 AND constat_id=$2 AND side='B'`,[owner,id]);
      const next=baseRevision+1,snapshot:Data={};
      snapshot.constat=(await client.query<Data>('SELECT * FROM axiora.constats WHERE owner_uid=$1 AND id=$2',[owner,id])).rows[0];
      for(const [table,order] of [['official_forms',''],['official_form_parties',' ORDER BY side'],['constat_parties',' ORDER BY side'],['constat_party_circumstances',' ORDER BY side,circumstance_code'],['constat_witnesses',' ORDER BY position'],['constat_scan_links',' ORDER BY purpose,position']])
        snapshot[table]=(await client.query<Data>(`SELECT * FROM axiora.${table} WHERE owner_uid=$1 AND constat_id=$2${order}`,[owner,id])).rows;
      const content=JSON.stringify(snapshot);
      await client.query(`INSERT INTO axiora.constat_revisions(owner_uid,constat_id,revision,content,schema_version,content_sha256,created_by) VALUES($1,$2,$3,$4,1,$5,$1)`,[owner,id,next,content,createHash('sha256').update(content).digest('hex')]);
      await client.query(`UPDATE axiora.constat_parties SET confirmed_at=clock_timestamp(),confirmed_by=$1,confirmed_revision=$3,reconfirmed_at=clock_timestamp() WHERE owner_uid=$1 AND constat_id=$2 AND side='A'`,[owner,id,next]);
      await client.query(`UPDATE axiora.constat_corrections SET resolved_by=$1,resolved_at=clock_timestamp(),resolved_revision=$4 WHERE owner_uid=$1 AND constat_id=$2 AND id=$3 AND resolved_at IS NULL`,[owner,id,requestId,next]);
      await client.query(`UPDATE axiora.constats SET approval_status='pending',approval_requested_at=clock_timestamp(),current_revision=$3,version=version+1,updated_at=clock_timestamp() WHERE owner_uid=$1 AND id=$2`,[owner,id,next]);
      const event=randomUUID();
      await client.query(`INSERT INTO axiora.workflow_events(id,owner_uid,constat_id,actor_uid,event_type,aggregate_version,from_state,to_state) SELECT $3,$1,$2,$1,'constat_resubmitted',version,'correction','pending' FROM axiora.constats WHERE owner_uid=$1 AND id=$2`,[owner,id,event]);
      await client.query(`INSERT INTO axiora.notifications(recipient_uid,id,type,title,body,owner_uid,constat_id,event_id,cycle)
        SELECT user_uid,$3,'constat_request','Constat corrige','Nouvelle revision a confirmer',$1,$2,$4,$5 FROM axiora.constat_parties WHERE owner_uid=$1 AND constat_id=$2 AND side='B'`,[owner,id,randomUUID(),event,correction.rows[0].cycle]);
      const after=await read(client,owner,id);
      await client.query(`INSERT INTO axiora.api_idempotency(id,actor_uid,operation,request_key,request_sha256,owner_uid,constat_id,response_status,response_body) VALUES($1,$2,$3,$4,$5,$2,$6,200,$7)`,[randomUUID(),owner,operation,requestKey,fingerprint,id,JSON.stringify(after)]);
      return after;
    }),
    list: (owner: string, limit: number, offset: number) => transaction(false, async client => {
      const result = await client.query<Data>(`SELECT ${mainProjection},
        CASE WHEN owner_uid<>$1 THEN owner_uid END AS party_b_owner_uid,
        (SELECT decision FROM axiora.constat_admin_decisions d WHERE (d.owner_uid,d.constat_id)=(constats.owner_uid,constats.id))
          AS admin_review_status
        FROM axiora.constats WHERE (owner_uid = $1 OR (status='submitted' AND EXISTS (
          SELECT 1 FROM axiora.constat_parties b WHERE (b.owner_uid,b.constat_id,b.side)=(constats.owner_uid,constats.id,'B')
            AND b.user_uid=$1)))
        AND to_jsonb(constats)->>'discarded_at' IS NULL ORDER BY created_at DESC, id LIMIT $2 OFFSET $3`, [owner, limit, offset]);
      return result.rows;
    }),
    get: (owner: string, id: string) => transaction(false, client => read(client, owner, id)),
    patch: (owner: string, id: string, payload: Data, ifMatch?: string) => transaction(true, async client => {
      const locked = await client.query<Data>(`SELECT status, approval_status, submitted_at, (${editable}) AS is_editable FROM axiora.constats
        WHERE owner_uid = $1 AND id = $2 AND to_jsonb(constats)->>'discarded_at' IS NULL FOR UPDATE`, [owner, id]);
      const row = locked.rows[0];
      if (!row) throw new ConstatError(404, 'Constat not found');
      if (row.is_editable === false || row.status !== 'draft' || row.approval_status !== 'none' || row.submitted_at != null) {
        throw new ConstatError(409, 'Constat is not an editable draft');
      }
      const current = await read(client, owner, id);
      requireMatch(ifMatch, current);
      const incomingA=((payload.official_form as Data|undefined)?.party_a??{}) as Data;
      if(!Object.hasOwn(incomingA,'signature')) {
        await updateFields(client,'official_form_parties',owner,id,{signature:[]},partyColumns,'A');
      }
      await apply(client, owner, id, payload, current);
      return read(client, owner, id);
    })
  };
}
export type ConstatService = ReturnType<typeof createConstatService>;
