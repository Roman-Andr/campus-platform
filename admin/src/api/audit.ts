import { config } from '../config';
import { httpClient } from '../providers';
import type { paths } from './schema';

type AuditEndpoint = paths['/api/v1/admin/audit']['get'];
type AuditQuery = NonNullable<AuditEndpoint['parameters']['query']>;
export type AuditFilters = Pick<
  AuditQuery,
  'actor_id' | 'action' | 'object_type' | 'object_id' | 'own_case' | 'occurred_from' | 'occurred_to'
>;
type AuditPage = AuditEndpoint['responses'][200]['content']['application/json'];
export type AuditRecord = AuditPage['items'][number];

export async function listAuditRecords(
  filters: AuditFilters,
  cursor: string | undefined,
  signal: AbortSignal,
): Promise<AuditPage> {
  const query = { ...filters, order_by: '-occurred_at', cursor } satisfies AuditQuery;
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(query)) {
    if (value !== undefined && value !== null) params.set(key, String(value));
  }

  const { json } = await httpClient(`${config.apiUrl}/admin/audit?${params}`, { signal });
  return json as AuditPage;
}

export const auditUuid = /^[\da-f]{8}-[\da-f]{4}-[\da-f]{4}-[\da-f]{4}-[\da-f]{12}$/i;
export const auditDateFormat = (locale: string) =>
  new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    timeStyle: 'medium',
    timeZone: 'UTC',
  });
