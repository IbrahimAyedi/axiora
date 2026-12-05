import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { createHash } from 'node:crypto';
import { createConstatService, constatETag } from '../constats.js';
import { flutterProfile, captureProfilesSQL } from '../profile-capture.js';
import { DraftDatabase } from './constat-fixture.js';

const owner = 'synthetic-A';
const profile = (id: string) => ({ id, owner_uid: owner, verification_status: 'unverified',
  created_at: '2026-01-02T23:04:05.123456Z', updated_at: '2026-01-03T00:00:00.123000Z' });
function fixture() {
  const db = new DraftDatabase();
  db.primaryProfiles.set(owner, { driver_profile_id: 'same-id', vehicle_profile_id: 'vehicle', insurance_profile_id: 'insurance',
    driver: { ...profile('same-id'), full_name: 'Synthetic driver', date_of_birth: '2000-02-29', document_scan_id: 'scan-driver' },
    vehicle: { ...profile('vehicle'), insurance_profile_id: 'linked-insurance', plate_number: 'TEST-A', first_registration_date: '2020-01-01' },
    insurance: { ...profile('insurance'), contract_number: 'TEST-CONTRACT', insured_full_name: 'Synthetic insured',
      company_name: 'Synthetic company', contract_type: 'TEST', start_date: '2026-01-01' }, links_valid: true });
  return { db, service: createConstatService(db) };
}
test('capture absent profiles as seven explicit nulls', async () => {
  const db = new DraftDatabase();
  const result = await createConstatService(db).create(owner, {});
  assert.deepEqual(Object.values(result.party_a_profiles as object), Array(7).fill(null));
  assert.equal(result.is_auto_filled, false);
});

for (const kinds of [['driver'], ['vehicle'], ['insurance'], ['driver', 'vehicle', 'insurance']]) {
  test(`is_auto_filled reflects captured ${kinds.join('/')} regardless of verification`, async () => {
    const { db, service } = fixture();
    const primary = db.primaryProfiles.get(owner)!;
    for (const kind of ['driver', 'vehicle', 'insurance']) {
      if (!kinds.includes(kind)) { primary[`${kind}_profile_id`] = null; primary[kind] = null; }
      else (primary[kind] as any).verification_status = 'unverified';
    }
    const result = await service.create(owner, {});
    assert.equal(result.is_auto_filled, true);
    assert.equal(result.version, 1);
    assert.equal(db.rows.get(`${owner}/${result.id}`)!.is_auto_filled, true);
    const revision = db.revisions.get(`${owner}/${result.id}`)!;
    assert.deepEqual(JSON.parse(revision.content as string), result);
    assert.notEqual(constatETag(result), constatETag({ ...result, is_auto_filled: false }));
  });
}

for (const historicalFlag of [false, true]) {
  test(`GET/PATCH retain stored historical is_auto_filled=${historicalFlag} despite profile presence`, async () => {
    const { db, service } = fixture();
    const created = await service.create(owner, {});
    // Model an existing stored value inconsistent with present snapshots; never backfill it.
    db.rows.get(`${owner}/${created.id}`)!.is_auto_filled = historicalFlag;
    db.primaryProfiles.clear();
    const before = structuredClone(db.rows);
    const revisions = structuredClone(db.revisions);
    const start = db.queries.length;
    const current = await service.get(owner, created.id as string);
    assert.equal(current.is_auto_filled, historicalFlag);
    assert.deepEqual(db.rows, before);
    const patched = await service.patch(owner, created.id as string, { notes: 'ordinary edit' }, constatETag(current));
    assert.equal(patched.is_auto_filled, historicalFlag);
    assert.deepEqual(db.revisions, revisions);
    assert.equal(db.queries.slice(start).some(q => q.text === captureProfilesSQL), false);
  });
}
test('three initial captures precede immutable revision zero and preserve official form', async () => {
  const {db,service} = fixture();
  const result = await service.create(owner, {official_form:{party_a:{driver_first_name:'Declared driver',insured_first_name:'Declared insured'}}});
  const capture = result.party_a_profiles as Record<string, any>;
  assert.equal(capture.profile_owner_uid, owner);
  assert.equal(capture.driver_snapshot.fullName, 'Synthetic driver');
  assert.equal(capture.insurance_snapshot.insuredFullName, 'Synthetic insured');
  assert.equal(capture.vehicle_snapshot.insuranceProfileId, 'linked-insurance');
  assert.equal(capture.insurance_profile_id, 'insurance');
  assert.equal(capture.driver_snapshot.verificationStatus, 'unverified');
  assert.equal(result.is_auto_filled, true);
  assert.equal(capture.driver_snapshot.dateOfBirth, '2000-02-29T00:00:00.000');
  assert.equal(capture.driver_snapshot.createdAt, '2026-01-02T23:04:05.123456Z');
  assert.equal(capture.driver_snapshot.updatedAt, '2026-01-03T00:00:00.123Z');
  assert.equal((result.official_form as any).party_a.driver_first_name,'Declared driver');
  assert.equal((result.official_form as any).party_a.insured_first_name,'Declared insured');
  const revision = db.revisions.get(`${owner}/${result.id}`)!;
  assert.deepEqual(JSON.parse(revision.content as string),result);
  assert.equal(revision.hash,createHash('sha256').update(revision.content as string).digest('hex'));
  assert.ok(db.queries.findIndex(q=>q.text===captureProfilesSQL)<db.queries.findIndex(q=>q.text.startsWith('INSERT INTO axiora.constat_revisions')));
});
test('partial and extracted profiles have no confirmation requirement or invented defaults', async () => {
  const {db,service}=fixture(); const p=db.primaryProfiles.get(owner)!;
  p.vehicle_profile_id=null;p.vehicle=null;p.insurance_profile_id=null;p.insurance=null;
  (p.driver as any).verification_status='extracted';(p.driver as any).full_name=null;
  const result=await service.create(owner,{});const capture=result.party_a_profiles as any;
  assert.equal(capture.driver_snapshot.fullName,'');assert.equal(capture.driver_snapshot.licenseNumber,null);
  assert.equal(capture.driver_snapshot.verificationStatus,'extracted');assert.equal(capture.vehicle_snapshot,null);
  assert.equal(capture.insurance_snapshot,null);
});
for (const fault of ['foreign-owner','missing-profile','wrong-id','document-or-linked-insurance']) {
  test(`invalid primary ${fault} fails closed and rolls back entire creation`,async()=>{
    const {db,service}=fixture();const p=db.primaryProfiles.get(owner)!;
    if(fault==='foreign-owner')(p.driver as any).owner_uid='synthetic-B';
    if(fault==='missing-profile')p.driver=null;
    if(fault==='wrong-id')(p.driver as any).id='foreign';
    if(fault==='document-or-linked-insurance')p.links_valid=false;
    await assert.rejects(service.create(owner,{}),(e:any)=>e.statusCode===409);
    for(const map of [db.rows,db.parties,db.forms,db.revisions])assert.equal(map.size,0);
  });
}
test('profile ID collisions stay owner scoped and never invoke a live profile resolver on GET/PATCH',async()=>{
  const {db,service}=fixture();
  db.primaryProfiles.set('synthetic-B',{driver_profile_id:'same-id',driver:{...profile('same-id'),owner_uid:'synthetic-B',full_name:'Other synthetic driver'},links_valid:true});
  const initial=await service.create(owner,{});const revision=structuredClone(db.revisions);
  (db.primaryProfiles.get(owner)!.driver as any).full_name='Changed later';
  const start=db.queries.length;
  assert.deepEqual(await service.get(owner,initial.id as string),initial);
  const patched=await service.patch(owner,initial.id as string,{notes:'change'},constatETag(initial));
  assert.deepEqual(patched.party_a_profiles,initial.party_a_profiles);
  assert.deepEqual(db.revisions,revision);
  assert.equal(db.queries.slice(start).some(q=>q.text===captureProfilesSQL),false);
  await assert.rejects(service.get('synthetic-B',initial.id as string),(e:any)=>e.statusCode===404);
});
test('all serialized keys exactly match Flutter toJson; all fields, aliases, nulls and metadata survive',()=>{
  for(const kind of ['driver','vehicle','insurance'] as const){
    const source=readFileSync(new URL(`../../../smart_constat/lib/core/models/${kind}_profile.dart`,import.meta.url),'utf8');
    const body=source.split('Map<String, dynamic> toJson()')[1].split('};')[0];
    const expected=[...body.matchAll(/'([^']+)':/g)].map(m=>m[1]).sort();
    const row:Record<string,unknown>={...profile('test')};
    for(const key of expected){
      const col=key.replace(/[A-Z]/g,c=>'_'+c.toLowerCase());
      row[col]=['dateOfBirth','licenseIssueDate','licenseExpiryDate','firstRegistrationDate','startDate','endDate','issueDate'].includes(key)?'2026-01-02':`synthetic:${key}`;
    }
    Object.assign(row,profile('test'),{document_scan_id:'scan',contract_number:'contract',insured_full_name:'insured',contract_type:'type'});
    const snapshot=flutterProfile(kind,row,owner);
    assert.deepEqual(Object.keys(snapshot).sort(),expected);
    assert.equal(snapshot.userId,owner);assert.equal(snapshot.isPrimary,true);
    const alias:Record<string,string>={insuranceNumber:'contract_number',policyHolderName:'insured_full_name',policyType:'contract_type',
      driverDocumentScanId:'document_scan_id',registrationDocumentScanId:'document_scan_id'};
    for(const key of expected){
      if(['id','userId','isPrimary','verificationStatus','createdAt','updatedAt'].includes(key))continue;
      const value=row[alias[key]??key.replace(/[A-Z]/g,c=>'_'+c.toLowerCase())];
      assert.equal(snapshot[key],key.endsWith('Date')||['dateOfBirth','licenseExpiryDate','licenseIssueDate'].includes(key)
        ?`${value}T00:00:00.000`:value,key);
    }
    if(kind==='insurance'){
      assert.equal(snapshot.insuranceNumber,snapshot.contractNumber);
      assert.equal(snapshot.policyHolderName,snapshot.insuredFullName);
      assert.equal(snapshot.policyType,snapshot.contractType);
    }
  }
});
test('unsupported database date encodings fail explicitly rather than losing data',async()=>{
  for(const field of ['date_of_birth','created_at']){
    const {db,service}=fixture();(db.primaryProfiles.get(owner)!.driver as any)[field]='infinity';
    await assert.rejects(service.create(owner,{}),(e:any)=>e.statusCode===409);
    assert.equal(db.rows.size,0);assert.equal(db.revisions.size,0);
  }
});
for(const fragment of ['INSERT INTO axiora.constats ', 'UPDATE axiora.constat_parties SET profile_owner_uid','INSERT INTO axiora.constat_revisions']){
  test(`SQL failure at ${fragment} rolls back captured snapshots`,async()=>{
    const {db,service}=fixture();db.fail=fragment;
    await assert.rejects(service.create(owner,{}),(e:any)=>e.statusCode===500);
    assert.equal(db.rows.size,0);assert.equal(db.parties.size,0);assert.equal(db.revisions.size,0);
  });
}
