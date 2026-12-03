import { QueryClient } from '@tanstack/react-query';
import { fireEvent, render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext, type AuthProvider } from 'react-admin';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import type { Announcement } from '../../api/announcements';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { ru } from '../../i18n/ru';
import { AnnouncementsPage } from './AnnouncementsPage';

vi.mock('../../providers', async () => {
  const { createHttpClient } = await import('../../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});

const strings = en.app.announcements;
const path = '/api/v1/admin/publications';
const city = { id: 'perm', name: 'Perm', timezone: 'Asia/Yekaterinburg' };
const expired: Announcement = {
  id: 'announcement',
  title: 'Campus notice',
  description: 'Library hours',
  visibility: 'city',
  city_id: city.id,
  city_timezone: city.timezone,
  version: 1,
  created_at: '2020-12-02T09:00:00Z',
  pinned_until: '2020-12-02T11:00:00Z',
};

function renderPage(url: string, roles = ['administrator']) {
  const authProvider: AuthProvider = {
    login: vi.fn(),
    logout: vi.fn(),
    checkAuth: vi.fn(),
    checkError: vi.fn(),
    getPermissions: () => Promise.resolve(roles),
  };
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <MemoryRouter initialEntries={[url]}>
      <AdminContext
        authProvider={authProvider}
        i18nProvider={i18nProvider}
        queryClient={queryClient}
      >
        <Routes>
          <Route path="/announcements/:announcementId?" element={<AnnouncementsPage />} />
        </Routes>
      </AdminContext>
    </MemoryRouter>,
  );
}

function stubFetch(handle: (url: string, init?: RequestInit) => Response | Promise<Response>) {
  return vi.spyOn(globalThis, 'fetch').mockImplementation((url, init) => {
    if (url === '/api/v1/university/cities')
      return Promise.resolve(Response.json({ items: [city] }));
    if (typeof url !== 'string') throw new Error('Expected a URL');
    return Promise.resolve(handle(url, init));
  });
}

function problem(status: number, code: string, detail: string) {
  return Response.json(
    { type: `urn:problem:campus:${code}`, status, code, title: detail, detail },
    { status },
  );
}

function body(init?: RequestInit) {
  if (typeof init?.body !== 'string') throw new Error('Expected a JSON request body');
  return JSON.parse(init.body) as Record<string, unknown>;
}
const requestKey = (init?: RequestInit) => new Headers(init?.headers).get('Idempotency-Key');
const page = (items: Announcement[]) => Response.json({ items, next_page: null });

beforeEach(async () => {
  await i18nProvider.changeLocale('en');
});
afterEach(() => vi.restoreAllMocks());

it('publishes a university announcement with the campus time zone and safely retries', async () => {
  const user = userEvent.setup();
  const writes: RequestInit[] = [];
  let published: Announcement | undefined;
  let finish: (value: Response) => void = () => undefined;
  stubFetch((url, init) => {
    if (url === path && init?.method === 'POST') {
      writes.push(init);
      if (writes.length === 1)
        return new Promise((resolve) => {
          finish = resolve;
        });
      published = { ...expired, ...body(init), pinned_until: '2099-07-01T13:30:00Z' };
      return Response.json(published, { status: 201 });
    }
    if (url === path) return page(published ? [published] : []);
    throw new Error(`Unexpected request ${url}`);
  });

  renderPage('/announcements/new');
  await user.type(await screen.findByRole('textbox', { name: strings.headline }), expired.title);
  await user.type(screen.getByRole('textbox', { name: strings.description }), expired.description);
  await user.click(screen.getByRole('combobox', { name: strings.visibility }));
  await user.click(screen.getByRole('option', { name: strings.university }));
  await user.click(screen.getByRole('combobox', { name: strings.referenceCity }));
  await user.click(screen.getByRole('option', { name: city.name }));
  expect(screen.getByText(/Time zone · Asia\/Yekaterinburg/)).toBeInTheDocument();
  const submit = screen.getByRole('button', { name: strings.publish });
  expect(submit).toBeDisabled();
  fireEvent.change(screen.getByLabelText(strings.deadline, { exact: false }), {
    target: { value: '2099-07-01T18:30' },
  });
  for (const text of [strings, ru.app.announcements]) {
    const preview = screen.getByText(text.previewLanguage).parentElement;
    if (!preview) throw new Error('Missing preview card');
    expect(within(preview).getByText(expired.title)).toBeInTheDocument();
    expect(within(preview).getByText(text.informational)).toBeInTheDocument();
    expect(within(preview).queryByRole('button')).not.toBeInTheDocument();
  }

  await user.dblClick(submit);
  expect(writes).toHaveLength(1);
  finish(problem(503, 'unavailable', 'Temporarily unavailable.'));
  expect(await screen.findByRole('alert')).toHaveTextContent('Temporarily unavailable.');
  await user.click(submit);
  expect(await screen.findByRole('link', { name: expired.title })).toBeInTheDocument();
  expect(await screen.findByText(/Pinned until .*Asia\/Yekaterinburg/)).toBeInTheDocument();
  expect(writes).toHaveLength(2);
  expect(requestKey(writes[0])).toBeTruthy();
  expect(requestKey(writes[0])).toEqual(requestKey(writes[1]));
  expect(body(writes[1])).toEqual({
    title: expired.title,
    description: expired.description,
    visibility: 'university',
    city_id: city.id,
    pinned_until: '2099-07-01T13:30:00Z',
  });
});

it('denies a moderator on a direct route and shows server-side denials', async () => {
  const fetch = stubFetch(() => problem(403, 'forbidden', 'Administrator access required.'));
  const moderator = renderPage('/announcements/new', ['moderator']);
  expect(await screen.findByRole('alert')).toHaveTextContent(en.app.moderation.forbidden);
  expect(fetch).not.toHaveBeenCalled();
  moderator.unmount();

  renderPage('/announcements/announcement');
  expect(await screen.findByRole('alert')).toHaveTextContent('Administrator access required.');
  expect(screen.queryByRole('button', { name: 'Save' })).not.toBeInTheDocument();
});

it('handles an edit conflict and preserves an expired pin when saving text', async () => {
  const user = userEvent.setup();
  const writes: RequestInit[] = [];
  let current = expired;
  stubFetch((url, init) => {
    if (url === `${path}/${expired.id}`) {
      if (init?.method !== 'PATCH') return Response.json(current);
      writes.push(init);
      if (writes.length === 1) {
        current = { ...current, title: 'Concurrent edit', version: 2 };
        return problem(
          409,
          'listing_version_conflict',
          'Reload the listing. Its current version is 2.',
        );
      }
      current = { ...current, ...body(init), version: 3 };
      return Response.json(current);
    }
    if (url === path) return page([current]);
    throw new Error(`Unexpected request ${url}`);
  });
  renderPage('/announcements/announcement');
  const save = await screen.findByRole('button', { name: 'Save' });
  expect(screen.getByText(/Pin expired .*Asia\/Yekaterinburg/)).toBeInTheDocument();
  await user.click(save);
  expect(await screen.findByRole('alert')).toHaveTextContent('Its current version is 2.');
  expect(save).toBeDisabled();
  await user.click(screen.getByRole('button', { name: strings.loadLatest }));
  expect(await screen.findByDisplayValue('Concurrent edit')).toBeInTheDocument();
  await user.click(screen.getByRole('button', { name: 'Save' }));
  expect(await screen.findByRole('link', { name: 'Concurrent edit' })).toBeInTheDocument();
  expect(screen.getByText(/Pin expired .*Still in the feed/)).toBeInTheDocument();
  expect(body(writes[0])).toEqual({
    title: expired.title,
    description: expired.description,
    version: 1,
  });
  expect(body(writes[1])).toEqual({
    title: 'Concurrent edit',
    description: expired.description,
    version: 2,
  });
  expect(requestKey(writes[1])).not.toEqual(requestKey(writes[0]));
});
