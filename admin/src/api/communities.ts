import type { components } from './schema';
import { config } from '../config';
import { httpClient } from '../providers';

type Schemas = components['schemas'];
export type Community = Schemas['CommunityPageOutput'];
export type AreaPageInput = Schemas['AreaPageInput'];

const root = config.apiUrl + '/admin/community-pages';
const pageUrl = (id: string) => `${root}/${encodeURIComponent(id)}`;

export async function listCommunities(
  after: string | null,
  inactiveOnly: boolean,
  signal?: AbortSignal,
) {
  const params = new URLSearchParams();
  if (after) params.set('after', after);
  if (inactiveOnly) params.set('inactive', 'true');
  const { json } = await httpClient(params.size ? `${root}?${params}` : root, { signal });
  return json as Schemas['CommunityPageList'];
}

export async function listEditors(id: string, signal?: AbortSignal) {
  const { json } = await httpClient(`${pageUrl(id)}/editors`, { signal });
  return json as Schemas['EditorList'];
}

export async function postEvidence(id: string, signal?: AbortSignal) {
  const { json } = await httpClient(`${root}/posts/${encodeURIComponent(id)}/evidence`, { signal });
  return json as Schemas['PostEvidence'];
}

const write = (url: string, method: string, body?: object) =>
  httpClient(url, { method, body: body && JSON.stringify(body) });

export const createAreaPage = (data: AreaPageInput) => write(`${root}/areas`, 'POST', data);
export const transferClub = (id: string, user: string) =>
  write(`${pageUrl(id)}/transfer`, 'PUT', { user_id: user });
export const removeEditor = (id: string, user: string) =>
  write(`${pageUrl(id)}/editors/${encodeURIComponent(user)}`, 'DELETE');
export const deleteClub = (id: string) => write(pageUrl(id), 'DELETE');
export const moderatePostDelete = (id: string, reason: string) =>
  write(`${root}/posts/${encodeURIComponent(id)}`, 'DELETE', { reason });

export async function uploadCommunityCover(file: File) {
  const files = config.apiUrl + '/files';
  const signal = AbortSignal.timeout(120_000);
  const start = await httpClient(`${files}/photo-uploads`, { method: 'POST', signal });
  const form = start.json as Schemas['UploadOutput'];
  const data = new FormData();
  for (const [name, value] of Object.entries(form.fields)) data.append(name, value);
  data.append('file', file);
  const uploaded = await fetch(form.url, {
    method: 'POST',
    body: data,
    credentials: 'omit',
    signal,
  });
  if (!uploaded.ok) throw new Error('Cover upload failed');

  const path = `${files}/${encodeURIComponent(form.file.id)}`;
  const completed = await httpClient(`${path}/complete`, { method: 'POST', signal });
  let photo = completed.json as Schemas['FileOutput'];
  while (photo.status === 'pending' || photo.status === 'processing') {
    await new Promise((resolve) => window.setTimeout(resolve, 1000));
    const status = await httpClient(path, { signal });
    photo = status.json as Schemas['FileOutput'];
  }
  if (photo.status !== 'ready') throw new Error('Cover processing failed');
  return photo.id;
}
