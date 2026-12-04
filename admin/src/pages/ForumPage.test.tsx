import { QueryClient } from '@tanstack/react-query';
import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { type ReactNode } from 'react';
import { AdminContext, type AuthProvider } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { ForumPage } from './ForumPage';
import { ForumEvidence } from './moderation/ForumEvidence';

vi.mock('../providers', async () => {
  const { createHttpClient } = await import('../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => 'en' }) };
});

function renderForum(role: string, component: ReactNode = <ForumPage />) {
  const authProvider: AuthProvider = {
    login: vi.fn(),
    logout: vi.fn(),
    checkAuth: vi.fn(),
    checkError: vi.fn(),
    getPermissions: () => Promise.resolve([role]),
  };
  render(
    <MemoryRouter>
      <AdminContext
        authProvider={authProvider}
        i18nProvider={i18nProvider}
        queryClient={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
      >
        {component}
      </AdminContext>
    </MemoryRouter>,
  );
}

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
  renderForum('moderator');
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

test('administrators can create and archive a dormitory section', async () => {
  await i18nProvider.changeLocale('en');
  const words = en.app.forum;
  const root = '/api/v1/admin/forum';
  const section = {
    id: 'section',
    name: 'Dorm news',
    name_ru: 'Новости общежития',
    dormitory_id: 'dorm',
    archived: false,
  };
  let created = false;
  const send = vi.spyOn(globalThis, 'fetch').mockImplementation((url, options) => {
    if (url === '/api/v1/university/cities')
      return Promise.resolve(Response.json({ items: [{ id: 'city', name: 'Moscow' }] }));
    if (url === '/api/v1/university/dormitories?city_id=city')
      return Promise.resolve(Response.json({ items: [{ id: 'dorm', name: 'Dubki' }] }));
    if (url === `${root}/sections`) {
      if (options?.method === 'POST') {
        created = true;
        return Promise.resolve(Response.json(section, { status: 201 }));
      }
      return Promise.resolve(Response.json({ items: created ? [section] : [] }));
    }
    if (url === `${root}/sections/section` && options?.method === 'PUT') {
      section.archived = true;
      return Promise.resolve(Response.json(section));
    }
    throw new Error('Unexpected forum API request');
  });
  renderForum('administrator');
  const user = userEvent.setup();
  await user.type(await screen.findByRole('textbox', { name: words.nameEn }), section.name);
  await user.type(screen.getByRole('textbox', { name: words.nameRu }), section.name_ru);
  await user.click(screen.getByRole('combobox', { name: words.scope }));
  await user.click(await screen.findByRole('option', { name: words.dormitory }));
  expect(screen.getByRole('button', { name: 'Save' })).toBeDisabled();
  await user.click(screen.getByRole('combobox', { name: words.city }));
  await user.click(await screen.findByRole('option', { name: 'Moscow' }));
  await user.click(screen.getByRole('combobox', { name: words.area }));
  await user.click(await screen.findByRole('option', { name: 'Dubki' }));
  await user.click(screen.getByRole('button', { name: 'Save' }));
  await user.click(screen.getByRole('combobox', { name: words.section }));
  await user.click(await screen.findByRole('option', { name: section.name }));
  const editForm = screen.getByRole('heading', { name: words.editSection }).closest('form');
  if (!editForm) throw new Error('Missing section edit form');
  await user.click(within(editForm).getByRole('checkbox', { name: words.archived }));
  await user.click(within(editForm).getByRole('button', { name: 'Save' }));
  await screen.findByText(`${section.name} · ${words.archived}`);
  const create = send.mock.calls.find(([, options]) => options?.method === 'POST')?.[1];
  expect(create?.body).toBe(
    JSON.stringify({
      name: section.name,
      name_ru: section.name_ru,
      dormitory_id: 'dorm',
      faculty_id: null,
    }),
  );
  const archive = send.mock.calls.find(([, options]) => options?.method === 'PUT')?.[1];
  expect(archive?.body).toBe(
    JSON.stringify({ name: section.name, name_ru: section.name_ru, archived: true }),
  );
  expect(new Headers(archive?.headers).has('Idempotency-Key')).toBe(true);
});

test('forum evidence shows a prior version and records a removal reason', async () => {
  await i18nProvider.changeLocale('en');
  const path = '/api/v1/admin/forum/cases/case-id';
  const send = vi.spyOn(globalThis, 'fetch').mockImplementation((url) => {
    if (url === `${path}/evidence`) {
      return Promise.resolve(
        Response.json({
          topic_id: 'topic',
          title: 'Current title',
          body: 'Current text',
          status: 'hidden',
          versions: [
            { title: 'Earlier title', body: 'Earlier text', replaced_at: '2026-12-04T08:00:00Z' },
          ],
        }),
      );
    }
    if (url === `${path}/content`) return Promise.resolve(new Response(null, { status: 204 }));
    throw new Error('Unexpected forum evidence request');
  });
  renderForum('moderator', <ForumEvidence caseId="case-id" allowDelete />);
  await screen.findByText('Earlier title');
  expect(screen.getByText('Earlier text')).toBeVisible();
  const user = userEvent.setup();
  const remove = screen.getByRole('button', { name: 'Delete' });
  expect(remove).toBeDisabled();
  await user.type(
    screen.getByRole('textbox', { name: en.app.communities.postDeleteReason }),
    'Case upheld',
  );
  await user.click(remove);
  await waitFor(() => {
    const request = send.mock.calls.find(([url]) => url === `${path}/content`)?.[1];
    expect(request?.method).toBe('DELETE');
    expect(request?.body).toBe('{"reason":"Case upheld"}');
    expect(new Headers(request?.headers).has('Idempotency-Key')).toBe(true);
  });
});
