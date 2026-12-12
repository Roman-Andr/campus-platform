import { HttpError } from 'react-admin';
import type { ReferenceEntry, ReferenceKind } from '../../api/referenceData';
import { isProblemDetails } from '../../providers/problemDetails';

export const kinds = [
  'cities',
  'dormitories',
  'faculties',
  'email-domains',
  'categories',
  'skill-tags',
] as const satisfies readonly ReferenceKind[];

export const referencePath = (kind: ReferenceKind) => '/reference-data/' + kind;
export const hasCampus = (kind: ReferenceKind) => kind === 'dormitories' || kind === 'faculties';

const localizedFields = ['code', 'name_ru', 'name_en'] as const;
const domainFields = ['domain', 'account_type'] as const;
export type ReferenceField =
  (typeof localizedFields)[number] | (typeof domainFields)[number] | 'city_id' | 'timezone';

export function referenceFields(kind: ReferenceKind): readonly ReferenceField[] {
  if (kind === 'email-domains') return domainFields;
  if (kind === 'cities') return [...localizedFields, 'timezone'];
  return hasCampus(kind) ? [...localizedFields, 'city_id'] : localizedFields;
}

const localizedName = (entry: { name_ru: string; name_en: string }, locale: string) =>
  locale === 'ru' ? entry.name_ru : entry.name_en;

export const referenceName = (entry: ReferenceEntry, locale: string) =>
  entry.kind === 'email-domains' ? entry.domain : localizedName(entry, locale);

export function cityName(cities: ReferenceEntry[], id: string, locale: string) {
  const city = cities.find((entry) => entry.id === id);
  return city?.kind === 'cities' ? localizedName(city, locale) : id;
}

export const cityChoices = (cities: ReferenceEntry[], locale: string) =>
  cities.map((city) => ({
    value: city.id,
    label: city.kind === 'cities' ? localizedName(city, locale) : city.id,
  }));

export const problemCode = (error: unknown) =>
  error instanceof HttpError && isProblemDetails(error.body) ? error.body.code : undefined;
