import { useQuery } from '@tanstack/react-query';
import { config } from '../config';
import { httpClient } from '../providers';
import type { components, operations } from './schema';

type Schemas = components['schemas'];
export type ReferenceKind = Schemas['ReferenceKind'];
export type ReferenceEntry = Schemas['ReferenceList']['items'][number];
export type ReferenceInput =
  operations['createAdminReferenceEntry']['requestBody']['content']['application/json'];
type Version = operations['updateAdminReferenceEntry']['parameters']['query']['version'];

export const referenceKey = ['admin-reference-data'];
const path = (kind: ReferenceKind) => config.apiUrl + '/admin/reference-data/' + kind;
const entryPath = (kind: ReferenceKind, id: string) => path(kind) + '/' + encodeURIComponent(id);

export const useReferenceList = (kind: ReferenceKind, enabled = true) =>
  useQuery({
    queryKey: [...referenceKey, kind],
    enabled,
    retry: false,
    queryFn: async ({ signal }) => {
      const { json } = await httpClient(path(kind), { signal });
      return (json as Schemas['ReferenceList']).items;
    },
  });

export const useReferenceEntry = (kind: ReferenceKind, id: string, staleVersion?: Version) =>
  useQuery({
    queryKey: [...referenceKey, kind, id, staleVersion],
    enabled: Boolean(id),
    retry: false,
    queryFn: async ({ signal }) => {
      const { json } = await httpClient(entryPath(kind, id), { signal });
      return json as ReferenceEntry;
    },
  });

export type ReferenceWrite =
  | { method: 'POST'; body: ReferenceInput }
  | { method: 'PUT'; id: string; version: Version; body: ReferenceInput }
  | { method: 'DELETE'; id: string; version: Version; kind: ReferenceKind };

export async function writeReference(input: ReferenceWrite, key: string) {
  const url =
    input.method === 'POST'
      ? path(input.body.kind)
      : entryPath(input.method === 'PUT' ? input.body.kind : input.kind, input.id) +
        `?version=${String(input.version)}`;
  await httpClient(url, {
    method: input.method,
    body: input.method === 'DELETE' ? undefined : JSON.stringify(input.body),
    headers: new Headers({ 'Idempotency-Key': key }),
  });
}
