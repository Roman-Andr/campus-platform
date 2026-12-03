import { QueryClient } from '@tanstack/react-query';
import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext, type AuthProvider } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import type { AiPolicy, AiSettingsReport } from '../api/aiSettings';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { ru } from '../i18n/ru';
import { AiSettingsPage } from './AiSettingsPage';
import { AdministratorOnly } from './moderation/shared';

vi.mock('../providers', async () => {
  const { createHttpClient } = await import('../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});

const path = '/api/v1/admin/ai/settings';
const messages = en.app.aiSettings;
const report: AiSettingsReport = {
  version: 0,
  policy: {
    enabled: true,
    daily_requests: 30,
    daily_tokens: 50000,
    monthly_tokens: 100,
    embedding_reserve: 20,
  },
  chat_provider: 'anthropic',
  chat_model: 'configured-chat',
  embedding_provider: 'openai',
  embedding_model: 'configured-embedding',
  month: '2026-12-01',
  resets_on: '2027-01-01',
  chat_tokens: 70,
  embedding_tokens: 30,
  quota_percent: 100,
  alert_percent: 80,
  warning_sent: true,
  monthly_exhausted: true,
  chat_quota_exhausted: false,
  daily: [
    { day: '2026-12-01', chat_tokens: 30, embedding_tokens: 10 },
    { day: '2026-12-02', chat_tokens: 40, embedding_tokens: 20 },
  ],
};

async function renderPage(locale = 'en', permissions = ['administrator']) {
  const authProvider: AuthProvider = {
    login: () => Promise.resolve(),
    logout: () => Promise.resolve(),
    checkAuth: () => Promise.resolve(),
    checkError: () => Promise.resolve(),
    getPermissions: () => Promise.resolve(permissions),
  };
  await i18nProvider.changeLocale(locale);
  render(
    <MemoryRouter>
      <AdminContext
        queryClient={new QueryClient()}
        i18nProvider={i18nProvider}
        authProvider={authProvider}
      >
        <AdministratorOnly>
          <AiSettingsPage />
        </AdministratorOnly>
      </AdminContext>
    </MemoryRouter>,
  );
  return userEvent.setup();
}

afterEach(() => vi.restoreAllMocks());

it('shows models, the daily split, and restores access after increasing the monthly quota', async () => {
  let current = report;
  const fetch = vi.spyOn(globalThis, 'fetch').mockImplementation((url, request) => {
    if (url === path) return Promise.resolve(Response.json(current));
    expect(url).toBe(path + '?version=0');
    expect(request?.method).toBe('PUT');
    expect(new Headers(request?.headers).get('Idempotency-Key')).toBeTruthy();
    if (typeof request?.body !== 'string') throw new Error('Expected JSON request body');
    const policy = JSON.parse(request.body) as AiPolicy;
    expect(policy).toEqual({ ...report.policy, monthly_tokens: 200 });
    current = { ...report, policy, version: 1, monthly_exhausted: false, quota_percent: 50 };
    return Promise.resolve(new Response(null, { status: 204 }));
  });

  const user = await renderPage();
  expect(await screen.findByText('anthropic / configured-chat')).toBeVisible();
  expect(screen.getByText('openai / configured-embedding')).toBeVisible();
  expect(screen.getByText(messages.warningSent)).toBeVisible();
  expect(screen.getByText(/100% of 100 monthly tokens used/)).toBeVisible();
  expect(screen.getByText(/AI is unavailable until Jan 1, 2027/)).toBeVisible();
  const daily = screen.getByRole('table', { name: messages.dailyUsage });
  const day = within(daily).getByRole('row', { name: /Dec 2, 2026/ });
  expect(within(day).getByRole('cell', { name: '40' })).toBeVisible();
  expect(within(day).getByRole('cell', { name: '20' })).toBeVisible();

  const quota = screen.getByRole('spinbutton', { name: messages.monthlyQuota });
  await user.clear(quota);
  await user.type(quota, '200');
  await user.click(screen.getByRole('button', { name: 'Save' }));
  expect(await screen.findByText(/50% of 200 monthly tokens used/)).toBeVisible();
  expect(screen.queryByText(/AI is unavailable until/)).toBeNull();
  expect(fetch).toHaveBeenCalledTimes(3);
});

it('renders Russian controls and a Problem Details error while keeping a retry idempotent', async () => {
  const keys: (string | null)[] = [];
  let current = report;
  const detail = 'Сервис недоступен. Повторите попытку.';
  vi.spyOn(globalThis, 'fetch').mockImplementation((url, request) => {
    if (url === path) return Promise.resolve(Response.json(current));
    keys.push(new Headers(request?.headers).get('Idempotency-Key'));
    if (typeof request?.body !== 'string') throw new Error('Expected JSON request body');
    const policy = JSON.parse(request.body) as AiPolicy;
    expect(policy.enabled).toBe(false);
    if (keys.length === 1) {
      return Promise.resolve(
        Response.json(
          {
            type: 'urn:problem:campus:unavailable',
            status: 503,
            title: detail,
            code: 'unavailable',
          },
          { status: 503 },
        ),
      );
    }
    current = { ...report, policy, version: 1 };
    return Promise.resolve(new Response(null, { status: 204 }));
  });

  const user = await renderPage('ru');
  const labels = ru.app.aiSettings;
  expect(await screen.findByRole('heading', { name: labels.title })).toBeVisible();
  const enabled = await screen.findByRole('switch', { name: labels.enabled });
  expect(enabled).toBeChecked();
  await user.click(enabled);
  await user.click(screen.getByRole('button', { name: 'Сохранить' }));
  expect(await screen.findByText(detail)).toBeVisible();
  expect(enabled).not.toBeChecked();
  await user.click(screen.getByRole('button', { name: 'Сохранить' }));
  expect(await screen.findByText(labels.disabled)).toBeVisible();
  expect(keys[0]).toBeTruthy();
  expect(keys[1]).toBe(keys[0]);
});

it('denies a moderator visiting the settings route without requesting AI data', async () => {
  const fetch = vi.spyOn(globalThis, 'fetch');
  await renderPage('en', ['moderator']);
  expect(await screen.findByRole('alert')).toHaveTextContent(en.app.moderation.forbidden);
  expect(fetch).not.toHaveBeenCalled();
});
