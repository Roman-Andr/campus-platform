import { config } from '../config';
import { httpClient } from '../providers';
import type { components, operations } from './schema';

type Schemas = components['schemas'];
export type UserCard = Schemas['AdminUserCard'];
export type RoleAssignment = Schemas['RoleAssignmentOut'];
export type RoleInput = Schemas['RoleAssignmentInput'];
export const assignableRoles = [
  'headman',
  'moderator',
  'administrator',
] as const satisfies readonly Schemas['Role'][];
export type RecoveryInput = Schemas['LoginRecoveryInput'];
export type UserFilters = Pick<
  NonNullable<operations['admin_search_users']['parameters']['query']>,
  'q' | 'account_type' | 'role'
>;
export type UserHistory = 'interactions' | 'complaints' | 'blocks';

const users = '/admin/users';
const userPath = (id: string) => `${users}/${encodeURIComponent(id)}`;
const historyCursor = {
  interactions: 'cursor',
  complaints: 'complaints_cursor',
  blocks: 'blocks_cursor',
} as const satisfies Record<
  UserHistory,
  keyof NonNullable<operations['admin_get_user_card']['parameters']['query']>
>;

async function get<T>(path: string, signal: AbortSignal): Promise<T> {
  const { json } = await httpClient(config.apiUrl + path, { signal });
  return json as T;
}

async function change(path: string, method: 'POST' | 'DELETE', key: string, body?: object) {
  const { json } = await httpClient(config.apiUrl + path, {
    method,
    headers: new Headers({ 'Idempotency-Key': key }),
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return json;
}

export function searchUsers(filters: UserFilters, cursor: string | null, signal: AbortSignal) {
  const query = new URLSearchParams();
  for (const [name, value] of Object.entries({ ...filters, cursor })) {
    if (value) query.set(name, value);
  }
  return get<Schemas['Page_AdminUserSummary_']>(`${users}?${query}`, signal);
}

export const getUserCard = (id: string, signal: AbortSignal) => get<UserCard>(userPath(id), signal);

export async function getUserHistory<K extends UserHistory>(
  id: string,
  history: K,
  cursor: string,
  signal: AbortSignal,
): Promise<UserCard[K]> {
  const query = new URLSearchParams({ [historyCursor[history]]: cursor });
  const card = await get<UserCard>(`${userPath(id)}?${query}`, signal);
  return card[history];
}

export const assignUserRole = (id: string, input: RoleInput, key: string) =>
  change(`${userPath(id)}/roles`, 'POST', key, input);

export const revokeUserRole = (id: string, assignmentId: string, key: string) =>
  change(`${userPath(id)}/roles/${encodeURIComponent(assignmentId)}`, 'DELETE', key);

export const recoverUserLogin = (id: string, input: RecoveryInput, key: string) =>
  change(`${userPath(id)}/login-recovery`, 'POST', key, input);
