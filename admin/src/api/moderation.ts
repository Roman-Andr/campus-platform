import { useInfiniteQuery } from '@tanstack/react-query';
import { config } from '../config';
import { httpClient } from '../providers';
import type { components } from './schema';

type Schemas = components['schemas'];
export type DocumentKind = Schemas['DocumentKind'];
export type DocumentDraft = Schemas['DocumentPublishInput'];
export type PublishedDocument = Schemas['DocumentVersionOut'];
export type ComplaintReason = Schemas['ComplaintReasonOut'];
export type NewReason = Schemas['ComplaintReasonInput'];
export type ReasonEdit = Schemas['ComplaintReasonEdit'];

const documents = '/admin/documents';
const reasons = '/admin/complaint-reasons';

async function read<T>(path: string, signal: AbortSignal): Promise<T> {
  const { json } = await httpClient(config.apiUrl + path, { signal });
  return json as T;
}

async function write<T>(path: string, method: 'POST' | 'PATCH', body: object, key: string) {
  const { json } = await httpClient(config.apiUrl + path, {
    method,
    body: JSON.stringify(body),
    headers: new Headers({ 'Idempotency-Key': key }),
  });
  return json as T;
}

function usePolicyPages<Page extends { next_page?: string | null }>(
  queryKey: string[],
  path: string,
  params?: Record<string, string>,
) {
  return useInfiniteQuery({
    queryKey,
    initialPageParam: '',
    queryFn: ({ pageParam, signal }) => {
      const query = new URLSearchParams(params);
      if (pageParam) query.set('cursor', pageParam);
      return read<Page>(`${path}?${query}`, signal);
    },
    getNextPageParam: (page) => page.next_page,
  });
}

export function useDocumentHistory(kind: DocumentKind) {
  return usePolicyPages<Schemas['Page_DocumentVersionSummary_']>(
    ['admin-documents', kind],
    documents,
    { kind, order_by: '-version' },
  );
}

export function useComplaintReasons() {
  return usePolicyPages<Schemas['Page_ComplaintReasonOut_']>(['admin-complaint-reasons'], reasons);
}

export const getDocument = (id: string, signal: AbortSignal) =>
  read<PublishedDocument>(`${documents}/${encodeURIComponent(id)}`, signal);

export const getComplaintReason = (id: string, signal: AbortSignal) =>
  read<ComplaintReason>(`${reasons}/${encodeURIComponent(id)}`, signal);

export const publishDocument = (draft: DocumentDraft, key: string) =>
  write<PublishedDocument>(documents, 'POST', draft, key);

export const createComplaintReason = (body: NewReason, key: string) =>
  write<ComplaintReason>(reasons, 'POST', body, key);

export const updateComplaintReason = (id: string, body: ReasonEdit, key: string) =>
  write<ComplaintReason>(`${reasons}/${encodeURIComponent(id)}`, 'PATCH', body, key);
