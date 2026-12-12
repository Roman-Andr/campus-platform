import {
  Box,
  MenuItem,
  Paper,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  TextField,
  Typography,
} from '@mui/material';
import { LineChart } from '@mui/x-charts/LineChart';
import type { LineSeries } from '@mui/x-charts';
import { useState } from 'react';
import { useLocaleState, useTranslate } from 'react-admin';
import type { DashboardStatistics } from '../../api/dashboard';

const sum = <Row,>(rows: Row[], value: (row: Row) => number) =>
  rows.reduce((total, row) => total + value(row), 0);
const share = (total: number, count: number) => (count ? total / count : null);

type Metric = [string, string | number];
interface Point {
  day: string;
}
type Series<Row, Value = number | null> = [string, (row: Row) => Value];

function summarize<Row>(
  rows: Row[],
  series: Series<Row, number>[],
  format: (value: number) => string,
): Metric[] {
  return series.map(([label, value]) => [label, format(sum(rows, value))]);
}

function percentFormat(locale: string) {
  const formatter = new Intl.NumberFormat(locale, { style: 'percent', maximumFractionDigits: 1 });
  return (value: number) => formatter.format(value);
}

function Metrics({ items }: { items: Metric[] }) {
  return (
    <Box
      sx={{
        display: 'grid',
        gap: 1.5,
        gridTemplateColumns: 'repeat(auto-fit, minmax(138px, 1fr))',
      }}
    >
      {items.map(([label, value]) => (
        <Paper key={label} variant="outlined" sx={{ p: 1.75 }}>
          <Typography variant="body2" color="text.secondary">
            {label}
          </Typography>
          <Typography variant="h5">{value}</Typography>
        </Paper>
      ))}
    </Box>
  );
}

function Trend<Row extends Point>({
  label,
  rows,
  series,
  format,
}: {
  label: string;
  rows: Row[];
  series: Series<Row>[];
  format?: (value: number) => string;
}) {
  const [locale] = useLocaleState();
  const dates = new Intl.DateTimeFormat(locale, {
    timeZone: 'UTC',
    month: 'short',
    day: 'numeric',
  });
  const minimalTicks = Math.max(1, Math.ceil(rows.length / 6));
  const lines: LineSeries[] = series.map(([name, value]) => ({
    label: name,
    data: rows.map(value),
    showMark: rows.length <= 7,
    ...(format && { valueFormatter: (point) => (point === null ? '' : format(point)) }),
  }));
  return (
    <Paper component="figure" variant="outlined" sx={{ p: 1.5, m: 0, minWidth: 0 }}>
      <Typography component="figcaption" variant="subtitle1">
        {label}
      </Typography>
      <LineChart
        desc={label}
        height={260}
        series={lines}
        xAxis={[
          {
            scaleType: 'point',
            data: rows.map((row) => row.day),
            valueFormatter: (day: string) => dates.format(new Date(day)),
            tickLabelInterval: (_day, index) =>
              index % minimalTicks === 0 || index === rows.length - 1,
          },
        ]}
        yAxis={format ? [{ valueFormatter: format }] : undefined}
        grid={{ horizontal: true }}
      />
    </Paper>
  );
}

function TotalsTable({
  label,
  columns,
  rows,
}: {
  label: string;
  columns: string[];
  rows: (string | number)[][];
}) {
  const t = useTranslate();
  return (
    <TableContainer component={Paper} variant="outlined">
      <Typography component="h3" variant="subtitle1" sx={{ px: 2, pt: 1.5 }}>
        {label}
      </Typography>
      <Table size="small" aria-label={label}>
        <TableHead>
          <TableRow>
            {columns.map((name, index) => (
              <TableCell key={name} align={index ? 'right' : 'left'}>
                {name}
              </TableCell>
            ))}
          </TableRow>
        </TableHead>
        <TableBody>
          {rows.map(([name, ...values]) => (
            <TableRow key={name}>
              <TableCell component="th" scope="row">
                {name}
              </TableCell>
              {values.map((value, index) => (
                <TableCell key={columns[index + 1]} align="right">
                  {value}
                </TableCell>
              ))}
            </TableRow>
          ))}
          {rows.length === 0 && (
            <TableRow>
              <TableCell colSpan={columns.length}>{t('app.dashboard.empty')}</TableCell>
            </TableRow>
          )}
        </TableBody>
      </Table>
    </TableContainer>
  );
}

function ActivityAndListings({ data }: { data: DashboardStatistics }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const number = new Intl.NumberFormat(locale);
  const fmt = (value: number) => number.format(value);
  const latest = data.activity.at(-1);
  const scenarios = new Map<string, { published: number; completed: number }>();
  const volumes = new Map<string, { published: number; completed: number }>();
  for (const row of data.scenarios) {
    for (const [key, map] of [
      [row.kind, scenarios],
      [row.day, volumes],
    ] as const) {
      const counts = map.get(key) ?? { published: 0, completed: 0 };
      counts.published += row.published;
      counts.completed += row.completed;
      map.set(key, counts);
    }
  }
  const published = t('app.dashboard.published');
  const completed = t('app.dashboard.completed');
  type ActivityDay = DashboardStatistics['activity'][number];
  const activeUsers: Series<ActivityDay, number>[] = [
    [t('app.dashboard.dau'), (row) => row.dau],
    [t('app.dashboard.wau'), (row) => row.wau],
    [t('app.dashboard.mau'), (row) => row.mau],
  ];
  const registrations: Series<ActivityDay, number> = [
    t('app.dashboard.registrations'),
    (row) => row.registrations,
  ];

  return (
    <Stack spacing={2}>
      <Typography component="h2" variant="h6">
        {t('app.dashboard.activity')}
      </Typography>
      {latest && (
        <Metrics
          items={[
            ...activeUsers.map(([label, value]): Metric => [label, fmt(value(latest))]),
            ...summarize(data.activity, [registrations], fmt),
          ]}
        />
      )}
      <Trend
        label={t('app.dashboard.activityDaily')}
        rows={data.activity}
        series={[...activeUsers, registrations]}
      />
      <Typography component="h2" variant="h6">
        {t('app.dashboard.listings')}
      </Typography>
      <Trend
        label={t('app.dashboard.listingsDaily')}
        rows={data.activity}
        series={[
          [published, ({ day }) => volumes.get(day)?.published ?? 0],
          [completed, ({ day }) => volumes.get(day)?.completed ?? 0],
        ]}
      />
      <Box sx={{ display: 'grid', gap: 2, gridTemplateColumns: { xs: '1fr', md: '1fr 1fr' } }}>
        <TotalsTable
          label={t('app.dashboard.categories')}
          columns={[t('app.dashboard.category'), published]}
          rows={data.categories.map((row) => [
            locale === 'ru' ? row.name_ru : row.name_en,
            fmt(row.published),
          ])}
        />
        <TotalsTable
          label={t('app.dashboard.scenarios')}
          columns={[t('app.dashboard.scenario'), published, completed]}
          rows={[...scenarios]
            .sort((a, b) => b[1].published - a[1].published)
            .map(([kind, counts]) => [
              t(`app.dashboard.kinds.${kind}`, { _: kind }),
              fmt(counts.published),
              fmt(counts.completed),
            ])}
        />
      </Box>
    </Stack>
  );
}

function TrustAndModeration({ data }: { data: DashboardStatistics }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [reviewKind, setReviewKind] = useState('auto_hidden');
  const rounded = new Intl.NumberFormat(locale, { maximumFractionDigits: 1 });
  const fmt = (value: number) => rounded.format(value);
  const pct = percentFormat(locale);
  const trust = data.trust;
  const qr = share(
    sum(trust, (row) => row.qr),
    sum(trust, (row) => row.completed_with_meeting),
  );
  const review = data.reviews.find((row) => row.kind === reviewKind);
  const daily = new Map(
    data.review_days.filter((row) => row.kind === reviewKind).map((row) => [row.day, row]),
  );
  const incidents: Series<DashboardStatistics['trust'][number], number>[] = [
    [t('app.dashboard.noShows'), (row) => row.no_shows],
    [t('app.dashboard.cancellations'), (row) => row.cancelled_after_acceptance],
    [t('app.dashboard.late'), (row) => row.late_cancellations],
  ];
  const qrLabel = t('app.dashboard.qr');
  const median = t('app.dashboard.median');
  const p90 = t('app.dashboard.p90');
  const target = t('app.dashboard.target');
  const unavailable = t('app.dashboard.unavailable');

  return (
    <Stack spacing={2}>
      <Typography component="h2" variant="h6">
        {t('app.dashboard.trust')}
      </Typography>
      <Metrics
        items={[
          [qrLabel, qr === null ? unavailable : pct(qr)],
          [t('app.dashboard.offlineQr'), fmt(sum(trust, (row) => row.offline_qr))],
          ...summarize(trust, incidents, fmt),
        ]}
      />
      <Trend
        label={t('app.dashboard.qrDaily')}
        rows={trust}
        series={[[qrLabel, (row) => row.qr_share]]}
        format={pct}
      />
      <Trend label={t('app.dashboard.incidentsDaily')} rows={trust} series={incidents} />
      <Typography component="h2" variant="h6">
        {t('app.dashboard.moderation')}
      </Typography>
      <Typography variant="body2" color="text.secondary">
        {t('app.dashboard.globalZone', { zone: data.university_timezone })}
      </Typography>
      <Metrics
        items={[[t('app.dashboard.ownCases'), fmt(sum(trust, (row) => row.own_case_decisions))]]}
      />
      <TotalsTable
        label={t('app.dashboard.sla')}
        columns={[
          t('app.dashboard.caseKind'),
          target,
          t('app.dashboard.resolved'),
          median,
          p90,
          t('app.dashboard.resolvedLate'),
          t('app.dashboard.openOverdue'),
        ]}
        rows={data.reviews.map((row) => [
          t(`app.dashboard.reviewKinds.${row.kind}`),
          fmt(row.target_hours),
          fmt(row.resolved),
          typeof row.median_hours === 'number' ? fmt(row.median_hours) : unavailable,
          typeof row.p90_hours === 'number' ? fmt(row.p90_hours) : unavailable,
          fmt(row.resolved_late),
          fmt(row.open_overdue),
        ])}
      />
      <TextField
        select
        size="small"
        label={t('app.dashboard.caseKind')}
        value={reviewKind}
        onChange={(event) => {
          setReviewKind(event.target.value);
        }}
        sx={{ alignSelf: 'flex-start', minWidth: 190 }}
      >
        {data.reviews.map(({ kind }) => (
          <MenuItem key={kind} value={kind}>
            {t(`app.dashboard.reviewKinds.${kind}`)}
          </MenuItem>
        ))}
      </TextField>
      <Trend
        label={t('app.dashboard.slaDaily')}
        rows={trust}
        series={[
          [median, ({ day }) => daily.get(day)?.median_hours ?? null],
          [p90, ({ day }) => daily.get(day)?.p90_hours ?? null],
          [target, () => review?.target_hours ?? null],
        ]}
      />
    </Stack>
  );
}

function AiReport({ data }: { data: DashboardStatistics }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const dollars = new Intl.NumberFormat(locale, {
    style: 'currency',
    currency: 'USD',
    maximumFractionDigits: 6,
  });
  const currency = (value: number) => dollars.format(value);
  const integer = new Intl.NumberFormat(locale);
  const number = (value: number) => integer.format(value);
  const pct = percentFormat(locale);
  type AiDay = DashboardStatistics['ai'][number];
  const requests: Series<AiDay, number>[] = [[t('app.dashboard.requests'), (row) => row.requests]];
  const tokens: Series<AiDay, number>[] = [
    [t('app.dashboard.input'), (row) => row.input_tokens],
    [t('app.dashboard.output'), (row) => row.output_tokens],
    [t('app.dashboard.unallocated'), (row) => row.unallocated_tokens],
  ];
  const cost = t('app.dashboard.cost');
  const outcomes = [
    ['confirmed', 'confirmed_share'],
    ['rejected', 'rejected_share'],
    ['expired', 'expired_share'],
  ] as const;
  const actions = outcomes.map(([count, dailyShare]) => ({
    label: t(`app.dashboard.${count}`),
    total: sum(data.ai, (row) => row[count]),
    daily: (row: AiDay) => row[dailyShare],
  }));
  const unavailable = t('app.dashboard.unavailable');
  const rows = data.ai;
  const proposals = sum(rows, (row) => row.proposed);
  const outcome = (count: number) => (proposals ? pct(count / proposals) : unavailable);

  return (
    <Stack spacing={2}>
      <Typography component="h2" variant="h6">
        {t('app.dashboard.ai')}
      </Typography>
      <Typography variant="body2" color="text.secondary">
        {t('app.dashboard.globalZone', { zone: data.university_timezone })}
      </Typography>
      <Typography variant="body2" color="text.secondary">
        {t('app.dashboard.aiHistory')}
      </Typography>
      <Metrics
        items={[
          ...summarize(rows, requests, number),
          ...summarize(rows, tokens, number),
          [
            cost,
            rows.some((row) => row.estimated_cost_usd === null)
              ? unavailable
              : currency(sum(rows, (row) => row.estimated_cost_usd ?? 0)),
          ],
        ]}
      />
      <Trend label={t('app.dashboard.requestsDaily')} rows={rows} series={requests} />
      <Trend label={t('app.dashboard.tokensDaily')} rows={rows} series={tokens} />
      <Trend
        label={t('app.dashboard.costDaily')}
        rows={rows}
        series={[[cost, (row) => row.estimated_cost_usd]]}
        format={currency}
      />
      <Metrics
        items={[
          [t('app.dashboard.proposed'), number(proposals)],
          ...actions.map(({ label, total }): Metric => [label, outcome(total)]),
        ]}
      />
      <Trend
        label={t('app.dashboard.actionsDaily')}
        rows={rows}
        series={actions.map(({ label, daily }) => [label, daily])}
        format={pct}
      />
    </Stack>
  );
}

export function DashboardReport({ data }: { data: DashboardStatistics }) {
  const t = useTranslate();
  return (
    <Stack spacing={3}>
      <Typography variant="body2" color="text.secondary">
        {t('app.dashboard.areaZone', { zone: data.area_timezone })}
      </Typography>
      <ActivityAndListings data={data} />
      <TrustAndModeration data={data} />
      <AiReport data={data} />
    </Stack>
  );
}
