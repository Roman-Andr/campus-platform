import { config } from '../config';
import { httpClient } from '../providers';
import type { components, operations } from './schema';

type Schemas = components['schemas'];
export type ManagedResource = Schemas['ResourceDetails'];
export type ResourceInput = Schemas['ResourceInput'];
export type ResourceFilters = NonNullable<
  operations['list_managed_booking_resources']['parameters']['query']
>;
export type ResourceCity = Schemas['CityList']['items'][number];
export type ResourceArea = Schemas['CityPlaceList']['items'][number];

const resourcesUrl = config.apiUrl + '/resources';

export async function listResources(filters: ResourceFilters, signal?: AbortSignal) {
  const query = new URLSearchParams();
  for (const [field, value] of Object.entries(filters)) {
    if (value != null) query.set(field, String(value));
  }
  const { json } = await httpClient(`${resourcesUrl}/managed?${query}`, { signal });
  return (json as Schemas['ManagedResources']).items;
}

export async function resourcePlaces(signal?: AbortSignal) {
  const university = config.apiUrl + '/university';
  const [cities, dormitories, faculties] = await Promise.all([
    httpClient(university + '/cities', { signal }),
    httpClient(university + '/dormitories', { signal }),
    httpClient(university + '/faculties', { signal }),
  ]);
  return {
    cities: (cities.json as Schemas['CityList']).items,
    dormitories: (dormitories.json as Schemas['CityPlaceList']).items,
    faculties: (faculties.json as Schemas['CityPlaceList']).items,
  };
}

export type ResourcePlaces = Awaited<ReturnType<typeof resourcePlaces>>;

export async function saveResource(
  body: ResourceInput,
  key: string,
  resource: ManagedResource | undefined,
  defer: boolean,
) {
  const url = resource
    ? `${resourcesUrl}/${encodeURIComponent(resource.id)}?version=${String(resource.version)}&defer=${String(defer)}`
    : resourcesUrl;
  await httpClient(url, {
    method: resource ? 'PUT' : 'POST',
    body: JSON.stringify(body),
    headers: new Headers({ 'Idempotency-Key': key }),
  });
}
