import { MenuItem } from '@mui/material';
import type { ResourcePlaces } from '../../api/resources';

export function placeOptions(places: ResourcePlaces, cityId?: string) {
  return (['dormitory', 'faculty'] as const).flatMap((kind) =>
    places[kind === 'dormitory' ? 'dormitories' : 'faculties']
      .filter((place) => cityId === undefined || place.city_id === cityId)
      .map((place) => (
        <MenuItem key={kind + place.id} value={`${kind}:${place.id}`}>
          {cityId === undefined && (
            <>{places.cities.find((city) => city.id === place.city_id)?.name} · </>
          )}
          {place.name}
        </MenuItem>
      )),
  );
}

export function formatResourceDate(date: string, locale: string, timeZone: string) {
  return new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    timeStyle: 'short',
    timeZone,
  }).format(new Date(date));
}
