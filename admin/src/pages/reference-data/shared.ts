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

export function cityName(cities: ReferenceEntry[], id: string, locale: string) {
  const city = cities.find((entry) => entry.id === id);
  return city?.kind === 'cities' ? (locale === 'ru' ? city.name_ru : city.name_en) : id;
}

export const problemCode = (error: unknown) =>
  error instanceof HttpError && isProblemDetails(error.body) ? error.body.code : undefined;
