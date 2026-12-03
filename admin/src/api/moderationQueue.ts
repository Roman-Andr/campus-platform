import { Temporal } from '@js-temporal/polyfill';
import { config } from '../config';
import { httpClient } from '../providers';
import type { components } from './schema';

type Schemas = components['schemas'];

export const caseKinds = ['complaint', 'dispute', 'appeal'] as const;
export type CaseKind = (typeof caseKinds)[number];
const endpoints = {
  complaint: '/admin/complaint-cases',
  dispute: '/admin/disputes',
  appeal: '/admin/appeals',
} as const;

export const casePath = (kind: CaseKind, id: string) =>
  `${endpoints[kind]}/${encodeURIComponent(id)}`;

export const queueQueryKey = ['moderation-queue'] as const;
export const caseQueryKey = (kind: CaseKind, id: string) => ['moderation-case', kind, id] as const;

export type Complaint = Schemas['ComplaintCaseDetailOut'];
export type Dispute = Schemas['AdminDisputeDetailOut'];
export type Appeal = Schemas['PanelAppealOutput'];
export type Case =
  | { kind: 'complaint'; data: Complaint }
  | { kind: 'dispute'; data: Dispute }
  | { kind: 'appeal'; data: Appeal };

export type Decision =
  | { kind: 'complaint'; data: Schemas['CaseDecisionInput'] }
  | { kind: 'dispute'; data: Schemas['DisputeDecisionInput'] }
  | { kind: 'appeal'; data: Schemas['AppealDecisionInput'] };

export type DisputeAction = Schemas['DisputeAction'];
export type ComplaintMessage = Schemas['ComplaintMessageOut'];
export type DisputeMessage = Schemas['DisputeMessageOut'];
export type Photo = Schemas['DisputePhotoOut'];
export interface Page<T> {
  items: T[];
  next_page?: string | null;
}

export async function read<T>(path: string, signal?: AbortSignal): Promise<T> {
  const { json } = await httpClient(config.apiUrl + path, { signal, cache: 'no-store' });
  return json as T;
}

export async function readPhoto(path: string, signal?: AbortSignal) {
  const { blob } = await httpClient(config.apiUrl + path, {
    signal,
    responseType: 'blob',
    cache: 'no-store',
  });
  if (!blob) throw new Error('Evidence photo missing');
  return blob;
}

export async function readCase(kind: CaseKind, id: string, signal?: AbortSignal): Promise<Case> {
  const path = casePath(kind, id);
  switch (kind) {
    case 'complaint':
      return { kind, data: await read<Complaint>(path, signal) };
    case 'dispute':
      return { kind, data: await read<Dispute>(path, signal) };
    case 'appeal':
      return { kind, data: await read<Appeal>(path, signal) };
  }
}

export async function decideCase(id: string, decision: Decision, key: string) {
  await httpClient(`${config.apiUrl}${casePath(decision.kind, id)}/decision`, {
    method: 'POST',
    headers: new Headers({ 'Content-Type': 'application/json', 'Idempotency-Key': key }),
    body: JSON.stringify(decision.data),
  });
}

interface QueueRow {
  kind: CaseKind;
  id: string;
  openedAt: string;
  deadline: string | null;
  targetHours: number | null;
  overdue: boolean;
  priority: number;
  subject: string;
}
interface Stream {
  items: QueueRow[];
  cursor?: string | null;
}
export type QueuePosition = Record<CaseKind, Stream>;

export const firstPosition: QueuePosition = {
  complaint: { items: [] },
  dispute: { items: [] },
  appeal: { items: [] },
};

const queuePageSize = 20;
async function fill(kind: CaseKind, stream: Stream, signal: AbortSignal): Promise<Stream> {
  if (stream.items.length || stream.cursor === null) return stream;

  type Row =
    Schemas['ComplaintCaseOut'] | Schemas['AdminDisputeSummaryOut'] | Schemas['AppealOutput'];
  const params = new URLSearchParams({ size: String(queuePageSize) });
  if (kind === 'dispute') params.set('status', 'open');
  if (stream.cursor) params.set('cursor', stream.cursor);
  const result = await read<Page<Row>>(`${endpoints[kind]}?${params}`, signal);
  return {
    cursor: result.next_page ?? null,
    items: result.items.map((row) => {
      const openedAt = 'opened_at' in row ? row.opened_at : row.created_at;
      const targetStart = ('auto_hidden_at' in row ? row.auto_hidden_at : null) ?? openedAt;
      const deadline = row.deadline_at ?? null;
      return {
        kind,
        id: row.id,
        openedAt,
        deadline,
        targetHours: deadline
          ? (Date.parse(deadline) - Date.parse(targetStart)) / (60 * 60 * 1000)
          : null,
        overdue: row.overdue,
        priority: 'priority' in row ? (row.auto_hidden_at ? 2 : Number(row.priority)) : 0,
        subject: 'target_type' in row ? row.target_type : 'target' in row ? row.target : row.kind,
      };
    }),
  };
}

function compare(a: QueueRow, b: QueueRow) {
  return (
    b.priority - a.priority ||
    Temporal.Instant.compare(a.openedAt, b.openedAt) ||
    a.id.localeCompare(b.id) ||
    a.kind.localeCompare(b.kind)
  );
}

/** Merge the sorted cursor streams while retaining unconsumed rows for the next page. */
export async function loadQueuePage(initial: QueuePosition, signal: AbortSignal) {
  let position = initial;
  const rows: QueueRow[] = [];
  while (rows.length < queuePageSize) {
    const [complaint, dispute, appeal] = await Promise.all([
      fill('complaint', position.complaint, signal),
      fill('dispute', position.dispute, signal),
      fill('appeal', position.appeal, signal),
    ]);
    position = { complaint, dispute, appeal };
    const heads = caseKinds.flatMap((kind) => position[kind].items.slice(0, 1));
    const next = heads.sort(compare)[0];
    if (!next) break;
    rows.push(next);
    position[next.kind] = { ...position[next.kind], items: position[next.kind].items.slice(1) };
  }
  const more = caseKinds.some(
    (kind) => position[kind].items.length || position[kind].cursor !== null,
  );
  return { rows, next: more ? position : undefined };
}
