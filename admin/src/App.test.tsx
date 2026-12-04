import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { App } from './App';
import type { AuditRecord } from './api/audit';
import type { DashboardStatistics } from './api/dashboard';
import { en } from './i18n/en';
import { ru } from './i18n/ru';
import { panelAuth } from './providers';

vi.mock('@mui/x-charts/LineChart', () => ({ LineChart: () => null }));
vi.mock('qrcode', () => ({ toCanvas: vi.fn().mockResolvedValue(undefined) }));

const fetchMock = vi.fn<typeof fetch>();
const login = en.app.login;
const audit = en.app.audit;
const userOutput = { id: '1', first_name: 'A', last_name: 'Staff', roles: [{ role: 'moderator' }] };
const userId = '01900000-0000-7000-8000-000000000002';
const firstRecord: AuditRecord = {
  id: '01900000-0000-7000-8000-000000000004',
  actor_id: userId,
  occurred_at: '2026-12-03T12:30:00Z',
  action: 'moderation.conversation.view',
  object_type: 'dispute',
  object_id: '01900000-0000-7000-8000-000000000003',
  own_case: true,
  participant_ids: [userId],
  request_id: null,
  reason: 'Private copied conversation',
  before: null,
  after: { status: 'resolved', text: 'Private message text' },
  details: { message_count: 5, access_token: 'top-secret-token' },
};
const auditPath = '/api/v1/admin/audit';
const dashboardPath = '/api/v1/admin/dashboard';
const day = '2026-12-03';
const report: DashboardStatistics = {
  start: day,
  end: day,
  today: day,
  max_days: 366,
  area_timezone: 'Europe/Moscow',
  university_timezone: 'Europe/Moscow',
  activity: [{ day, dau: 4, wau: 11, mau: 23, registrations: 2 }],
  scenarios: [{ day, kind: 'help', published: 5, completed: 3 }],
  categories: [{ id: userId, name_ru: 'Помощь', name_en: 'Help', published: 5 }],
  trust: [
    {
      day,
      completed_with_meeting: 2,
      qr: 1,
      offline_qr: 1,
      no_shows: 1,
      cancelled_after_acceptance: 3,
      late_cancellations: 1,
      own_case_decisions: 1,
      qr_share: 0.5,
    },
  ],
  reviews: [
    {
      kind: 'auto_hidden',
      target_hours: 24,
      resolved: 1,
      median_hours: 12,
      p90_hours: 12,
      resolved_late: 0,
      open_overdue: 0,
    },
  ],
  review_days: [
    { day, kind: 'auto_hidden', resolved: 1, median_hours: 12, p90_hours: 12, resolved_late: 0 },
  ],
  ai: [
    {
      day,
      requests: 7,
      input_tokens: 3200,
      output_tokens: 1700,
      unallocated_tokens: 0,
      estimated_cost_usd: 0.002,
      proposed: 4,
      confirmed: 2,
      rejected: 1,
      expired: 0,
      confirmed_share: 0.5,
      rejected_share: 0.25,
      expired_share: 0,
    },
  ],
};

const response = (status: number, code: string, detail: string, retryAfter?: string) =>
  Response.json(
    { type: `urn:problem:campus:${code}`, title: detail, status, detail, code },
    { status, headers: retryAfter ? { 'Retry-After': retryAfter } : {} },
  );

const backend = ({
  enrolled = true,
  forbidden = false,
  role = 'moderator',
  getAudit = () => Response.json({ items: [], next_page: null }),
  getDashboard = () => Response.json(report),
  exportDashboard = () => new Response(null, { status: 404 }),
  verification = () => new Response(null, { status: 204 }),
  confirmation = () => Response.json({ codes: ['abcde-fghjk', 'vwxyz-fghjk'] }),
}: {
  enrolled?: boolean;
  forbidden?: boolean;
  role?: string;
  getAudit?: (params: URLSearchParams) => Response;
  getDashboard?: (params: URLSearchParams) => Response;
  exportDashboard?: (target: URL) => Response;
  verification?: () => Response;
  confirmation?: () => Response;
} = {}) => {
  let passed = false;
  const account = { ...userOutput, roles: [{ role }] };
  const tokens = { access_token: 'access', user: account };
  const handle = (url: string, options?: RequestInit) => {
    const headers = new Headers(options?.headers);
    if (headers.get('X-Client-Platform') !== 'admin') throw new Error('Expected panel platform');
    const target = new URL(url, window.location.href);
    if (target.pathname === auditPath) {
      expect(headers.get('Authorization')).toBe('Bearer access');
      expect(headers.get('Idempotency-Key')).toBeNull();
      expect(headers.get('Accept-Language')).toMatch(/^(en|ru)$/);
      return getAudit(target.searchParams);
    }
    if (target.pathname.startsWith(`${dashboardPath}/export/`)) {
      expect(headers.get('Authorization')).toBe('Bearer access');
      expect(headers.get('Accept')).toContain('text/csv');
      expect(headers.get('Accept-Language')).toBe('en');
      return exportDashboard(target);
    }
    switch (target.pathname) {
      case dashboardPath:
        expect(headers.get('Authorization')).toBe('Bearer access');
        return getDashboard(target.searchParams);
      case '/api/v1/admin/reference-data/dormitories':
        return Response.json({
          items: [{ id: userId, kind: 'dormitories', name_ru: 'Дубки', name_en: 'Dubki' }],
        });
      case '/api/v1/admin/reference-data/faculties':
        return Response.json({ items: [] });
      case '/api/v1/auth/sign-in-codes':
        return new Response(null, { status: 202 });
      case '/api/v1/auth/panel/sign-in':
      case '/api/v1/auth/panel/refresh':
        expect(options?.credentials).toBe('include');
        return Response.json(tokens);
      case '/api/v1/auth/second-factor':
        return forbidden
          ? response(403, 'forbidden', 'Forbidden')
          : Response.json({ enrolled: enrolled || passed, passed, recovery_codes_left: 2 });
      case '/api/v1/auth/second-factor/verify': {
        const result = verification();
        passed = result.ok;
        return result;
      }
      case '/api/v1/auth/second-factor/enrollment':
        return Response.json(
          { secret: 'SETUPKEY', otpauth_uri: 'otpauth://totp/Campus' },
          { status: 201 },
        );
      case '/api/v1/auth/second-factor/enrollment/confirm': {
        const result = confirmation();
        passed = result.ok;
        return result;
      }
      case '/api/v1/me':
        return Response.json(account);
      case '/api/v1/auth/panel/sign-out':
        expect(options?.credentials).toBe('include');
        return new Response(null, { status: 204 });
      case '/api/v1/admin/complaint-cases':
      case '/api/v1/admin/disputes':
      case '/api/v1/admin/appeals':
        expect(headers.get('Authorization')).toBe('Bearer access');
        expect(options?.credentials).toBe('omit');
        return Response.json({ items: [], next_page: null });
      default:
        throw new Error(`Unexpected request to ${url}`);
    }
  };
  fetchMock.mockImplementation((input, options) =>
    Promise.resolve(handle(typeof input === 'string' ? input : '', options)),
  );
};

const click = async (user: ReturnType<typeof userEvent.setup>, name: string) =>
  user.click(await screen.findByRole('button', { name }));

const enterEmailCode = async (user: ReturnType<typeof userEvent.setup>) => {
  await user.type(await screen.findByRole('textbox', { name: login.email }), 'staff@example.edu');
  await click(user, login.action.email);
  await user.type(await screen.findByRole('textbox', { name: login.emailCode }), '123456');
  await click(user, login.action.emailCode);
};

async function openAudit() {
  await panelAuth.signIn('staff@example.edu', '123456');
  await panelAuth.verifyCode('234567');
  await panelAuth.authProvider.login();
  window.history.replaceState(null, '', '/#/audit');
  render(<App />);
}

describe('App', () => {
  beforeEach(() => {
    window.history.replaceState(null, '', '/');
    fetchMock.mockReset();
    vi.stubGlobal('fetch', fetchMock);
  });

  afterEach(async () => {
    await panelAuth.cancelSignIn();
    vi.unstubAllGlobals();
  });

  it('protects a direct URL even with the old marker and localizes the login', async () => {
    localStorage.setItem('campus-admin.stub-session', '1');
    window.history.replaceState(null, '', '/#/audit');
    const user = userEvent.setup();
    render(<App />);

    expect(await screen.findByRole('heading', { name: login.title })).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: audit.title })).not.toBeInTheDocument();
    expect(fetchMock).not.toHaveBeenCalled();
    await click(user, 'English');
    await user.click(await screen.findByRole('menuitem', { name: 'Русский' }));
    expect(await screen.findByRole('heading', { name: ru.app.login.title })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: ru.app.login.action.email })).toBeInTheDocument();
    await click(user, 'Русский');
    await user.click(await screen.findByRole('menuitem', { name: 'English' }));
  });

  it.each([
    '/documents/original',
    '/complaint-reasons/new',
    '/reference-data/cities/new',
    '/announcements/new',
    '/users',
    '/users/known-id',
  ])('denies moderator navigation to %s before requesting admin data', async (path) => {
    backend();
    window.history.replaceState(null, '', `/#${path}`);
    const user = userEvent.setup();
    render(<App />);
    await enterEmailCode(user);
    await user.type(await screen.findByRole('textbox', { name: login.totpCode }), '234567');
    await click(user, login.action.verify);

    expect(await screen.findByText(en.app.moderation.forbidden)).toBeInTheDocument();
    expect(
      screen.queryByRole('menuitem', { name: en.app.documents.title }),
    ).not.toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: en.app.reasons.title })).not.toBeInTheDocument();
    expect(screen.queryByRole('menuitem', { name: en.app.users.title })).not.toBeInTheDocument();
    expect(
      screen.queryByRole('menuitem', { name: en.app.referenceData.title }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole('heading', { name: en.app.referenceData.title }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole('menuitem', { name: en.app.announcements.title }),
    ).not.toBeInTheDocument();
    expect(
      fetchMock.mock.calls.every(([url]) => typeof url === 'string' && !url.includes('/admin/')),
    ).toBe(true);
  });

  it('shows the server denial after a correct email code for a non-staff account', async () => {
    backend({ forbidden: true });
    const user = userEvent.setup();
    render(<App />);
    await enterEmailCode(user);
    expect(await screen.findByText(login.forbidden)).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: en.app.dashboard.title })).not.toBeInTheDocument();
  });

  it('stays on the second factor after a wrong TOTP or used recovery code and opens on success', async () => {
    let tries = 0;
    backend({
      verification: () =>
        ++tries <= 2
          ? response(
              400,
              'second_factor_code_invalid',
              'The code is wrong or has already been used.',
            )
          : new Response(null, { status: 204 }),
    });
    const user = userEvent.setup();
    render(<App />);
    await enterEmailCode(user);
    await user.type(await screen.findByRole('textbox', { name: login.totpCode }), '234567');
    await click(user, login.action.verify);
    expect(await screen.findByRole('alert')).toHaveTextContent(
      'The code is wrong or has already been used.',
    );
    await click(user, login.useRecovery);
    const recovery = await screen.findByRole('textbox', { name: login.recoveryCode });
    await user.type(recovery, 'abcde-fghjk');
    await click(user, login.action.verify);
    expect(await screen.findByRole('alert')).toHaveTextContent(
      'The code is wrong or has already been used.',
    );
    expect(screen.queryByRole('heading', { name: en.app.dashboard.title })).not.toBeInTheDocument();

    await user.clear(recovery);
    await user.type(recovery, 'vwxyz-fghjk');
    await click(user, login.action.verify);
    await screen.findByRole('menuitem', { name: en.app.queue.title });
    expect(window.location.hash).toBe('#/moderation-queue');
    expect(
      await screen.findByRole('heading', { name: en.app.queue.title, level: 1 }),
    ).toBeInTheDocument();
  });

  it('shows enrollment conflicts and saves the issued recovery codes before opening the panel', async () => {
    let tries = 0;
    backend({
      enrolled: false,
      confirmation: () =>
        ++tries === 1
          ? response(
              409,
              'idempotency_conflict',
              'The operation conflicts with an existing request.',
            )
          : Response.json({ codes: ['abcde-fghjk', 'vwxyz-fghjk'] }),
    });
    const user = userEvent.setup();
    render(<App />);
    await enterEmailCode(user);
    await click(user, login.action.setup);
    expect(await screen.findByRole('img', { name: login.qr })).toBeInTheDocument();
    expect(screen.getByText('SETUPKEY')).toBeInTheDocument();
    await user.type(screen.getByRole('textbox', { name: login.totpCode }), '234567');
    await click(user, login.action.confirm);
    expect(await screen.findByRole('alert')).toHaveTextContent(
      'The operation conflicts with an existing request.',
    );
    await click(user, login.action.confirm);
    expect(await screen.findByText('abcde-fghjk')).toBeInTheDocument();
    expect(screen.queryByText('SETUPKEY')).not.toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: en.app.dashboard.title })).not.toBeInTheDocument();
    await click(user, login.action.recovery);
    expect(
      await screen.findByRole('heading', { name: en.app.queue.title, level: 1 }),
    ).toBeInTheDocument();
  });

  it('shows all statistics to an administrator and submits the date and area filters', async () => {
    const getDashboard = vi.fn((params: URLSearchParams) =>
      params.get('dormitory_id')
        ? response(
            422,
            'dashboard_period_invalid',
            'The dashboard dates are outside the allowed period.',
          )
        : Response.json(report),
    );
    backend({ role: 'administrator', getDashboard });
    await panelAuth.signIn('staff@example.edu', '123456');
    await panelAuth.verifyCode('234567');
    await panelAuth.authProvider.login();
    render(<App />);
    const user = userEvent.setup();
    const labels = en.app.dashboard;
    expect(
      await screen.findByRole('heading', { name: labels.title, level: 1 }),
    ).toBeInTheDocument();
    expect(await screen.findByRole('heading', { name: labels.ai })).toBeInTheDocument();
    expect(screen.getByRole('table', { name: labels.categories })).toHaveTextContent('Help');
    expect(screen.getByRole('table', { name: labels.sla })).toHaveTextContent(
      'Automatically hidden content',
    );
    expect(screen.getByText('3,200')).toBeInTheDocument();

    fireEvent.change(screen.getByLabelText(labels.start), { target: { value: '2026-12-01' } });
    await user.click(screen.getByRole('combobox', { name: labels.area }));
    await user.click(screen.getByRole('option', { name: /Dubki/ }));
    await click(user, labels.apply);
    expect(await screen.findByRole('alert')).toHaveTextContent('outside the allowed period');
    expect(Object.fromEntries(getDashboard.mock.lastCall?.[0] ?? [])).toEqual({
      start: '2026-12-01',
      dormitory_id: userId,
    });

    await click(user, labels.reset);
    expect(await screen.findByRole('heading', { name: labels.activity })).toBeInTheDocument();
  });

  it('downloads the selected dashboard table with the applied filters', async () => {
    const filename = `campus-ai-${day}-${day}.csv`;
    const exportDashboard = vi
      .fn<(target: URL) => Response>()
      .mockImplementationOnce(() =>
        response(422, 'dashboard_area_invalid', 'Select an existing area.'),
      )
      .mockImplementationOnce(
        () =>
          new Response('\uFEFFDate,AI requests\r\n2026-12-03,7\r\n', {
            headers: {
              'Content-Type': 'text/csv',
              'Content-Disposition': `attachment; filename="${filename}"`,
            },
          }),
      );
    backend({ role: 'administrator', exportDashboard });
    await panelAuth.signIn('staff@example.edu', '123456');
    await panelAuth.verifyCode('234567');
    await panelAuth.authProvider.login();
    const createObjectURL = vi.fn(() => 'blob:dashboard');
    const revokeObjectURL = vi.fn();
    vi.stubGlobal(
      'URL',
      class extends URL {
        static override createObjectURL = createObjectURL;
        static override revokeObjectURL = revokeObjectURL;
      },
    );
    const download = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(function (
      this: HTMLAnchorElement,
    ) {
      expect(this.href).toBe('blob:dashboard');
      expect(this.download).toBe(filename);
    });
    try {
      render(<App />);
      const user = userEvent.setup();
      const labels = en.app.dashboard;
      await screen.findByRole('heading', { name: labels.ai });
      await user.click(screen.getByRole('combobox', { name: labels.area }));
      await user.click(screen.getByRole('option', { name: /Dubki/ }));
      await click(user, labels.apply);
      fireEvent.change(screen.getByLabelText(labels.start), { target: { value: '2026-12-01' } });
      const selectAi = async () => {
        await click(user, labels.exportCsv);
        await user.click(await screen.findByRole('menuitem', { name: labels.ai }));
      };
      await selectAi();
      expect(await screen.findByRole('alert')).toHaveTextContent('Select an existing area.');
      expect(download).not.toHaveBeenCalled();
      await selectAi();
      await waitFor(() => {
        expect(download).toHaveBeenCalledOnce();
        expect(revokeObjectURL).toHaveBeenCalledWith('blob:dashboard');
      });
      const [request] = exportDashboard.mock.lastCall ?? [];
      expect(request?.pathname).toBe(`${dashboardPath}/export/ai`);
      expect(Object.fromEntries(request?.searchParams ?? [])).toEqual({
        start: day,
        end: day,
        dormitory_id: userId,
      });
      expect(createObjectURL).toHaveBeenCalledWith(expect.objectContaining({ type: 'text/csv' }));
    } finally {
      download.mockRestore();
      vi.unstubAllGlobals();
    }
  });

  it('shows the second-factor lock deadline with its timezone', async () => {
    backend({
      verification: () => response(429, 'second_factor_locked', 'Code input is locked.', '900'),
    });
    const user = userEvent.setup();
    render(<App />);
    await enterEmailCode(user);
    await user.type(await screen.findByRole('textbox', { name: login.totpCode }), '234567');
    await click(user, login.action.verify);
    expect(await screen.findByRole('alert')).toHaveTextContent(/Try again at .+ UTC\./);
  });

  it('opens the moderation queue after panel cookie sign-in and second factor', async () => {
    backend();
    window.history.replaceState(null, '', '/#/moderation-queue');
    const user = userEvent.setup();
    render(<App />);
    await enterEmailCode(user);
    await user.type(await screen.findByRole('textbox', { name: login.totpCode }), '234567');
    expect(
      fetchMock.mock.calls.every(([url]) => typeof url === 'string' && !url.includes('/admin/')),
    ).toBe(true);
    await click(user, login.action.verify);

    expect(await screen.findByText(en.app.queue.empty)).toBeInTheDocument();
  });

  it('denies a moderator on the audit URL and hides the menu entry', async () => {
    const getAudit = vi.fn(() => Response.json({ items: [], next_page: null }));
    backend({ getAudit });
    await openAudit();

    expect(await screen.findByRole('alert')).toHaveTextContent(audit.forbidden);
    expect(screen.queryByRole('menuitem', { name: audit.title })).not.toBeInTheDocument();
    expect(getAudit).not.toHaveBeenCalled();
  });

  it('filters audit rows in UTC, uses server cursors and shows only structured details', async () => {
    const cursor = 'opaque+/=';
    const secondRecord = {
      ...firstRecord,
      id: '01900000-0000-7000-8000-000000000001',
    };
    const getAudit = vi.fn((params: URLSearchParams) => {
      if (params.get('cursor') === cursor) {
        return Response.json({ items: [secondRecord], next_page: null });
      }
      return Response.json({ items: [firstRecord], next_page: cursor });
    });
    backend({ role: 'administrator', getAudit });
    await openAudit();
    const user = userEvent.setup();

    expect(await screen.findByRole('menuitem', { name: audit.title })).toBeInTheDocument();
    const form = within(await screen.findByRole('form', { name: audit.filters }));
    fireEvent.change(form.getByLabelText(audit.field.actor_id), { target: { value: userId } });
    fireEvent.change(form.getByLabelText(audit.field.object_type), {
      target: { value: 'dispute' },
    });
    fireEvent.change(form.getByLabelText(audit.field.object_id), {
      target: { value: firstRecord.object_id },
    });
    fireEvent.change(form.getByLabelText(audit.field.action), {
      target: { value: firstRecord.action },
    });
    fireEvent.change(form.getByLabelText(audit.occurred_from), {
      target: { value: '2026-12-03T12:00' },
    });
    fireEvent.change(form.getByLabelText(audit.occurred_to), {
      target: { value: '2026-12-03T13:00' },
    });
    await user.click(form.getByRole('checkbox', { name: audit.ownOnly }));
    await user.click(form.getByRole('button', { name: audit.apply }));

    expect(await screen.findByText(firstRecord.action)).toBeInTheDocument();
    expect(Object.fromEntries(getAudit.mock.lastCall?.[0] ?? [])).toEqual({
      order_by: '-occurred_at',
      actor_id: userId,
      object_id: firstRecord.object_id,
      object_type: 'dispute',
      action: firstRecord.action,
      own_case: 'true',
      occurred_from: '2026-12-03T12:00:00.000Z',
      occurred_to: '2026-12-03T13:00:00.000Z',
    });
    expect(screen.getByRole('columnheader', { name: audit.field.occurred_at })).toBeInTheDocument();
    expect(screen.getByText(audit.yes)).toBeInTheDocument();

    await click(user, audit.open);
    const dialog = within(await screen.findByRole('dialog', { name: audit.record }));
    expect(dialog.getByText(firstRecord.id)).toBeInTheDocument();
    expect(dialog.getByText('resolved')).toBeInTheDocument();
    expect(dialog.getByText(audit.field.message_count)).toBeInTheDocument();
    expect(dialog.queryByText(/private|top-secret-token/i)).not.toBeInTheDocument();
    expect(dialog.queryByRole('button', { name: /edit|delete/i })).not.toBeInTheDocument();
    await user.keyboard('{Escape}');

    await click(user, audit.next);
    await click(user, audit.open);
    const nextDialog = within(await screen.findByRole('dialog', { name: audit.record }));
    expect(nextDialog.getByText(secondRecord.id)).toBeInTheDocument();
    expect(nextDialog.queryByText(firstRecord.id)).not.toBeInTheDocument();
    await user.keyboard('{Escape}');
    expect(getAudit.mock.lastCall?.[0].get('cursor')).toBe(cursor);
    expect(getAudit.mock.lastCall?.[0].get('own_case')).toBe('true');
    expect(screen.getByRole('button', { name: audit.next })).toBeDisabled();
    await click(user, audit.previous);
    expect(await screen.findByText(firstRecord.action)).toBeInTheDocument();
    expect(getAudit.mock.lastCall?.[0].has('cursor')).toBe(false);

    await user.click(form.getByRole('button', { name: audit.clear }));
    expect(form.getByRole('checkbox', { name: audit.ownOnly })).not.toBeChecked();
    expect(form.getByLabelText(audit.field.actor_id)).toHaveValue('');
  });

  it.each([
    [403, audit.forbidden],
    [500, audit.loadError],
    [409, audit.conflict],
  ])('shows a localized audit error for API status %i', async (status, message) => {
    backend({
      role: 'administrator',
      getAudit: () => response(status, 'audit_error', 'Server problem'),
    });
    await openAudit();
    expect(await screen.findByRole('alert')).toHaveTextContent(message);
    expect(screen.queryByRole('table')).not.toBeInTheDocument();
  });
});
