import { toSafeDate } from './approved-constat.model';

type DataRecord = Readonly<Record<string, unknown>>;

export interface DetailField {
  readonly label: string;
  readonly value: string;
}

export interface EvidenceReference {
  readonly scanId: string;
  readonly ownerUid: string;
  readonly constatId: string;
  readonly label: string;
  readonly contentType: 'image/jpeg' | 'image/png' | 'image/webp';
  readonly status: string;
  readonly hasAnnotation?: boolean;
  readonly variant?: 'annotation';
}

export interface ScanSummary {
  readonly id: string;
  readonly type: string;
  readonly status: string;
  readonly label: string;
  readonly confidence: string | null;
  readonly fields: readonly DetailField[];
}

export interface DamageSummary {
  readonly scanId: string;
  readonly label: string;
  readonly status: string | null;
  readonly detected: boolean | null;
  readonly confidence: string | null;
  readonly totalDetections: string | null;
  readonly estimate: string | null;
  readonly findings: readonly string[];
  readonly costLines?: readonly string[];
}

export interface PartyDetail {
  readonly name: string | null;
  readonly fields: readonly DetailField[];
}

export interface VehicleDetail {
  readonly label: string | null;
  readonly fields: readonly DetailField[];
}

export interface InsuranceDetail {
  readonly label: string | null;
  readonly fields: readonly DetailField[];
}

export interface CorrectionSummary {
  readonly reason: string | null;
  readonly requestedAt: Date | null;
  readonly resolvedAt: Date | null;
}

export interface SignatureTrace {
  readonly path: string;
  readonly viewBox: string;
}

export interface ConstatDetailView {
  readonly id: string;
  readonly ownerUid: string;
  readonly referenceNumber: string | null;
  readonly status: string;
  readonly approvalStatus: string;
  readonly adminReviewStatus: string;
  readonly adminReviewComment: string | null;
  readonly adminReviewedByUid: string | null;
  readonly accidentDateTime: Date | null;
  readonly accidentLocation: string | null;
  readonly accidentDescription: string | null;
  readonly notes: string | null;
  readonly createdAt: Date | null;
  readonly updatedAt: Date | null;
  readonly submittedAt: Date | null;
  readonly approvalRequestedAt: Date | null;
  readonly approvalRespondedAt: Date | null;
  readonly partyBConfirmedAt: Date | null;
  readonly adminReviewedAt: Date | null;
  readonly partyA: PartyDetail;
  readonly partyB: PartyDetail;
  readonly vehicleA: VehicleDetail;
  readonly vehicleB: VehicleDetail;
  readonly insuranceA: InsuranceDetail;
  readonly insuranceB: InsuranceDetail;
  readonly signatureA: SignatureTrace | null;
  readonly signatureB: SignatureTrace | null;
  readonly sketch: SignatureTrace | null;
  readonly partyBDeclaration: readonly DetailField[];
  readonly corrections: readonly CorrectionSummary[];
  readonly evidence: readonly EvidenceReference[];
  readonly scans: readonly ScanSummary[];
  readonly damage: readonly DamageSummary[];
}

const IMAGE_TYPES = new Set(['image/jpeg', 'image/png', 'image/webp']);

function record(value: unknown): DataRecord | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? (value as DataRecord)
    : null;
}

function text(value: unknown): string | null {
  return typeof value === 'string' && value.trim() ? value.trim() : null;
}

function numberText(value: unknown): string | null {
  return typeof value === 'number' && Number.isFinite(value) ? String(value) : null;
}

function firstText(source: DataRecord | null, keys: readonly string[]): string | null {
  for (const key of keys) {
    const value = text(source?.[key]);
    if (value) return value;
  }
  return null;
}

function fields(
  source: DataRecord | null,
  definitions: readonly [string, readonly string[]][],
): DetailField[] {
  return definitions.flatMap(([label, keys]) => {
    const value = firstText(source, keys);
    return value ? [{ label, value }] : [];
  });
}

const DRIVER_FIELDS: readonly [string, readonly string[]][] = [
  ['Nom complet', ['fullName', 'name']],
  ['N° de permis', ['licenseNumber', 'driverLicenseNumber', 'permisNumber']],
  ['Catégorie du permis', ['licenseCategory', 'permisCategory']],
];
const VEHICLE_FIELDS: readonly [string, readonly string[]][] = [
  ['Marque', ['brand', 'make', 'vehicleMake']],
  ['Modèle', ['model', 'vehicleModelOrType']],
  ['Immatriculation', ['plateNumber', 'registration', 'vehicleRegistration']],
];
const INSURANCE_FIELDS: readonly [string, readonly string[]][] = [
  ['Compagnie', ['companyName', 'company']],
  ['N° assurance', ['insuranceNumber', 'contractNumber', 'attestationNumber']],
  ['Titulaire', ['insuredFullName', 'policyHolderName']],
];

function party(value: unknown): PartyDetail {
  const source = record(value);
  return { name: firstText(source, ['fullName', 'name']), fields: fields(source, DRIVER_FIELDS) };
}

function vehicle(value: unknown): VehicleDetail {
  const source = record(value);
  const values = [
    firstText(source, ['brand', 'make', 'vehicleMake']),
    firstText(source, ['model', 'vehicleModelOrType']),
    firstText(source, ['plateNumber', 'registration', 'vehicleRegistration']),
  ].filter((item): item is string => item !== null);
  return { label: values.join(' · ') || null, fields: fields(source, VEHICLE_FIELDS) };
}

function insurance(value: unknown): InsuranceDetail {
  const source = record(value);
  const values = [
    firstText(source, ['companyName', 'company']),
    firstText(source, ['insuranceNumber', 'contractNumber', 'attestationNumber']),
  ].filter((item): item is string => item !== null);
  return { label: values.join(' · ') || null, fields: fields(source, INSURANCE_FIELDS) };
}

function unitPoint(value: unknown): { x: number; y: number } | null {
  const point = record(value);
  const x = point?.['x'], y = point?.['y'];
  return typeof x === 'number' && x >= 0 && x <= 1 && typeof y === 'number' && y >= 0 && y <= 1
    ? { x, y } : null;
}

function drawingTrace(value: unknown, sketch = false): SignatureTrace | null {
  if (!Array.isArray(value) || !value.length || value.length > (sketch ? 5000 : 2000)) return null;
  const commands: string[] = [];
  let left = 90, right = 0, top = 100, bottom = 0;
  for (const entry of value) {
    const point = unitPoint(entry);
    if (!point) return null;
    // The Flutter signature pad has a width-to-height ratio of 0.9.
    const x = point.x * (sketch ? 100 : 90), y = point.y * 100;
    const startsStroke = !commands.length || record(entry)?.['startsStroke'] === true;
    commands.push(`${startsStroke ? 'M' : 'L'} ${x} ${y}${startsStroke ? ' l 0 0' : ''}`);
    left = Math.min(left, x);
    right = Math.max(right, x);
    top = Math.min(top, y);
    bottom = Math.max(bottom, y);
  }
  if (sketch) return { path: commands.join(' '), viewBox: '0 0 100 100' };
  const width = Math.max(12, right - left) + 12;
  const height = Math.max(12, bottom - top) + 12;
  return { path: commands.join(' '), viewBox: `${(left + right - width) / 2} ${(top + bottom - height) / 2} ${width} ${height}` };
}

const CIRCUMSTANCE_LABELS: Readonly<Record<string, string>> = {
  PARKED: 'En stationnement',
  LEAVING_PARKING: 'Quittait un stationnement',
  ENTERING_PARKING: 'Prenait un stationnement',
  EXITING_PRIVATE_PLACE: 'Sortait d’un parking ou d’un lieu privé',
  ENTERING_PRIVATE_PLACE: 'S’engageait dans un parking ou un lieu privé',
  STOPPED_IN_TRAFFIC: 'Arrêt de circulation',
  SAME_LANE_SIDESWIPE: 'Frottement sans changement de file',
  REAR_END_SAME_LANE: 'Heurtait à l’arrière sur la même file',
  SAME_DIRECTION_DIFFERENT_LANE: 'Roulait dans le même sens sur une file différente',
  CHANGING_LANE: 'Changeait de file',
  OVERTAKING: 'Doublait',
  TURNING_RIGHT: 'Virait à droite',
  TURNING_LEFT: 'Virait à gauche',
  REVERSING: 'Reculait',
  ENTERING_ONCOMING_LANE: 'Empiétait sur la chaussée du sens inverse',
  COMING_FROM_RIGHT_AT_JUNCTION: 'Venait de droite dans un carrefour',
  FAILED_TO_OBSERVE_PRIORITY: 'N’avait pas observé un signal de priorité',
};

function partyBDeclaration(form: DataRecord | null): DetailField[] {
  const result = fields(form, [
    ['Dégâts apparents', ['apparentDamage']],
    ['Observations', ['observations']],
  ]);
  const circumstances = form?.['circumstanceIds'];
  if (Array.isArray(circumstances)) {
    const labels = circumstances.flatMap(id => typeof id === 'string' && Object.hasOwn(CIRCUMSTANCE_LABELS, id)
      ? [CIRCUMSTANCE_LABELS[id]] : []);
    if (labels.length) result.push({ label: 'Circonstances', value: labels.join(' · ') });
  }
  const impact = unitPoint(form?.['initialImpact']);
  if (impact) {
    result.push({ label: 'Point de choc initial', value: `X ${Math.round(impact.x * 100)} %, Y ${Math.round(impact.y * 100)} %` });
  }
  return result;
}

function evidenceFromScan(
  value: unknown,
  ownerUid: string,
  constatId: string,
): EvidenceReference | null {
  const scan = record(value);
  const metadata = record(scan?.['evidence']);
  const scanId = text(scan?.['id']);
  const scanOwner = text(scan?.['userId']);
  const evidenceConstat = text(metadata?.['constatId']);
  const contentType = text(metadata?.['contentType']);
  if (
    !scanId ||
    scanOwner !== ownerUid ||
    evidenceConstat !== constatId ||
    !contentType ||
    !IMAGE_TYPES.has(contentType)
  ) {
    return null;
  }
  const extracted = record(scan?.['extractedData']);
  return {
    scanId,
    ownerUid,
    constatId,
    label: firstText(extracted, ['label']) ?? 'Photo du véhicule',
    contentType: contentType as EvidenceReference['contentType'],
    status: text(scan?.['status']) ?? 'unknown',
    ...(text(extracted?.['analysisStatus']) === 'completed' &&
      text(extracted?.['annotatedImageUrl']) ? { hasAnnotation: true } : {}),
  };
}

function safeScalar(value: unknown): string | null {
  if (typeof value === 'boolean') return value ? 'Oui' : 'Non';
  return text(value) ?? numberText(value);
}

function scanSummary(value: unknown): ScanSummary | null {
  const scan = record(value);
  const id = text(scan?.['id']);
  if (!scan || !id) return null;
  const extracted = record(scan['extractedData']);
  const allowed: readonly [string, readonly string[]][] = [
    ['Nom', ['fullName', 'insuredFullName', 'policyHolderName']],
    ['N° document', ['documentNumber', 'licenseNumber', 'attestationNumber']],
    ['Compagnie', ['companyName']],
    ['Immatriculation', ['plateNumber', 'vehicleRegistration']],
    ['Marque', ['brand', 'vehicleMake']],
    ['Modèle', ['model', 'vehicleModelOrType']],
    ['Date de validité', ['endDate', 'expiryDate']],
  ];
  return {
    id,
    type: text(scan['scanType']) ?? 'other',
    status: text(scan['status']) ?? 'unknown',
    label: firstText(extracted, ['label']) ?? text(scan['scanType']) ?? 'Document scanné',
    confidence: safeScalar(scan['confidenceScore']),
    fields: fields(extracted, allowed),
  };
}

function findingsFromResults(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  const labels = new Set<string>();
  for (const result of value) {
    const detections = record(result)?.['detections'];
    if (!Array.isArray(detections)) continue;
    for (const detection of detections) {
      const label = text(record(detection)?.['label']);
      if (label) labels.add(label);
    }
  }
  return [...labels].slice(0, 20);
}

function damageFromScan(value: unknown): DamageSummary | null {
  const scan = record(value);
  const extracted = record(scan?.['extractedData']);
  const id = text(scan?.['id']);
  if (!scan || !extracted || !id) return null;
  const hasDamageData = [
    'damageDetected',
    'totalDetections',
    'detectedImagesCount',
    'costEstimation',
    'analysisStatus',
    'results',
  ].some((key) => extracted[key] !== undefined);
  if (!hasDamageData) return null;
  const cost = record(extracted['costEstimation']);
  const total = safeScalar(cost?.['total'] ?? cost?.['totalCost'] ?? cost?.['estimatedCost']);
  const currency = text(cost?.['currency']);
  const costLines = Array.isArray(cost?.['estimations']) ? cost['estimations'].flatMap((item: unknown) => {
    const line = record(item);
    const recommended = record(line?.['recommended']);
    const amount = numberText(recommended?.['total']);
    if (amount === null) return [];
    const panel = (text(line?.['panel']) ?? '').replaceAll('_', ' ');
    const action = { repair: 'Réparation', replace: 'Remplacement' }[text(line?.['action']) ?? ''];
    const breakdown = Object.entries({ parts: 'Pièces', labor: 'Main-d’œuvre', paint: 'Peinture' }).flatMap(([key, label]) => {
      const value = numberText(recommended?.[key]);
      return value === null ? [] : [`${label} ${value}`];
    });
    return [[panel === 'unassigned' ? 'Panneau à confirmer' : panel, action,
      ...breakdown, [amount, currency].filter(Boolean).join(' ')].filter(Boolean).join(' · ')];
  }) : [];
  return {
    scanId: id,
    label: firstText(extracted, ['label']) ?? 'Analyse de dommage',
    status: text(extracted['analysisStatus']),
    detected: typeof extracted['damageDetected'] === 'boolean' ? extracted['damageDetected'] : null,
    confidence: safeScalar(extracted['confidence']),
    totalDetections: safeScalar(extracted['totalDetections'] ?? extracted['detectedImagesCount']),
    estimate: total ? `${total}${currency ? ` ${currency}` : ''}` : null,
    findings: findingsFromResults(extracted['results']),
    ...(costLines.length ? { costLines } : {}),
  };
}

export function mapConstatDetail(
  documentId: string,
  value: unknown,
  scanValues: readonly unknown[] = [],
): ConstatDetailView | null {
  const master = record(value);
  const id = text(master?.['id']);
  const ownerUid = text(master?.['userId']);
  if (!master || id !== documentId || !ownerUid) return null;
  const photoSnapshots = Array.isArray(master['photoScansSnapshot'])
    ? master['photoScansSnapshot']
    : [];
  const allScans = [...photoSnapshots, ...scanValues];
  const uniqueScans = new Map<string, ScanSummary>();
  for (const item of allScans) {
    const summary = scanSummary(item);
    if (summary) uniqueScans.set(summary.id, summary);
  }
  const corrections = Array.isArray(master['partyBCorrectionRequests'])
    ? master['partyBCorrectionRequests'].flatMap((item): CorrectionSummary[] => {
        const correction = record(item);
        if (!correction) return [];
        return [
          {
            reason: text(correction['reason']),
            requestedAt: toSafeDate(correction['requestedAt']),
            resolvedAt: toSafeDate(correction['resolvedAt']),
          },
        ];
      })
    : [];

  const form = record(master['officialForm']);
  const formA = record(form?.['partyA']);
  const formB = record(form?.['partyB']);
  const driverB = record(master['partyBDriverSnapshot']);
  const vehicleB = record(master['partyBVehicleSnapshot']);
  const insuranceB = record(master['partyBInsuranceSnapshot'] ?? master['partyBTargetInsuranceSnapshot']);
  const nameB = firstText(formB, ['driverFullName']) ??
    ([text(formB?.['driverFirstName']), text(formB?.['driverLastName'])].filter(Boolean).join(' ') || null);
  const insuredB = [text(formB?.['insuredFirstName']), text(formB?.['insuredLastName'])].filter(Boolean).join(' ');
  const driverData = { ...driverB, ...formB, fullName: nameB ?? firstText(driverB, ['fullName', 'name']),
    licenseNumber: text(formB?.['licenseNumber']) ?? firstText(driverB, ['licenseNumber', 'driverLicenseNumber', 'permisNumber']) };
  const vehicleData = { ...vehicleB, ...formB,
    ownerName: firstText(vehicleB, ['ownerName']) ?? firstText(record(formB?.['ownerDetails']), ['name', 'fullName']),
    brand: text(formB?.['brand']) ?? firstText(vehicleB, ['brand', 'make', 'vehicleMake']),
    model: text(formB?.['vehicleTypeOrModel']) ?? firstText(vehicleB, ['model', 'vehicleModelOrType']),
    plateNumber: text(formB?.['plateNumber']) ?? firstText(vehicleB, ['plateNumber', 'registration', 'vehicleRegistration']) };
  const insuranceData = { ...insuranceB, ...formB,
    companyName: text(formB?.['companyName']) ?? firstText(insuranceB, ['companyName', 'company']),
    insuranceNumber: text(formB?.['insuranceNumber']) ?? firstText(insuranceB, ['insuranceNumber', 'contractNumber', 'attestationNumber']),
    insuredFullName: firstText(insuranceB, ['insuredFullName', 'policyHolderName']) ?? insuredB };

  return {
    id,
    ownerUid,
    referenceNumber: text(master['referenceNumber']),
    status: text(master['status']) ?? 'unknown',
    approvalStatus: text(master['approvalStatus']) ?? 'unknown',
    adminReviewStatus: text(master['adminReviewStatus']) ?? 'pending',
    adminReviewComment: text(master['adminReviewComment']),
    adminReviewedByUid: text(master['adminReviewedByUid']),
    accidentDateTime: toSafeDate(master['accidentDateTime']),
    accidentLocation: text(master['accidentLocation']),
    accidentDescription: text(master['accidentDescription']),
    notes: text(master['notes']),
    createdAt: toSafeDate(master['createdAt']),
    updatedAt: toSafeDate(master['updatedAt']),
    submittedAt: toSafeDate(master['submittedAt']),
    approvalRequestedAt: toSafeDate(master['approvalRequestedAt']),
    approvalRespondedAt: toSafeDate(master['approvalRespondedAt']),
    partyBConfirmedAt: toSafeDate(master['partyBConfirmedAt']),
    adminReviewedAt: toSafeDate(master['adminReviewedAt']),
    partyA: party(master['driverSnapshot']),
    partyB: { ...party(driverData), fields: fields(driverData, [
      ...DRIVER_FIELDS,
      ['CIN', ['nationalId']],
      ['Adresse', ['driverAddress']],
      ['Téléphone', ['phoneNumber']],
      ['Permis délivré le', ['licenseIssueDate']],
    ]) },
    vehicleA: vehicle(master['vehicleSnapshot']),
    vehicleB: { ...vehicle(vehicleData), fields: fields(vehicleData, [
      ...VEHICLE_FIELDS,
      ['VIN', ['vin']],
      ['Propriétaire', ['ownerName']],
      ['Provenance', ['comingFrom']],
      ['Destination', ['goingTo']],
    ]) },
    insuranceA: insurance(master['partyAInsuranceSnapshot'] ?? master['insuranceSnapshot']),
    insuranceB: { ...insurance(insuranceData), fields: fields(insuranceData, [
      ...INSURANCE_FIELDS,
      ['Agence', ['agency']],
      ['Type de police', ['policyType']],
      ['Valide à partir du', ['insuranceValidFrom']],
      ['Valide jusqu’au', ['insuranceValidTo']],
      ['Adresse du titulaire', ['insuredAddress']],
      ['Téléphone du titulaire', ['insuredPhoneNumber']],
      ['Profession du titulaire', ['insuredProfession']],
    ]) },
    signatureA: drawingTrace(formA?.['signature']),
    signatureB: drawingTrace(formB?.['signature']),
    sketch: drawingTrace(form?.['sketch'], true),
    partyBDeclaration: partyBDeclaration(formB),
    corrections,
    evidence: photoSnapshots.flatMap((item) => {
      const evidence = evidenceFromScan(item, ownerUid, id);
      return evidence ? [evidence] : [];
    }),
    scans: [...uniqueScans.values()].filter(
      (scan) => scan.type !== 'vehicle_photo' || scan.fields.length > 0,
    ),
    damage: photoSnapshots.flatMap((item) => {
      const damage = damageFromScan(item);
      return damage ? [damage] : [];
    }),
  };
}
