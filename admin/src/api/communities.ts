import type { components } from './schema';
import { config } from '../config';
import { httpClient } from '../providers';

type Schemas = components['schemas'];
export type Community = Schemas['CommunityPageOutput'];
export type AreaPageInput = Schemas['AreaPageInput'];

const root = config.apiUrl + '/admin/community-pages';
const pageUrl = (id: string) => `${root}/${encodeURIComponent(id)}`;

export async function listCommunities(after: string | null, signal?: AbortSignal) {
  const url = after ? `${root}?after=${encodeURIComponent(after)}` : root;
  const { json } = await httpClient(url, { signal });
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
export const moderatePostDelete = (id: string) =>
  write(`${root}/posts/${encodeURIComponent(id)}`, 'DELETE');
