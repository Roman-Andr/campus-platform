import type { components, paths } from './schema';
import { config } from '../config';
import { httpClient } from '../providers';

type Schemas = components['schemas'];
export type AreaKind = Schemas['AreaKind'];
export type OfficialListReport = Schemas['OfficialListReport'];
export type OfficialListForm =
  paths['/api/v1/admin/official-affiliation-lists']['post']['responses'][201]['content']['application/json'];
export type AdminAffiliationDetails = Schemas['AdminAffiliationDetails'];
export type AffiliationDocument = Schemas['AffiliationDocument'];
export type AdminAffiliationCard = Schemas['AdminAffiliationCard'];

const LISTS = '/admin/official-affiliation-lists';
const placesPath = {
  dormitory: '/university/dormitories',
  faculty: '/university/faculties',
} as const satisfies Record<AreaKind, string>;

async function get<T>(path: string, signal?: AbortSignal): Promise<T> {
  const { json } = await httpClient(config.apiUrl + path, { signal });
  return json as T;
}

async function post<T>(path: string, body?: object, key?: string): Promise<T> {
  const { json } = await httpClient(config.apiUrl + path, {
    method: 'POST',
    headers: key ? new Headers({ 'Idempotency-Key': key }) : undefined,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return json as T;
}

export const getCities = (signal?: AbortSignal) =>
  get<Schemas['CityList']>('/university/cities', signal);
export const getPlaces = (kind: AreaKind, city: string, signal?: AbortSignal) =>
  get<Schemas['CityPlaceList']>(`${placesPath[kind]}?city_id=${encodeURIComponent(city)}`, signal);

export const reportPath = (id: string) => `${LISTS}/${encodeURIComponent(id)}`;
export const getOfficialList = (id: string, signal?: AbortSignal) =>
  get<OfficialListReport>(reportPath(id), signal);

export const startOfficialList = (data: Schemas['OfficialListInput'], key: string) =>
  post<OfficialListForm>(LISTS, data, key);

export const completeOfficialList = (id: string, key: string) =>
  post<OfficialListReport>(`${reportPath(id)}/complete`, undefined, key);

const claimsPath = (user: string) => `/admin/users/${encodeURIComponent(user)}/affiliations`;

export const getAffiliationCard = (user: string, signal?: AbortSignal) =>
  get<AdminAffiliationCard>(`${claimsPath(user)}/card`, signal);

export const confirmAffiliation = (
  user: string,
  claim: string,
  input: Schemas['AffiliationDocumentInput'],
) =>
  post<Schemas['AffiliationSummary']>(
    `${claimsPath(user)}/${encodeURIComponent(claim)}/confirm`,
    input,
  );

export const revokeAffiliation = (
  user: string,
  claim: string,
  input: Schemas['AffiliationRevokeInput'],
) =>
  post<Schemas['AffiliationRevocation']>(
    `${claimsPath(user)}/${encodeURIComponent(claim)}/revoke`,
    input,
  );
