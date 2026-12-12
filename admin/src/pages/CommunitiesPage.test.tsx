import { screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { type AuthProvider } from 'react-admin';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { CommunitiesPage } from './CommunitiesPage';
import { renderPanel } from '../test/renderPanel';

vi.mock('../providers', async () => {
  const { createHttpClient } = await import('../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => 'en' }) };
});

afterEach(() => vi.restoreAllMocks());

test('a moderator can force a transfer from a frozen club', async () => {
  await i18nProvider.changeLocale('en');
  const words = en.app.communities;
  const endpoint = '/api/v1/admin/community-pages';
  const send = vi.spyOn(globalThis, 'fetch').mockImplementation((url) => {
    if (url === endpoint) {
      return Promise.resolve(
        Response.json({
          items: [{ id: 'club', kind: 'club', name: 'Robotics', frozen: true }],
        }),
      );
    }
    if (url === `${endpoint}?inactive=true`) {
      return Promise.resolve(
        Response.json({
          items: [{ id: 'old-club', kind: 'club', name: 'Chess', inactive: true }],
        }),
      );
    }
    if (url === `${endpoint}/club/editors`) return Promise.resolve(Response.json({ items: [] }));
    if (url === `${endpoint}/club/transfer`)
      return Promise.resolve(new Response(null, { status: 204 }));
    throw new Error('Unexpected community API request');
  });
  const authProvider: AuthProvider = {
    login: vi.fn(),
    logout: vi.fn(),
    checkAuth: vi.fn(),
    checkError: vi.fn(),
    getPermissions: () => Promise.resolve(['moderator']),
  };
  renderPanel(<CommunitiesPage />, { authProvider, retry: false });
  const user = userEvent.setup();
  const inactiveOnly = screen.getByRole('checkbox', { name: words.inactiveOnly });
  await user.click(inactiveOnly);
  expect(await screen.findByRole('button', { name: 'Chess' })).toBeInTheDocument();
  expect(screen.getByText(`· ${words.inactive}`)).toBeInTheDocument();
  await user.click(inactiveOnly);
  await user.click(await screen.findByRole('button', { name: 'Robotics' }));
  expect(screen.queryByRole('button', { name: words.create })).not.toBeInTheDocument();
  await user.type(screen.getByLabelText(words.recipient), 'student-id');
  await user.click(screen.getByRole('button', { name: words.transfer }));
  const request = send.mock.calls.find(([url]) => url === `${endpoint}/club/transfer`)?.[1];
  expect(request?.method).toBe('PUT');
  expect(request?.body).toBe('{"user_id":"student-id"}');
  expect(new Headers(request?.headers).has('Idempotency-Key')).toBe(true);
});

test('creating an area page clears stale area selection when kind or city changes', async () => {
  await i18nProvider.changeLocale('en');
  const words = en.app.communities;
  const universe = '/api/v1/university';
  const pages = '/api/v1/admin/community-pages';
  const request = vi.spyOn(globalThis, 'fetch').mockImplementation((url, init) => {
    if (url === pages) return Promise.resolve(Response.json({ items: [] }));
    if (url === `${pages}/areas`) {
      expect(init?.method).toBe('POST');
      expect(init?.body).toBe(
        '{"kind":"faculty","area_id":"perm-faculty","name":"Campus news","description":""}',
      );
      return Promise.resolve(Response.json({ id: 'created-area-page' }, { status: 201 }));
    }
    const items =
      url === `${universe}/cities`
        ? [
            { id: 'moscow', name: 'Moscow' },
            { id: 'perm', name: 'Perm' },
          ]
        : url === `${universe}/dormitories?city_id=moscow`
          ? [{ id: 'moscow-dorm', name: 'Moscow hall' }]
          : url === `${universe}/faculties?city_id=moscow`
            ? [{ id: 'moscow-faculty', name: 'Moscow faculty' }]
            : url === `${universe}/faculties?city_id=perm`
              ? [{ id: 'perm-faculty', name: 'Perm faculty' }]
              : undefined;
    if (items) return Promise.resolve(Response.json({ items }));
    throw new Error('Unexpected area page API request');
  });
  const authProvider: AuthProvider = {
    login: vi.fn(),
    logout: vi.fn(),
    checkAuth: vi.fn(),
    checkError: vi.fn(),
    getPermissions: () => Promise.resolve(['administrator']),
  };
  renderPanel(<CommunitiesPage />, { authProvider, retry: false });
  const user = userEvent.setup();
  const choose = async (label: string, option: string) => {
    await user.click(await screen.findByRole('combobox', { name: label }));
    await user.click(await screen.findByRole('option', { name: option }));
  };
  const create = await screen.findByRole('button', { name: words.create });
  expect(screen.getByRole('combobox', { name: words.area })).toHaveAttribute(
    'aria-disabled',
    'true',
  );
  await user.type(screen.getByRole('textbox', { name: /^Name/ }), '  Campus news  ');
  await choose(words.city, 'Moscow');
  await choose(words.area, 'Moscow hall');
  expect(create).toBeEnabled();

  await choose(words.kind, words.faculty);
  expect(create).toBeDisabled();
  await choose(words.area, 'Moscow faculty');
  expect(create).toBeEnabled();

  await choose(words.city, 'Perm');
  expect(create).toBeDisabled();
  await choose(words.area, 'Perm faculty');
  await user.click(create);
  expect(request.mock.calls.filter(([url]) => url === `${pages}/areas`)).toHaveLength(1);
  await waitFor(() => expect(screen.getByRole('textbox', { name: /^Name/ })).toHaveValue(''));
});
