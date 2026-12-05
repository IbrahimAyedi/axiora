import { ConstatError } from './constats.js';
import { profileCivilDates, profileColumn, profileFields } from './profile-capture.js';
import type { ProfileKind } from './profiles.js';

type Data = Record<string, unknown>;
export const profileIdSchema = { type: 'string', minLength: 1, maxLength: 1024, pattern: '^[^\\u0000-\\u001f\\u007f]+$' };
export const primaryPatchSchema = { type: 'object', additionalProperties: false, minProperties: 1,
  properties: Object.fromEntries(['driver', 'vehicle', 'insurance'].map(kind => [kind, { ...profileIdSchema, type: ['string', 'null'] }])) };
export function primaryInput(payload: Data): Data {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload) || !Object.keys(payload).length)
    throw new ConstatError(400, 'Invalid primary selection');
  const result: Data = {};
  for (const [kind, id] of Object.entries(payload)) {
    if (!['driver', 'vehicle', 'insurance'].includes(kind) || (id !== null &&
      (typeof id !== 'string' || !id.trim() || id.length > 1024 || /[\u0000-\u001f\u007f]/.test(id))))
      throw new ConstatError(400, 'Invalid primary selection');
    result[`${kind}_profile_id`] = id;
  }
  return result;
}
const requiredStrings: Record<ProfileKind, string[]> = { driver: ['fullName'], vehicle: ['plateNumber'], insurance: ['companyName'] };
const nonnullStrings = new Set(['fullName', 'plateNumber', 'companyName']);
const datePattern = '^\\d{4}-\\d{2}-\\d{2}(?:T00:00:00(?:\\.0{1,6})?Z?)?$';
export function profileWriteSchema(kind: ProfileKind, create: boolean) {
  const properties = Object.fromEntries(profileFields[kind].split(' ').map(key => [key,
    profileCivilDates.has(key) ? { type: ['string', 'null'], pattern: datePattern }
      : key.endsWith('ScanId') || key === 'insuranceProfileId' ? { ...profileIdSchema, type: ['string', 'null'] }
        : { type: nonnullStrings.has(key) ? 'string' : ['string', 'null'], maxLength: 4000, pattern: '^[^\\u0000]*$' }]));
  return { type: 'object', additionalProperties: false, properties,
    ...(create ? { required: requiredStrings[kind] } : { minProperties: 1 }) };
}
// Runtime validation also protects direct service callers; SQL names always derive
// from the shared fixed mapping, never from client-provided property names.
export function profileInput(kind: ProfileKind, payload: Data, create: boolean): Data {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) throw new ConstatError(400, 'Invalid profile input');
  const allowed = profileFields[kind].split(' ');
  const entries = Object.entries(payload);
  if (!create && !entries.length) throw new ConstatError(400, 'Empty profile patch');
  if (create && requiredStrings[kind].some(key => !Object.hasOwn(payload, key))) throw new ConstatError(400, 'Missing profile fields');
  const result: Data = {};
  for (const [key, raw] of entries) {
    if (!allowed.includes(key) || (raw === null ? nonnullStrings.has(key) : typeof raw !== 'string'))
      throw new ConstatError(400, 'Invalid profile field');
    let value = raw;
    if (typeof value === 'string') {
      if (value.length > 4000 || value.includes('\0')) throw new ConstatError(400, 'Invalid profile field');
      if (profileCivilDates.has(key)) {
        if (!new RegExp(datePattern).test(value)) throw new ConstatError(400, 'Invalid civil date');
        const date = value.slice(0, 10);
        const parsed = new Date(date + 'T00:00:00.000Z');
        if (date.startsWith('0000') || !Number.isFinite(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== date)
          throw new ConstatError(400, 'Invalid civil date');
        value = date;
      } else if ((key.endsWith('ScanId') || key === 'insuranceProfileId')
        && (!value.trim() || value.length > 1024 || /[\u0000-\u001f\u007f]/.test(value)))
        throw new ConstatError(400, 'Invalid profile reference');
    }
    const column = profileColumn(key);
    if (Object.hasOwn(result, column) && result[column] !== value) throw new ConstatError(400, 'Conflicting insurance aliases');
    result[column] = value;
  }
  return result;
}

export function requireProfileMatch(header: string | undefined, etag: string) {
  if (header === undefined) throw new ConstatError(428, 'If-Match required; read the profile and retry with its ETag');
  const value = header.trim();
  if (value.length > 512 || !/^(?:W\/)?"[\x21\x23-\x7e\x80-\xff]*"$/.test(value))
    throw new ConstatError(400, 'If-Match requires one concrete entity-tag');
  if (value.startsWith('W/') || value !== etag) throw new ConstatError(412, 'Profile changed; read it again before retrying');
}
export function requireProfileCreation(header: string | undefined) {
  if (header === undefined) throw new ConstatError(428, 'If-None-Match: * required');
  if (header.trim() !== '*') throw new ConstatError(400, 'Creation requires If-None-Match: *');
}
