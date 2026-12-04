import {
  Button,
  LinearProgress,
  MenuItem,
  Paper,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useState, type SubmitEvent } from 'react';
import { Title, useLocaleState, usePermissions, useTranslate } from 'react-admin';
import { Navigate } from 'react-router-dom';
import { useDashboard, type DashboardFilters } from '../api/dashboard';
import { useReferenceList } from '../api/referenceData';
import { DashboardReport } from './dashboard/DashboardReport';
import { queueRoute } from './moderation/QueuePage';
import { RequestError } from './moderation/shared';

export function Dashboard() {
  const { permissions, isPending, error } = usePermissions<string[]>();
  if (isPending) return <LinearProgress />;
  if (error) return <RequestError error={error} />;
  if (!permissions?.includes('administrator')) return <Navigate to={queueRoute} replace />;
  return <Statistics />;
}

function Statistics() {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [filters, setFilters] = useState<DashboardFilters>({});
  const [dates, setDates] = useState<Pick<DashboardFilters, 'start' | 'end'>>({});
  const [area, setArea] = useState('');
  const dashboard = useDashboard(filters);
  const dormitories = useReferenceList('dormitories');
  const faculties = useReferenceList('faculties');
  const data = dashboard.data;

  const areas = [
    {
      kind: 'dormitory_id',
      items: dormitories.data?.filter((item) => item.kind === 'dormitories'),
      label: t('app.users.dormitory'),
    },
    {
      kind: 'faculty_id',
      items: faculties.data?.filter((item) => item.kind === 'faculties'),
      label: t('app.users.faculty'),
    },
  ];

  function submit(event: SubmitEvent<HTMLFormElement>) {
    event.preventDefault();
    const [key, id] = area.split(':');
    const scope =
      key === 'dormitory_id'
        ? { dormitory_id: id }
        : key === 'faculty_id'
          ? { faculty_id: id }
          : {};
    setFilters({ ...dates, ...scope });
  }

  return (
    <Stack spacing={2} sx={{ p: { xs: 1, sm: 2 } }}>
      <Title title="app.dashboard.title" />
      <Typography component="h1" variant="h5">
        {t('app.dashboard.title')}
      </Typography>
      <Paper component="form" onSubmit={submit} variant="outlined" sx={{ p: 2 }}>
        <Stack
          direction={{ xs: 'column', sm: 'row' }}
          spacing={2}
          sx={{ alignItems: { sm: 'center' } }}
        >
          {(['start', 'end'] as const).map((field) => (
            <TextField
              key={field}
              type="date"
              size="small"
              label={t(`app.dashboard.${field}`)}
              value={dates[field] ?? data?.[field] ?? ''}
              slotProps={{ inputLabel: { shrink: true } }}
              onChange={(event) => {
                setDates({ ...dates, [field]: event.target.value });
              }}
            />
          ))}
          <TextField
            select
            size="small"
            label={t('app.dashboard.area')}
            value={area}
            onChange={(event) => {
              setArea(event.target.value);
            }}
            sx={{ minWidth: 220 }}
          >
            <MenuItem value="">{t('app.dashboard.allAreas')}</MenuItem>
            {areas.flatMap(({ kind, items, label }) =>
              (items ?? []).map((item) => (
                <MenuItem key={item.id} value={`${kind}:${item.id}`}>
                  {label} · {locale === 'ru' ? item.name_ru : item.name_en}
                </MenuItem>
              )),
            )}
          </TextField>
          <Button type="submit" variant="contained" disabled={dashboard.isFetching}>
            {t('app.dashboard.apply')}
          </Button>
          <Button
            onClick={() => {
              setDates({});
              setArea('');
              setFilters({});
            }}
          >
            {t('app.dashboard.reset')}
          </Button>
        </Stack>
        <RequestError error={dormitories.error ?? faculties.error} />
      </Paper>
      {dashboard.isFetching && <LinearProgress />}
      <RequestError error={dashboard.error} />
      {data && <DashboardReport data={data} />}
    </Stack>
  );
}
