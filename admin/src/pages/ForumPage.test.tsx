import { QueryClient } from '@tanstack/react-query';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext, type AuthProvider } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { ForumPage } from './ForumPage';

vi.mock('../providers', async () => {
  const { createHttpClient } = await import('../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => 'en' }) };
});

test('moderators can close topics using an idempotent request', async () => {
  await i18nProvider.changeLocale('en');
  const words = en.app.forum;
  const root = '/api/v1/admin/forum';
  const send = vi.spyOn(globalThis, 'fetch').mockImplementation((url) => {
    if (url === `${root}/sections`) {
      return Promise.resolve(
        Response.json({
          items: [{ id: 'section', name: 'Study', name_ru: 'Учёба', archived: false }],
        }),
      );
    }
    if (url === `${root}/sections/section/topics?offset=0`) {
      return Promise.resolve(
        Response.json({
          items: [
            {
              id: 'topic',
              title: 'Library hours',
              body: 'When does it open?',
              closed: false,
              solved: false,
            },
          ],
        }),
      );
    }
    if (url === `${root}/topics/topic/flags`) return Promise.resolve(Response.json({}));
    throw new Error('Unexpected forum API request');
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
        <ForumPage />
      </AdminContext>
    </MemoryRouter>,
  );
  const user = userEvent.setup();
  await user.click(await screen.findByRole('combobox', { name: words.section }));
  await user.click(await screen.findByRole('option', { name: 'Study' }));
  expect(screen.queryByText(words.createSection)).not.toBeInTheDocument();
  await user.click(await screen.findByRole('button', { name: words.close }));
  const request = send.mock.calls.find(([url]) => url === `${root}/topics/topic/flags`)?.[1];
  expect(request?.method).toBe('PATCH');
  expect(request?.body).toBe('{"closed":true}');
  expect(new Headers(request?.headers).has('Idempotency-Key')).toBe(true);
});
