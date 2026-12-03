import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { App } from './App';
import { en } from './i18n/en';
import { ru } from './i18n/ru';
import { panelAuth } from './providers';

vi.mock('qrcode', () => ({ toCanvas: vi.fn().mockResolvedValue(undefined) }));

const fetchMock = vi.fn<typeof fetch>();
const login = en.app.login;
const userOutput = { id: '1', first_name: 'A', last_name: 'Staff', roles: [{ role: 'moderator' }] };
const tokens = { access_token: 'access', refresh_token: 'refresh', user: userOutput };

const response = (status: number, code: string, detail: string, retryAfter?: string) =>
  Response.json(
    { type: `urn:problem:campus:${code}`, title: detail, status, detail, code },
    { status, headers: retryAfter ? { 'Retry-After': retryAfter } : {} },
  );

const backend = ({
  enrolled = true,
  forbidden = false,
  verification = () => new Response(null, { status: 204 }),
  confirmation = () => Response.json({ codes: ['abcde-fghjk', 'vwxyz-fghjk'] }),
} = {}) => {
  let passed = false;
  const handle = (url: string, options?: RequestInit) => {
    const headers = new Headers(options?.headers);
    if (headers.get('X-Client-Platform') !== 'admin') throw new Error('Expected panel platform');
    switch (url) {
      case '/api/v1/auth/sign-in-codes':
        return new Response(null, { status: 202 });
      case '/api/v1/auth/sign-in':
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
        return Response.json(userOutput);
      case '/api/v1/auth/sign-out':
        return new Response(null, { status: 204 });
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
    window.history.replaceState(null, '', '/#/api-status');
    const user = userEvent.setup();
    render(<App />);

    expect(await screen.findByRole('heading', { name: login.title })).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: en.app.apiStatus.title })).not.toBeInTheDocument();
    expect(fetchMock).not.toHaveBeenCalled();
    await click(user, 'English');
    await user.click(await screen.findByRole('menuitem', { name: 'Русский' }));
    expect(await screen.findByRole('heading', { name: ru.app.login.title })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: ru.app.login.action.email })).toBeInTheDocument();
    await click(user, 'Русский');
    await user.click(await screen.findByRole('menuitem', { name: 'English' }));
  });

  it.each(['/documents/original', '/complaint-reasons/new'])(
    'denies moderator navigation to %s before requesting admin data',
    async (path) => {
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
      expect(
        fetchMock.mock.calls.every(([url]) => typeof url === 'string' && !url.includes('/admin/')),
      ).toBe(true);
    },
  );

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
    expect(
      await screen.findByRole('heading', { name: en.app.dashboard.title }),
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
      await screen.findByRole('heading', { name: en.app.dashboard.title }),
    ).toBeInTheDocument();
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
});
