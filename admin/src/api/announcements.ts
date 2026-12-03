import type { operations } from './schema';
import { config } from '../config';
import { httpClient } from '../providers';

type ListOperation = operations['admin_list_publications'];
type CreateOperation = operations['admin_publish_publication'];
type EditOperation = operations['admin_edit_publication'];

type AnnouncementPage = ListOperation['responses'][200]['content']['application/json'];
export type Announcement = AnnouncementPage['items'][number];
export type AnnouncementCreate = CreateOperation['requestBody']['content']['application/json'];
export type AnnouncementEdit = EditOperation['requestBody']['content']['application/json'];

const url = config.apiUrl + '/admin/publications';
const itemUrl = (id: string) => `${url}/${encodeURIComponent(id)}`;

export async function getAnnouncements(cursor: string | null, signal?: AbortSignal) {
  const href = cursor ? `${url}?cursor=${encodeURIComponent(cursor)}` : url;
  const { json } = await httpClient(href, { signal });
  return json as AnnouncementPage;
}

export async function getAnnouncement(id: string, signal?: AbortSignal) {
  const { json } = await httpClient(itemUrl(id), { signal });
  return json as Announcement;
}

async function save(
  href: string,
  method: 'POST' | 'PATCH',
  input: AnnouncementCreate | AnnouncementEdit,
  key: string,
) {
  const { json } = await httpClient(href, {
    method,
    headers: new Headers({ 'Idempotency-Key': key }),
    body: JSON.stringify(input),
  });
  return json as Announcement;
}

export const publishAnnouncement = (input: AnnouncementCreate, key: string) =>
  save(url, 'POST', input, key);

export const editAnnouncement = (id: string, input: AnnouncementEdit, key: string) =>
  save(itemUrl(id), 'PATCH', input, key);
