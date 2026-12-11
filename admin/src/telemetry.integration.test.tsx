import { captureException, close, flush, withScope } from '@sentry/react';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { App } from './App';
import type { Case } from './api/moderationQueue';
import { i18nProvider } from './i18n';
import { en } from './i18n/en';
import { AppErrorBoundary } from './layout/AppErrorBoundary';
import { CaseDecisionForm } from './pages/moderation/CaseDecisionForm';
import { panelAuth } from './providers';
import { initializeTelemetry, reportReactError } from './telemetry';

vi.mock('@mui/x-charts/LineChart', () => ({ LineChart: () => null }));

const fetchMock = vi.fn<typeof fetch>();
const settings = {
  dsn: 'https://public@errors.example.org/1',
  release: 'campus-admin@1.2.3',
  environment: 'test',
};
const item: Case = {
  kind: 'complaint',
  data: {
    id: 'case-1',
    target_type: 'message',
    target_id: 'message-1',
    author_id: 'participant',
    status: 'open',
    weight: '1',
    priority: false,
    prioritized_at: null,
    hidden_at: null,
    hidden_by_id: null,
    hide_source: null,
    opened_at: '2026-12-01T12:00:00Z',
    decided_at: null,
    decided_by_id: null,
    decision_reason: null,
    version: 1,
    overdue: false,
    complaints: [],
  },
};

const requestUrl = (input: RequestInfo | URL) => {
  if (typeof input === 'string') return input;
  return input instanceof URL ? input.href : input.url;
};

function backend(status = 200) {
  let passed = false;
  fetchMock.mockImplementation((input) => {
    const url = requestUrl(input);
    if (url.startsWith('https://errors.example.org/')) {
      return Promise.reject(new TypeError('Ingest is offline'));
    }
    const path = new URL(url, window.location.origin).pathname;
    switch (path) {
      case '/api/v1/auth/sign-in-codes':
        return Promise.resolve(new Response(null, { status: 202 }));
      case '/api/v1/auth/panel/sign-in':
        return Promise.resolve(
          Response.json({
            access_token: 'private-token',
            user: {
              id: 'staff',
              first_name: 'A',
              last_name: 'Staff',
              roles: [{ role: 'moderator' }],
            },
          }),
        );
      case '/api/v1/me':
        return Promise.resolve(
          Response.json({
            id: 'staff',
            first_name: 'A',
            last_name: 'Staff',
            roles: [{ role: 'moderator' }],
          }),
        );
      case '/api/v1/auth/second-factor':
        return Promise.resolve(Response.json({ enrolled: true, passed, recovery_codes_left: 2 }));
      case '/api/v1/auth/second-factor/verify':
        passed = true;
        return Promise.resolve(new Response(null, { status: 204 }));
      case '/api/v1/auth/panel/sign-out':
        return Promise.resolve(new Response(null, { status: 204 }));
      case '/api/v1/admin/complaint-cases':
      case '/api/v1/admin/disputes':
      case '/api/v1/admin/appeals':
        return Promise.resolve(Response.json({ items: [], next_page: null }));
      case '/api/v1/admin/complaint-cases/case-1/decision':
        return Promise.resolve(
          status === 200
            ? Response.json({})
            : Response.json(
                {
                  type: 'about:blank',
                  title: 'Decision failed',
                  detail: 'The server rejected the decision.',
                  status,
                  code: status === 409 ? 'complaint_case_version_conflict' : 'forbidden',
                },
                { status },
              ),
        );
      default:
        throw new Error(`Unexpected API path: ${path}`);
    }
  });
}

beforeEach(async () => {
  await i18nProvider.changeLocale('en');
  window.history.replaceState(null, '', '/');
  fetchMock.mockReset();
  vi.stubGlobal('fetch', fetchMock);
});

afterEach(async () => {
  await panelAuth.cancelSignIn();
  await close(1000);
  vi.unstubAllGlobals();
});

it.each([false, true])(
  'allows email and second-factor login with reporting enabled=%s',
  async (enabled) => {
    backend();
    expect(initializeTelemetry({ ...settings, dsn: enabled ? settings.dsn : '' })).toBe(enabled);
    captureException(new Error('Private conversation for staff@example.edu'));
    await flush(1000);
    const user = userEvent.setup();
    render(<App />);
    await user.type(
      await screen.findByRole('textbox', { name: en.app.login.email }),
      'staff@example.edu',
    );
    await user.click(screen.getByRole('button', { name: en.app.login.action.email }));
    await user.type(await screen.findByRole('textbox', { name: en.app.login.emailCode }), '123456');
    await user.click(screen.getByRole('button', { name: en.app.login.action.emailCode }));
    await user.type(await screen.findByRole('textbox', { name: en.app.login.totpCode }), '234567');
    await user.click(screen.getByRole('button', { name: en.app.login.action.verify }));
    expect(await screen.findByText(en.app.queue.empty)).toBeInTheDocument();
    expect(
      fetchMock.mock.calls.some(([url]) => requestUrl(url).includes('errors.example.org')),
    ).toBe(enabled);
  },
);

it('sends a scrubbed event with its release even when the render error contains private text', async () => {
  backend();
  expect(initializeTelemetry(settings)).toBe(true);
  const broken = new TypeError('Private case text for staff@example.edu');
  broken.stack = `TypeError: Private case text\n    at Panel (${window.location.origin}/assets/index-12345678.js?token=private:12:7)`;
  function BrokenPage(): never {
    throw broken;
  }
  withScope((scope) => {
    scope.setUser({ email: 'staff@example.edu' });
    scope.setExtra('text', 'Private message');
    scope.addAttachment({ filename: 'private.txt', data: 'Private evidence' });
    captureException(new Error('Private attachment error'));
  });
  render(
    <AppErrorBoundary>
      <BrokenPage />
    </AppErrorBoundary>,
    { onCaughtError: reportReactError },
  );
  expect(screen.getByRole('alert')).toHaveTextContent(en.app.error.description);
  await flush(1000);
  const requests = fetchMock.mock.calls.filter(([url]) =>
    requestUrl(url).includes('errors.example.org'),
  );
  expect(requests.length).toBeGreaterThan(0);
  for (const [, request] of requests) {
    expect(request).toMatchObject({ credentials: 'omit', referrerPolicy: 'no-referrer' });
    if (typeof request?.body !== 'string') throw new Error('Expected a JSON envelope');
    const body = request.body;
    expect(body).toContain(settings.release);
    expect(body).toContain(settings.environment);
    expect(body).toContain('[Filtered]');
    expect(body).not.toMatch(/Private|private|staff@example.edu|attachment|cookie|Bearer/);
  }
});

it.each([200, 403, 500, 409])(
  'preserves decision handling for HTTP %s while ingest is offline',
  async (status) => {
    backend(status);
    initializeTelemetry(settings);
    captureException(new Error('Ingest failure must not affect decisions'));
    await flush(1000);
    await panelAuth.signIn('staff@example.edu', '123456');
    await panelAuth.verifyCode('234567');
    await panelAuth.authProvider.login();
    const saved = vi.fn<() => Promise<void>>().mockResolvedValue(undefined);
    const conflict = vi.fn<() => Promise<void>>().mockResolvedValue(undefined);
    render(
      <AdminContext i18nProvider={i18nProvider}>
        <CaseDecisionForm item={item} disabled={false} onSaved={saved} onConflict={conflict} />
      </AdminContext>,
    );
    const user = userEvent.setup();
    await user.click(screen.getByRole('combobox', { name: en.app.queue.decision }));
    await user.click(screen.getByRole('option', { name: en.app.queue.actions.uphold }));
    await user.type(
      screen.getByRole('textbox', { name: en.app.queue.justification }),
      'Private evidence',
    );
    await user.click(screen.getByRole('button', { name: en.app.queue.submit }));
    if (status === 200) {
      await vi.waitFor(() => {
        expect(saved).toHaveBeenCalledOnce();
      });
      expect(screen.queryByRole('alert')).not.toBeInTheDocument();
    } else {
      expect(await screen.findByRole('alert')).toHaveTextContent(
        'The server rejected the decision.',
      );
      expect(saved).not.toHaveBeenCalled();
      expect(conflict).toHaveBeenCalledTimes(status === 409 ? 1 : 0);
    }
    const request = fetchMock.mock.calls.find(([url]) =>
      requestUrl(url).endsWith('/case-1/decision'),
    )?.[1];
    expect(new Headers(request?.headers).get('Authorization')).toBe('Bearer private-token');
    expect(new Headers(request?.headers).get('Idempotency-Key')).toMatch(/^[0-9a-f-]{36}$/);
  },
);
