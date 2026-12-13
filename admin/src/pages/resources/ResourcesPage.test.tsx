import { QueryClient } from '@tanstack/react-query';
import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import type { ManagedResource, ResourcePlaces } from '../../api/resources';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { ResourcesPage } from './ResourcesPage';

vi.mock('../../providers', async () => {
  const { createHttpClient } = await import('../../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});

const labels = en.app.resources;
const city = { id: 'minsk', name: 'Minsk', code: 'minsk', timezone: 'Europe/Minsk' };
const resource: ManagedResource = {
  id: 'room',
  version: 1,
  city_id: city.id,
  dormitory_id: null,
  faculty_id: null,
  name_en: 'Meeting room',
  name_ru: 'Переговорная',
  slot_minutes: 30,
  consecutive_limit: 2,
  daily_limit: 3,
  active: true,
  hours: [{ weekday: 0, opens: 480, closes: 600 }],
};

async function mount(
  handle: (url: URL, request: RequestInit) => Response,
  places: ResourcePlaces = { cities: [city], dormitories: [], faculties: [] },
) {
  const fetch = vi.spyOn(globalThis, 'fetch').mockImplementation((url, request) => {
    if (typeof url !== 'string') throw new Error('Expected request URL');
    const target = new URL(url, 'http://localhost');
    for (const kind of ['cities', 'dormitories', 'faculties'] as const) {
      if (target.pathname === '/api/v1/university/' + kind) {
        return Promise.resolve(Response.json({ items: places[kind] }));
      }
    }
    return Promise.resolve(handle(target, request ?? {}));
  });
  await i18nProvider.changeLocale('en');
  render(
    <MemoryRouter>
      <AdminContext i18nProvider={i18nProvider} queryClient={new QueryClient()}>
        <ResourcesPage />
      </AdminContext>
    </MemoryRouter>,
  );
  return { fetch, user: userEvent.setup() };
}

afterEach(() => vi.restoreAllMocks());

it('creates a bilingual resource with hours and an idempotency key', async () => {
  let created: unknown;
  const { user } = await mount((url, request) => {
    if (url.pathname.endsWith('/managed')) {
      return Response.json({ items: created ? [resource] : [], areas: [] });
    }
    expect(url.pathname).toBe('/api/v1/resources');
    expect(request.method).toBe('POST');
    expect(new Headers(request.headers).get('Idempotency-Key')).toBeTruthy();
    if (typeof request.body !== 'string') throw new Error('Expected JSON request body');
    created = JSON.parse(request.body);
    return Response.json(resource, { status: 201 });
  });
  const create = await screen.findByRole('button', { name: labels.create });
  await waitFor(() => expect(create).toBeEnabled());
  await user.click(create);
  const form = within(screen.getByRole('dialog'));
  await user.type(form.getByRole('textbox', { name: labels.name_ru }), resource.name_ru);
  await user.type(form.getByRole('textbox', { name: labels.name_en }), resource.name_en);
  await user.type(form.getByRole('textbox', { name: labels.description }), 'Ground floor');
  await user.type(form.getByRole('textbox', { name: labels.meeting_capacity }), '8');
  await user.click(form.getByRole('combobox', { name: labels.city }));
  await user.click(screen.getByRole('option', { name: city.name }));
  await user.type(form.getByRole('textbox', { name: labels.slot_minutes }), '30');
  await user.type(form.getByRole('textbox', { name: labels.consecutive_limit }), '2');
  await user.type(form.getByRole('textbox', { name: labels.daily_limit }), '3');
  await user.click(form.getByRole('button', { name: labels.addHours }));
  await user.type(form.getByRole('textbox', { name: labels.opens }), '08:00');
  await user.type(form.getByRole('textbox', { name: labels.closes }), '10:00');
  await user.click(form.getByRole('button', { name: 'Save' }));
  expect(await screen.findByText(resource.name_en)).toBeInTheDocument();
  expect(created).toMatchObject({
    city_id: city.id,
    name_en: resource.name_en,
    name_ru: resource.name_ru,
    description: 'Ground floor',
    meeting_capacity: 8,
    hours: resource.hours,
    slot_minutes: 30,
    daily_limit: 3,
    consecutive_limit: 2,
  });
});

it('shows field validation, pending schedule and archived resource filters', async () => {
  let current = resource;
  const requests: string[] = [];
  const { user } = await mount((url, request) => {
    requests.push(url.search);
    if (url.pathname.endsWith('/managed')) {
      return Response.json({ items: [current], areas: [] });
    }
    expect(request.method).toBe('PUT');
    expect(new Headers(request.headers).get('Idempotency-Key')).toBeTruthy();
    if (typeof request.body !== 'string') throw new Error('Expected JSON request body');
    const body = JSON.parse(request.body) as ManagedResource;
    if (!body.active) {
      // Archive the currently effective resource, not the pending settings
      // displayed in the form.
      expect(body.consecutive_limit).toBe(resource.consecutive_limit);
      expect(body.hours).toEqual(resource.hours);
    }
    if (body.consecutive_limit === 2 && body.active) {
      return Response.json(
        {
          type: 'urn:problem:campus:validation_failed',
          title: 'Invalid request',
          code: 'validation_failed',
          status: 422,
          errors: [
            { pointer: '#/hours/0/closes', detail: 'Window is too short', code: 'value_error' },
          ],
        },
        { status: 422 },
      );
    }
    current = {
      ...resource,
      active: body.active,
      version: current.version + 1,
      pending_change: body.active
        ? { effective_at: '2026-12-18T07:00:00Z', settings: { ...body, city_id: city.id } }
        : null,
    };
    return Response.json(current);
  });
  const edit = await screen.findByRole('button', { name: labels.edit });
  await waitFor(() => expect(edit).toBeEnabled());
  await user.click(edit);
  const form = within(screen.getByRole('dialog'));
  await user.click(form.getByRole('button', { name: 'Save' }));
  expect(await form.findByText('Window is too short')).toBeInTheDocument();
  expect(form.getByRole('textbox', { name: labels.closes })).toHaveAccessibleDescription(
    'Window is too short',
  );
  const limit = form.getByRole('textbox', { name: labels.consecutive_limit });
  await user.clear(limit);
  await user.type(limit, '1');
  await user.click(form.getByRole('button', { name: 'Save' }));
  expect(await screen.findByText(/pending until/)).toBeInTheDocument();
  expect(requests).toContain('?version=1&defer=true');

  await user.click(await screen.findByRole('button', { name: labels.edit }));
  const dialog = within(screen.getByRole('dialog'));
  expect(dialog.getByRole('textbox', { name: labels.consecutive_limit })).toHaveValue('1');
  await user.click(dialog.getByRole('button', { name: labels.archive }));
  await user.click(dialog.getByRole('button', { name: 'Cancel' }));
  expect(requests).not.toContain('?version=2&defer=false');
  expect(dialog.getByRole('textbox', { name: labels.consecutive_limit })).toHaveValue('1');
  await user.click(dialog.getByRole('button', { name: labels.archive }));
  await user.click(dialog.getByRole('button', { name: labels.archive }));
  expect(await screen.findByRole('cell', { name: labels.archived })).toBeInTheDocument();
  expect(requests).toContain('?version=2&defer=false');
  await user.click(screen.getByRole('combobox', { name: labels.status }));
  await user.click(screen.getByRole('option', { name: labels.archived }));
  await user.click(screen.getByRole('combobox', { name: labels.area }));
  await user.click(screen.getByRole('option', { name: labels.university }));
  await waitFor(() => {
    expect(requests).toContain('?active=false&area_kind=university');
  });
});

it('lists areas across cities but edits only within the selected city', async () => {
  const other = { id: 'brest', name: 'Brest', code: 'brest', timezone: 'Europe/Minsk' };
  const dormitory = {
    id: 'dorm',
    city_id: city.id,
    city_timezone: city.timezone,
    name: 'Campus home',
    code: 'home',
  };
  const faculty = {
    id: 'faculty',
    city_id: other.id,
    city_timezone: other.timezone,
    name: 'Science',
    code: 'science',
  };
  const listQueries: URLSearchParams[] = [];
  let savedBody: unknown;
  const { user } = await mount(
    (url, request) => {
      if (url.pathname.endsWith('/managed')) {
        listQueries.push(url.searchParams);
        return Response.json({ items: [{ ...resource, dormitory_id: dormitory.id }] });
      }
      if (typeof request.body !== 'string') throw new Error('Expected JSON request body');
      savedBody = JSON.parse(request.body);
      return Response.json(resource);
    },
    { cities: [city, other], dormitories: [dormitory], faculties: [faculty] },
  );
  const edit = await screen.findByRole('button', { name: labels.edit });
  await waitFor(() => expect(edit).toBeEnabled());

  await user.click(screen.getByRole('combobox', { name: labels.area }));
  expect(screen.getByRole('option', { name: 'Minsk · Campus home' })).toBeInTheDocument();
  await user.click(screen.getByRole('option', { name: 'Brest · Science' }));
  await waitFor(() => {
    expect(listQueries.some((query) => query.get('faculty_id') === 'faculty')).toBe(true);
  });

  await user.click(await screen.findByRole('button', { name: labels.edit }));
  const dialog = within(await screen.findByRole('dialog'));
  const area = dialog.getByRole('combobox', { name: labels.area });
  expect(area).toHaveTextContent('Campus home');
  await user.click(area);
  expect(screen.getByRole('option', { name: 'Campus home' })).toBeInTheDocument();
  expect(screen.queryByRole('option', { name: 'Science' })).not.toBeInTheDocument();
  await user.keyboard('{Escape}');

  await user.click(dialog.getByRole('combobox', { name: labels.city }));
  await user.click(screen.getByRole('option', { name: other.name }));
  expect(area).toHaveTextContent(labels.university);
  await user.click(area);
  expect(screen.queryByRole('option', { name: 'Campus home' })).not.toBeInTheDocument();
  await user.click(screen.getByRole('option', { name: 'Science' }));
  await user.click(dialog.getByRole('button', { name: 'Save' }));
  await waitFor(() => {
    expect(savedBody).toMatchObject({
      city_id: other.id,
      dormitory_id: null,
      faculty_id: faculty.id,
    });
  });
});

it('identifies invalid closing times and accepts exactly 24:00 as end of day', async () => {
  const save = vi.fn<(body: unknown) => void>();
  const { user } = await mount((url, request) => {
    if (url.pathname.endsWith('/managed')) return Response.json({ items: [resource] });
    if (typeof request.body !== 'string') throw new Error('Expected JSON request body');
    save(JSON.parse(request.body));
    return Response.json(resource);
  });
  const edit = await screen.findByRole('button', { name: labels.edit });
  await waitFor(() => expect(edit).toBeEnabled());
  await user.click(edit);
  const dialog = within(screen.getByRole('dialog'));
  const closes = dialog.getByRole('textbox', { name: labels.closes });
  await user.clear(closes);
  await user.type(closes, '24:01');
  await user.click(dialog.getByRole('button', { name: 'Save' }));
  expect(closes).toHaveAccessibleDescription(labels.time);
  expect(dialog.getByRole('textbox', { name: labels.opens })).not.toHaveAccessibleDescription();
  expect(save).not.toHaveBeenCalled();

  await user.clear(closes);
  await user.type(closes, '24:00');
  await user.click(dialog.getByRole('button', { name: 'Save' }));
  await waitFor(() => {
    expect(save).toHaveBeenCalledWith(
      expect.objectContaining({ hours: [{ weekday: 0, opens: 480, closes: 1440 }] }),
    );
  });
});
