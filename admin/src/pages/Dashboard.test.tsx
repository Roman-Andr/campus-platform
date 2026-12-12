import { QueryClient } from '@tanstack/react-query';
import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext, type AuthProvider } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import type { DashboardStatistics } from '../api/dashboard';
import { i18nProvider } from '../i18n';
import { ru } from '../i18n/ru';
import { Dashboard } from './Dashboard';

vi.mock('../providers', async () => {
  const { createHttpClient } = await import('../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});
vi.mock('@mui/x-charts/LineChart', () => ({ LineChart: () => null }));

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

test('exports the selected family with the applied area and server dates, not draft inputs', async () => {
  const path = '/api/v1/admin/dashboard';
  const start = '2026-12-01';
  const end = '2026-12-03';
  const data: DashboardStatistics = {
    start,
    end,
    today: end,
    max_days: 366,
    university_timezone: 'Europe/Moscow',
    area_timezone: 'Europe/Moscow',
    activity: [],
    scenarios: [],
    categories: [],
    trust: [],
    reviews: [
      { kind: 'auto_hidden', target_hours: 24, resolved: 0, resolved_late: 0, open_overdue: 0 },
    ],
    review_days: [],
    ai: [],
  };
  const exportPath = `${path}/export/moderation-daily?dormitory_id=dorm&start=${start}&end=${end}`;
  const filename = 'campus-moderation-daily.csv';
  const fetch = vi.spyOn(globalThis, 'fetch').mockImplementation((url, init) => {
    if (url === '/api/v1/admin/reference-data/dormitories') {
      return Promise.resolve(
        Response.json({ items: [{ id: 'dorm', name_ru: 'Дубки', name_en: 'Dubki' }] }),
      );
    }
    if (url === '/api/v1/admin/reference-data/faculties')
      return Promise.resolve(Response.json({ items: [] }));
    if (url === path || url === `${path}?dormitory_id=dorm`)
      return Promise.resolve(Response.json(data));
    expect(url).toBe(exportPath);
    expect(new Headers(init?.headers).get('Accept-Language')).toBe('ru');
    return Promise.resolve(
      new Response('date,count', {
        headers: { 'Content-Disposition': `attachment; filename="${filename}"` },
      }),
    );
  });
  const download = vi.fn<(filename: string) => void>();
  const createObjectURL = vi.fn(() => 'blob:dashboard-report');
  const revokeObjectURL = vi.fn();
  vi.stubGlobal('URL', Object.assign(class extends URL {}, { createObjectURL, revokeObjectURL }));
  vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(function (
    this: HTMLAnchorElement,
  ) {
    download(this.download);
  });
  const authProvider: AuthProvider = {
    login: () => Promise.resolve(),
    logout: () => Promise.resolve(),
    checkAuth: () => Promise.resolve(),
    checkError: () => Promise.resolve(),
    getPermissions: () => Promise.resolve(['administrator']),
  };
  await i18nProvider.changeLocale('ru');
  const user = userEvent.setup();
  render(
    <MemoryRouter>
      <AdminContext
        queryClient={new QueryClient()}
        i18nProvider={i18nProvider}
        authProvider={authProvider}
      >
        <Dashboard />
      </AdminContext>
    </MemoryRouter>,
  );
  const labels = ru.app.dashboard;
  const button = await screen.findByRole('button', { name: labels.exportCsv });
  const area = screen.getByRole('combobox', { name: labels.area });
  await user.click(area);
  const dorm = await screen.findByRole('option', { name: /Дубки/ });
  await user.click(dorm);
  await user.click(screen.getByRole('button', { name: labels.apply }));
  await waitFor(() => {
    expect(fetch.mock.calls.some(([url]) => url === `${path}?dormitory_id=dorm`)).toBe(true);
  });
  await waitFor(() => expect(button).toBeEnabled());
  await user.click(area);
  await user.click(screen.getByRole('option', { name: labels.allAreas }));
  await user.click(button);
  const menu = await screen.findByRole('menu', { name: labels.exportCsv });
  expect(within(menu).getAllByRole('menuitem')).toHaveLength(7);
  await user.click(within(menu).getByRole('menuitem', { name: labels.slaDaily }));
  await waitFor(() => {
    expect(download).toHaveBeenCalledWith(filename);
  });
  expect(createObjectURL).toHaveBeenCalledWith(expect.any(Blob));
  await waitFor(() => {
    expect(revokeObjectURL).toHaveBeenCalledWith('blob:dashboard-report');
  });
});
