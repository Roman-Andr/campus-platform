import {
  Button,
  MenuItem,
  Paper,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableRow,
  TextField,
  Typography,
} from '@mui/material';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { useLocaleState, useTranslate } from 'react-admin';
import {
  listResources,
  resourcePlaces,
  type ManagedResource,
  type ResourceFilters,
  type ResourcePlaces,
} from '../../api/resources';
import { RequestError } from '../moderation/shared';
import { ResourceForm } from './ResourceForm';

const key = ['managed-booking-resources'];

function areaLabel(
  resource: Pick<ManagedResource, 'city_id' | 'dormitory_id' | 'faculty_id'>,
  places: ResourcePlaces,
  university: string,
) {
  const city = places.cities.find((item) => item.id === resource.city_id);
  const area = resource.dormitory_id
    ? places.dormitories.find((item) => item.id === resource.dormitory_id)?.name
    : resource.faculty_id
      ? places.faculties.find((item) => item.id === resource.faculty_id)?.name
      : university;
  return [city?.name, area].filter(Boolean).join(' · ');
}

export function ResourcesPage() {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const queryClient = useQueryClient();
  const [area, setArea] = useState('');
  const [status, setStatus] = useState('');
  const [editing, setEditing] = useState<ManagedResource | null | undefined>();
  const places = useQuery({
    queryKey: ['booking-resource-places', locale],
    queryFn: ({ signal }) => resourcePlaces(signal),
    retry: false,
  });
  const directory = places.data;
  const filters: ResourceFilters = {};
  if (status) filters.active = status === 'active';
  const [kind, id] = area.split(':');
  if (kind === 'university') filters.area_kind = 'university';
  if (kind === 'city') filters.city_id = id;
  if (kind === 'dormitory') filters.dormitory_id = id;
  if (kind === 'faculty') filters.faculty_id = id;
  const resources = useQuery({
    queryKey: [...key, filters, locale],
    queryFn: ({ signal }) => listResources(filters, signal),
    retry: false,
  });
  const label = (name: string) => t('app.resources.' + name);

  return (
    <Stack spacing={2} sx={{ py: 2 }}>
      <Typography variant="h4" component="h1">
        {label('title')}
      </Typography>
      <Stack direction={{ xs: 'column', sm: 'row' }} spacing={2}>
        <TextField
          select
          label={label('area')}
          value={area}
          onChange={(e) => {
            setArea(e.target.value);
          }}
          sx={{ minWidth: 220 }}
        >
          <MenuItem value="">{label('allAreas')}</MenuItem>
          <MenuItem value="university">{label('university')}</MenuItem>
          {directory?.cities.map((city) => (
            <MenuItem key={city.id} value={'city:' + city.id}>
              {city.name}
            </MenuItem>
          ))}
          {directory &&
            (['dormitory', 'faculty'] as const).flatMap((kind) =>
              directory[kind === 'dormitory' ? 'dormitories' : 'faculties'].map((place) => (
                <MenuItem key={kind + place.id} value={`${kind}:${place.id}`}>
                  {directory.cities.find((city) => city.id === place.city_id)?.name} · {place.name}
                </MenuItem>
              )),
            )}
        </TextField>
        <TextField
          select
          label={label('status')}
          value={status}
          onChange={(e) => {
            setStatus(e.target.value);
          }}
          sx={{ minWidth: 160 }}
        >
          <MenuItem value="">{label('allStatuses')}</MenuItem>
          <MenuItem value="active">{label('active')}</MenuItem>
          <MenuItem value="archived">{label('archived')}</MenuItem>
        </TextField>
        <Button
          variant="contained"
          disabled={!directory}
          onClick={() => {
            setEditing(null);
          }}
        >
          {label('create')}
        </Button>
      </Stack>
      <RequestError error={places.error ?? resources.error} />
      {resources.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {resources.data?.length === 0 && <Typography>{label('empty')}</Typography>}
      {Boolean(resources.data?.length) && (
        <Paper sx={{ overflowX: 'auto' }}>
          <Table aria-label={label('title')}>
            <TableHead>
              <TableRow>
                <TableCell>{label('name')}</TableCell>
                <TableCell>{label('area')}</TableCell>
                <TableCell>{label('status')}</TableCell>
                <TableCell>{label('actions')}</TableCell>
              </TableRow>
            </TableHead>
            <TableBody>
              {resources.data?.map((resource) => (
                <TableRow key={resource.id}>
                  <TableCell>{locale === 'ru' ? resource.name_ru : resource.name_en}</TableCell>
                  <TableCell>
                    {directory && areaLabel(resource, directory, label('university'))}
                  </TableCell>
                  <TableCell>
                    <Typography component="span" variant="body2">
                      {label(resource.active ? 'active' : 'archived')}
                    </Typography>
                    {resource.pending_change && (
                      <Typography variant="body2">
                        {t('app.resources.pending', {
                          date: new Intl.DateTimeFormat(locale, {
                            dateStyle: 'medium',
                            timeStyle: 'short',
                            timeZone: 'UTC',
                          }).format(new Date(resource.pending_change.effective_at)),
                        })}
                      </Typography>
                    )}
                  </TableCell>
                  <TableCell>
                    <Button
                      disabled={!directory}
                      onClick={() => {
                        setEditing(resource);
                      }}
                    >
                      {label('edit')}
                    </Button>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </Paper>
      )}
      {editing !== undefined && directory && (
        <ResourceForm
          places={directory}
          resource={editing ?? undefined}
          onClose={() => {
            setEditing(undefined);
            void queryClient.invalidateQueries({ queryKey: key });
          }}
        />
      )}
    </Stack>
  );
}
