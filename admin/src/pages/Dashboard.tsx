import {
  Button,
  LinearProgress,
  Menu,
  MenuItem,
  Paper,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useMutation } from '@tanstack/react-query';
import { useState, type SubmitEvent } from 'react';
import { Title, useLocaleState, usePermissions, useTranslate } from 'react-admin';
import { Navigate } from 'react-router-dom';
import {
  downloadDashboardReport,
  useDashboard,
  type DashboardFilters,
  type DashboardReportName,
} from '../api/dashboard';
import { useReferenceList } from '../api/referenceData';
import { DashboardReport } from './dashboard/DashboardReport';
import { queueRoute } from './moderation/QueuePage';
import { RequestError } from './moderation/shared';

const reportLabels: Record<DashboardReportName, string> = {
  activity: 'activityDaily',
  scenarios: 'listingsDaily',
  categories: 'categories',
  trust: 'trust',
  'moderation-daily': 'slaDaily',
  'moderation-summary': 'sla',
  ai: 'ai',
};
const reports = Object.keys(reportLabels) as DashboardReportName[];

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
  const [exportMenu, setExportMenu] = useState<HTMLElement | null>(null);
  const csv = useMutation({
    mutationFn: ([report, applied]: Parameters<typeof downloadDashboardReport>) =>
      downloadDashboardReport(report, applied),
  });
  const dashboard = useDashboard(filters);
  const dormitories = useReferenceList('dormitories');
  const faculties = useReferenceList('faculties');
  const data = dashboard.data;

  const areas = [
    {
      kind: 'dormitory_id',
      items: dormitories.data,
      label: t('app.users.dormitory'),
    },
    {
      kind: 'faculty_id',
      items: faculties.data,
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
              (items ?? [])
                .filter((item) => 'name_ru' in item)
                .map((item) => (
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
          <Button
            id="dashboard-export-button"
            aria-haspopup="menu"
            aria-expanded={Boolean(exportMenu)}
            aria-controls={exportMenu ? 'dashboard-export-menu' : undefined}
            disabled={!data || dashboard.isFetching || dashboard.isError || csv.isPending}
            onClick={(event) => {
              setExportMenu(event.currentTarget);
            }}
          >
            {t('app.dashboard.exportCsv')}
          </Button>
          <Menu
            anchorEl={exportMenu}
            open={Boolean(exportMenu)}
            onClose={() => {
              setExportMenu(null);
            }}
            slotProps={{
              list: { id: 'dashboard-export-menu', 'aria-labelledby': 'dashboard-export-button' },
            }}
          >
            {reports.map((report) => (
              <MenuItem
                key={report}
                onClick={() => {
                  setExportMenu(null);
                  if (data) csv.mutate([report, { ...filters, start: data.start, end: data.end }]);
                }}
              >
                {t(`app.dashboard.${reportLabels[report]}`)}
              </MenuItem>
            ))}
          </Menu>
        </Stack>
        <RequestError error={dormitories.error ?? faculties.error} />
        <RequestError error={csv.error} />
      </Paper>
      {dashboard.isFetching && <LinearProgress />}
      <RequestError error={dashboard.error} />
      {data && <DashboardReport data={data} />}
    </Stack>
  );
}
