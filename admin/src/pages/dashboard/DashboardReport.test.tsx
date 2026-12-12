import { render, screen } from '@testing-library/react';
import type { LineSeries } from '@mui/x-charts';
import { AdminContext } from 'react-admin';
import type { DashboardStatistics } from '../../api/dashboard';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { ru } from '../../i18n/ru';
import { DashboardReport } from './DashboardReport';

const charts = vi.hoisted(() => new Map<string, LineSeries[]>());
vi.mock('@mui/x-charts/LineChart', () => ({
  LineChart: ({ desc, series }: { desc: string; series: LineSeries[] }) => {
    charts.set(desc, series);
    return null;
  },
}));

const start = '2026-12-01';
const end = '2026-12-02';
const data: DashboardStatistics = {
  start,
  end,
  today: end,
  max_days: 366,
  university_timezone: 'Europe/Moscow',
  area_timezone: 'Europe/Samara',
  activity: [
    { day: start, dau: 7, wau: 12, mau: 30, registrations: 3 },
    { day: end, dau: 9, wau: 14, mau: 22, registrations: 2 },
  ],
  scenarios: [],
  categories: [{ id: 'a', name_ru: 'Мебель', name_en: 'Furniture', published: 2 }],
  reviews: [
    { kind: 'auto_hidden', target_hours: 24, resolved: 0, resolved_late: 0, open_overdue: 0 },
  ],
  review_days: [],
  trust: [start, end].map((day, index) => ({
    day,
    qr: 1,
    qr_share: index === 0 ? 1 : 1 / 4,
    completed_with_meeting: index === 0 ? 1 : 4,
    offline_qr: index,
    no_shows: index + 1,
    cancelled_after_acceptance: index + 3,
    late_cancellations: index + 5,
    own_case_decisions: index,
  })),
  ai: [start, end].map((day, index) => ({
    day,
    requests: index + 9,
    input_tokens: index + 1000,
    output_tokens: index + 500,
    unallocated_tokens: index + 200,
    estimated_cost_usd: index === 0 ? 0.25 : null,
    proposed: 0,
    confirmed: 0,
    rejected: 0,
    expired: 0,
    confirmed_share: null,
    rejected_share: null,
    expired_share: null,
  })),
};

function metric(label: string, value: string) {
  expect(screen.getByText(label).nextElementSibling?.textContent).toBe(value);
}

function trend(heading: string, label: string) {
  return charts.get(heading)?.find((series) => series.label === label)?.data;
}

test.each([
  ['en', en.app.dashboard, 'Furniture'],
  ['ru', ru.app.dashboard, 'Мебель'],
] as const)(
  'keeps dashboard totals, trends and missing values consistent in %s',
  async (locale, labels, category) => {
    charts.clear();
    await i18nProvider.changeLocale(locale);
    render(
      <AdminContext i18nProvider={i18nProvider}>
        <DashboardReport data={data} />
      </AdminContext>,
    );

    const number = new Intl.NumberFormat(locale);
    const percent = new Intl.NumberFormat(locale, { style: 'percent' });
    expect(screen.getByRole('rowheader', { name: category })).toBeVisible();
    for (const [label, samples, total] of [
      [labels.dau, [7, 9], 9],
      [labels.wau, [12, 14], 14],
      [labels.mau, [30, 22], 22],
      [labels.registrations, [3, 2], 5],
    ] as const) {
      metric(label, number.format(total));
      expect(trend(labels.activityDaily, label)).toEqual(samples);
    }
    metric(labels.qr, percent.format(2 / 5));
    expect(trend(labels.qrDaily, labels.qr)).toEqual([1, 1 / 4]);
    for (const [label, samples] of [
      [labels.noShows, [1, 2]],
      [labels.cancellations, [3, 4]],
      [labels.late, [5, 6]],
    ] as const) {
      metric(label, number.format(samples[0] + samples[1]));
      expect(trend(labels.incidentsDaily, label)).toEqual(samples);
    }

    metric(labels.requests, number.format(19));
    expect(trend(labels.requestsDaily, labels.requests)).toEqual([9, 10]);
    for (const [label, samples] of [
      [labels.input, [1000, 1001]],
      [labels.output, [500, 501]],
      [labels.unallocated, [200, 201]],
    ] as const) {
      metric(label, number.format(samples[0] + samples[1]));
      expect(trend(labels.tokensDaily, label)).toEqual(samples);
    }
    metric(labels.cost, labels.unavailable);
    expect(trend(labels.costDaily, labels.cost)).toEqual([0.25, null]);
    metric(labels.confirmed, labels.unavailable);
    expect(trend(labels.actionsDaily, labels.confirmed)).toEqual([null, null]);
  },
);

test('keeps aggregate AI outcomes weighted by all proposals rather than averaging daily shares', async () => {
  charts.clear();
  await i18nProvider.changeLocale('en');
  const rows = data.ai.map((row, index) => ({
    ...row,
    ...(index === 0
      ? { proposed: 1, confirmed: 1, confirmed_share: 1 }
      : { proposed: 4, rejected: 2, rejected_share: 0.5, expired: 1, expired_share: 0.25 }),
  }));
  render(
    <AdminContext i18nProvider={i18nProvider}>
      <DashboardReport data={{ ...data, ai: rows }} />
    </AdminContext>,
  );

  const labels = en.app.dashboard;
  metric(labels.proposed, '5');
  metric(labels.confirmed, '20%');
  metric(labels.rejected, '40%');
  metric(labels.expired, '20%');
  expect(trend(labels.actionsDaily, labels.confirmed)).toEqual([1, null]);
  expect(trend(labels.actionsDaily, labels.rejected)).toEqual([null, 0.5]);
  expect(trend(labels.actionsDaily, labels.expired)).toEqual([null, 0.25]);
});
