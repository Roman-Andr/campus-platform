import { config } from '../config';
import { httpClient } from '../providers';
import type { components } from './schema';

type Schemas = components['schemas'];
export type ForumSection = Schemas['SectionOutput'];
export type ForumTopic = Schemas['TopicOutput'];
export type TopicFlags = Partial<Schemas['TopicFlags']>;

const root = config.apiUrl + '/admin/forum';
const sectionPath = (id: string) => `/sections/${encodeURIComponent(id)}`;
const casePath = (id: string) => `/cases/${encodeURIComponent(id)}`;

async function read<T>(path: string, signal?: AbortSignal): Promise<T> {
  const { json } = await httpClient(root + path, { signal });
  return json as T;
}

function write(path: string, method: string, body: object, key: string) {
  return httpClient(root + path, {
    method,
    body: JSON.stringify(body),
    headers: new Headers({ 'Idempotency-Key': key }),
  });
}

export const forumSections = (signal?: AbortSignal) =>
  read<Schemas['SectionList']>('/sections', signal);
export const forumTopics = (id: string, offset: number, signal?: AbortSignal) =>
  read<Schemas['TopicList']>(`${sectionPath(id)}/topics?offset=${String(offset)}`, signal);
export const forumEvidence = (id: string, signal?: AbortSignal) =>
  read<Schemas['ForumEvidence']>(`${casePath(id)}/evidence`, signal);

export const createSection = (body: Schemas['CreateSectionInput'], key: string) =>
  write('/sections', 'POST', body, key);
export const updateSection = (id: string, body: Schemas['UpdateSectionInput'], key: string) =>
  write(sectionPath(id), 'PUT', body, key);
export const updateTopic = (id: string, body: TopicFlags, key: string) =>
  write(`/topics/${encodeURIComponent(id)}/flags`, 'PATCH', body, key);
export const removeForumContent = (caseId: string, reason: string, key: string) =>
  write(`${casePath(caseId)}/content`, 'DELETE', { reason }, key);

export const solvableReplies = (topicId: string, offset: number, signal?: AbortSignal) =>
  read<Schemas['SolvableReplies']>(
    `/topics/${encodeURIComponent(topicId)}/solvable-replies?offset=${String(offset)}`,
    signal,
  );
