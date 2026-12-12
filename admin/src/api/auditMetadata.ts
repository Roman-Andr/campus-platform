export const auditUuid = /^[\da-f]{8}-[\da-f]{4}-[\da-f]{4}-[\da-f]{4}-[\da-f]{12}$/i;

const metadataIds = [
  'area_id',
  'case_id',
  'decision_id',
  'dormitory_id',
  'faculty_id',
  'first_message_id',
  'interaction_id',
  'last_message_id',
  'listing_id',
  'rules_document_id',
  'target_id',
] as const;
const metadataCodes = [
  'action',
  'channel',
  'document_type',
  'kind',
  'outcome',
  'role',
  'source',
  'state',
  'status',
  'target',
  'target_type',
] as const;
const metadataFlags = [
  'active',
  'enrolled',
  'hidden',
  'required',
  'restored',
  'temporary',
] as const;
const metadataCounts = ['complaints', 'message_count', 'revoked_sessions', 'version'] as const;
const metadataDates = ['confirmed_at', 'ends_at', 'expires_at'] as const;

type MetadataValue = string | boolean | number | { dateTime: string; date: Date };
type MetadataField = [key: string, value: MetadataValue];
type MetadataRule = [keys: readonly string[], parse: (value: unknown) => MetadataValue | undefined];

const metadataRules: readonly MetadataRule[] = [
  [
    metadataIds,
    (value) => (typeof value === 'string' && auditUuid.test(value) ? value : undefined),
  ],
  [
    metadataCodes,
    (value) => (typeof value === 'string' && /^[a-z][a-z_]*$/.test(value) ? value : undefined),
  ],
  [metadataFlags, (value) => (typeof value === 'boolean' ? value : undefined)],
  [
    metadataCounts,
    (value) => (typeof value === 'number' && Number.isSafeInteger(value) ? value : undefined),
  ],
  [
    metadataDates,
    (value) => {
      if (typeof value !== 'string' || !/(?:Z|[+-]\d{2}:\d{2})$/.test(value)) return undefined;
      const date = new Date(value);
      return Number.isFinite(date.getTime()) ? { dateTime: value, date } : undefined;
    },
  ],
];

/** Present only known, structured audit values, in display order. */
export function auditMetadata(data: Record<string, unknown>): MetadataField[] {
  const fields: MetadataField[] = [];
  for (const [keys, parse] of metadataRules) {
    for (const key of keys) {
      const value = parse(data[key]);
      if (value !== undefined) fields.push([key, value]);
    }
  }
  return fields;
}
