import { QueryClient } from '@tanstack/react-query';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext, type AuthProvider } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { CommunitiesPage } from './CommunitiesPage';

vi.mock('../providers', async () => {
  const { createHttpClient } = await import('../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => 'en' }) };
});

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
  render(
    <MemoryRouter>
      <AdminContext
        authProvider={authProvider}
        i18nProvider={i18nProvider}
        queryClient={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
      >
        <CommunitiesPage />
      </AdminContext>
    </MemoryRouter>,
  );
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
