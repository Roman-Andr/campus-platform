import { QueryClient } from '@tanstack/react-query';
import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import type { ReferenceEntry } from '../../api/referenceData';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { ru } from '../../i18n/ru';
import { ReferenceDataPage } from './ReferenceDataPage';

vi.mock('../../providers', async () => {
  const { createHttpClient } = await import('../../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});

const messages = en.app.referenceData;
const api = '/api/v1/admin/reference-data';
const city = {
  kind: 'cities',
  id: 'minsk-id',
  code: 'minsk',
  version: 1,
  name_ru: 'Минск',
  name_en: 'Minsk',
  timezone: 'Europe/Minsk',
} satisfies ReferenceEntry;
const secondCity = {
  ...city,
  id: 'moscow-id',
  code: 'moscow',
  name_ru: 'Москва',
  name_en: 'Moscow',
  timezone: 'Europe/Moscow',
};
const dorm = {
  kind: 'dormitories',
  id: 'dorm-id',
  version: 1,
  code: 'first',
  name_ru: 'Первое',
  name_en: 'First',
  city_id: city.id,
} satisfies ReferenceEntry;

const list = (...items: ReferenceEntry[]) => Response.json({ items });
const problem = (status: number, code: string, errors?: { pointer: string; detail: string }[]) =>
  Response.json(
    { status, code, title: code, type: `urn:problem:campus:${code}`, errors },
    { status },
  );
const key = (request?: RequestInit) => new Headers(request?.headers).get('Idempotency-Key');
const payload = (request?: RequestInit) => {
  if (typeof request?.body !== 'string') throw new Error('Expected JSON request body');
  return JSON.parse(request.body) as object;
};
const field = (name: string) => screen.getByRole('textbox', { name });

function stubFetch(handle: (url: string, request: RequestInit) => Response) {
  return vi.spyOn(globalThis, 'fetch').mockImplementation((url, init) => {
    if (typeof url !== 'string') throw new Error('Expected request URL');
    return Promise.resolve(handle(url, init ?? {}));
  });
}

async function renderPage(path: string, locale = 'en') {
  await i18nProvider.changeLocale(locale);
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <MemoryRouter initialEntries={['/reference-data' + path]}>
      <AdminContext queryClient={queryClient} i18nProvider={i18nProvider}>
        <Routes>
          <Route path="/reference-data/:kind?/:entryId?" element={<ReferenceDataPage />} />
        </Routes>
      </AdminContext>
    </MemoryRouter>,
  );
  return userEvent.setup();
}

afterEach(() => vi.restoreAllMocks());

it('creates a bilingual city, keeps the idempotency key on retry, and reads it back', async () => {
  const writes: RequestInit[] = [];
  stubFetch((url, request) => {
    if (url !== api + '/cities') throw new Error(`Unexpected URL ${url}`);
    if (request.method === 'POST') {
      writes.push(request);
      return writes.length === 1
        ? problem(503, 'unavailable')
        : Response.json(city, { status: 201 });
    }
    return list(city);
  });
  const user = await renderPage('/cities/new');
  await user.type(field(messages.fields.code), city.code);
  await user.type(field(messages.fields.name_ru), city.name_ru);
  await user.type(field(messages.fields.name_en), city.name_en);
  await user.type(field(messages.fields.timezone), city.timezone);
  await user.click(screen.getByRole('button', { name: 'Save' }));
  expect(await screen.findByRole('alert')).toHaveTextContent('unavailable');
  expect(field(messages.fields.name_en)).toHaveValue(city.name_en);
  await user.click(screen.getByRole('button', { name: 'Save' }));

  const table = await screen.findByRole('table', { name: messages.kinds.cities });
  expect(within(table).getByText(city.name_ru)).toBeInTheDocument();
  expect(within(table).getByText(city.name_en)).toBeInTheDocument();
  expect(within(table).getByText(city.timezone)).toBeInTheDocument();
  expect(writes).toHaveLength(2);
  expect(key(writes[0])).toBeTruthy();
  expect(key(writes[1])).toBe(key(writes[0]));
  expect(writes[1]?.body).toBe(writes[0]?.body);
  expect(payload(writes[0])).toEqual({
    kind: city.kind,
    code: city.code,
    name_ru: city.name_ru,
    name_en: city.name_en,
    timezone: city.timezone,
  });
});

it('shows the localized timezone validation and duplicate without leaving the draft', async () => {
  const local = ru.app.referenceData;
  const writes: RequestInit[] = [];
  stubFetch((url, request) => {
    expect(url).toBe(api + '/cities');
    expect(request.method).toBe('POST');
    expect(new Headers(request.headers).get('Accept-Language')).toBe('ru');
    writes.push(request);
    return writes.length === 1
      ? problem(422, 'validation_failed', [
          { pointer: '#/cities/timezone', detail: 'Укажите допустимый часовой пояс IANA.' },
        ])
      : problem(409, 'reference_duplicate');
  });
  const user = await renderPage('/cities/new', 'ru');
  await user.type(field(local.fields.code), city.code);
  await user.type(field(local.fields.name_ru), city.name_ru);
  await user.type(field(local.fields.name_en), city.name_en);
  const timezone = field(local.fields.timezone);
  await user.type(timezone, 'Bad/Zone');
  const save = screen.getByRole('button', { name: 'Сохранить' });
  await user.click(save);
  expect(await screen.findByText('Укажите допустимый часовой пояс IANA.')).toBeInTheDocument();
  expect(timezone).toHaveAttribute('aria-invalid', 'true');
  await user.clear(timezone);
  await user.type(timezone, city.timezone);
  await user.click(save);
  expect(await screen.findByText(local.duplicate)).toBeInTheDocument();
  expect(field(local.fields.name_ru)).toHaveValue(city.name_ru);
  expect(key(writes[1])).not.toBe(key(writes[0]));
});

it('reloads a version conflict, preserves the draft, and merges untouched fields before a new save', async () => {
  const latest = { ...city, version: 2, name_ru: 'Минск (сервер)', name_en: 'Server edit' };
  const writes: { url: string; request: RequestInit }[] = [];
  let record: ReferenceEntry = city;
  stubFetch((url, request) => {
    if (request.method === 'PUT') {
      writes.push({ url, request });
      if (writes.length === 1) {
        record = latest;
        return problem(409, 'reference_stale');
      }
      record = { ...latest, ...payload(request), version: 3 };
      return Response.json(record);
    }
    if (url === api + '/cities/' + city.id) return Response.json(record);
    if (url === api + '/cities') return list(record);
    throw new Error(`Unexpected URL ${url}`);
  });
  const user = await renderPage('/cities/' + city.id);
  const english = await screen.findByRole('textbox', { name: messages.fields.name_en });
  await user.clear(english);
  await user.type(english, 'My edit');
  const save = screen.getByRole('button', { name: 'Save' });
  await user.click(save);

  const review = await screen.findByRole('button', { name: messages.useLatest });
  expect(english).toHaveValue('My edit');
  expect(save).toBeDisabled();
  expect(screen.getByText(/Server edit/)).toBeInTheDocument();
  expect(writes).toHaveLength(1);
  expect(review).toBeDisabled();
  await user.click(screen.getByRole('combobox', { name: 'Choose a value for English name' }));
  await user.click(await screen.findByRole('option', { name: /My draft · My edit/ }));
  await user.click(review);
  expect(field(messages.fields.name_ru)).toHaveValue(latest.name_ru);
  expect(english).toHaveValue('My edit');
  await user.click(save);
  expect(await screen.findByRole('table', { name: messages.kinds.cities })).toBeInTheDocument();
  expect(writes.map(({ url }) => url)).toEqual([
    api + '/cities/' + city.id + '?version=1',
    api + '/cities/' + city.id + '?version=2',
  ]);
  expect(payload(writes[1]?.request)).toMatchObject({
    name_ru: latest.name_ru,
    name_en: 'My edit',
  });
  expect(key(writes[0]?.request)).not.toBe(key(writes[1]?.request));
});

it('filters dormitories by their campus and shows the refusal to delete an in-use entry', async () => {
  const otherDorm = { ...dorm, id: 'other-dorm', code: 'second', city_id: secondCity.id };
  const fetch = stubFetch((url, request) => {
    if (url === api + '/cities') return list(city, secondCity);
    if (url === api + '/dormitories') return list(dorm, otherDorm);
    if (url === api + '/dormitories/' + dorm.id + '?version=1' && request.method === 'DELETE')
      return problem(409, 'reference_in_use');
    if (url === api + '/dormitories/' + dorm.id) return Response.json(dorm);
    throw new Error(`Unexpected URL ${url}`);
  });
  const user = await renderPage('/dormitories');
  expect(await screen.findByRole('link', { name: otherDorm.code })).toBeInTheDocument();
  await user.click(screen.getByRole('combobox', { name: messages.fields.city_id }));
  await user.click(await screen.findByRole('option', { name: city.name_en }));
  expect(screen.queryByRole('link', { name: otherDorm.code })).not.toBeInTheDocument();
  await user.click(screen.getByRole('link', { name: dorm.code }));
  expect(await screen.findByDisplayValue(city.name_en)).toHaveAttribute('readonly');
  await user.click(screen.getByRole('button', { name: messages.delete }));
  const dialog = screen.getByRole('dialog', { name: messages.delete });
  await user.click(within(dialog).getByRole('button', { name: messages.delete }));
  expect(await screen.findByText(messages.inUse)).toBeInTheDocument();
  expect(await screen.findByRole('textbox', { name: messages.fields.name_en })).toHaveValue(
    dorm.name_en,
  );
  const deletion = fetch.mock.calls.find(([, request]) => request?.method === 'DELETE');
  expect(key(deletion?.[1])).toBeTruthy();
});

it('retires and reactivates the same domain without changing its account type', async () => {
  let domain = {
    kind: 'email-domains' as const,
    id: 'domain-id',
    version: 1,
    domain: 'campus.example',
    account_type: 'employee' as const,
    active: true,
  };
  const writes: RequestInit[] = [];
  stubFetch((url, request) => {
    if (url === api + '/email-domains') return list(domain);
    const path = api + '/email-domains/' + domain.id;
    if (url === path) return Response.json(domain);
    expect(url).toBe(path + '?version=' + String(domain.version));
    writes.push(request);
    if (request.method === 'DELETE') {
      domain = { ...domain, version: 2, active: false };
      return new Response(null, { status: 204 });
    }
    expect(request.method).toBe('PUT');
    domain = { ...domain, version: 3, active: true };
    return Response.json(domain);
  });
  const user = await renderPage('/email-domains/' + domain.id);
  expect(await screen.findByDisplayValue(domain.domain)).toHaveAttribute('readonly');
  await user.click(screen.getByRole('button', { name: messages.retire }));
  await user.click(
    within(screen.getByRole('dialog')).getByRole('button', { name: messages.retire }),
  );
  expect(await screen.findByText(messages.retired)).toBeInTheDocument();
  await user.click(screen.getByRole('link', { name: domain.domain }));
  await user.click(await screen.findByRole('button', { name: messages.reactivate }));
  await user.click(
    within(screen.getByRole('dialog')).getByRole('button', { name: messages.reactivate }),
  );
  expect(await screen.findByText(messages.active)).toBeInTheDocument();
  expect(writes.map((request) => request.method)).toEqual(['DELETE', 'PUT']);
  expect(payload(writes[1])).toEqual({
    kind: domain.kind,
    domain: domain.domain,
    account_type: domain.account_type,
    active: true,
  });
  expect(key(writes[1])).toBeTruthy();
  expect(key(writes[1])).not.toBe(key(writes[0]));
});

it('refreshes the campus options when a selected city is removed and keeps the dormitory names', async () => {
  const writes: RequestInit[] = [];
  const created = { ...dorm, city_id: secondCity.id };
  stubFetch((url, request) => {
    if (url === api + '/cities') {
      return writes.length ? list(secondCity) : list(city, secondCity);
    }
    if (url === api + '/dormitories') {
      if (request.method !== 'POST') return list(created);
      writes.push(request);
      return writes.length === 1
        ? problem(422, 'reference_city_unknown')
        : Response.json(created, { status: 201 });
    }
    throw new Error(`Unexpected URL ${url}`);
  });
  const user = await renderPage('/dormitories/new');
  await user.type(field(messages.fields.code), dorm.code);
  await user.type(field(messages.fields.name_ru), dorm.name_ru);
  await user.type(field(messages.fields.name_en), dorm.name_en);
  const campus = screen.getByRole('combobox', { name: messages.fields.city_id });
  await user.click(campus);
  await user.click(await screen.findByRole('option', { name: city.name_en }));
  const save = screen.getByRole('button', { name: 'Save' });
  await user.click(save);
  expect(await screen.findByText(messages.unknownCity)).toBeInTheDocument();
  expect(save).toBeDisabled();
  expect(field(messages.fields.name_ru)).toHaveValue(dorm.name_ru);
  expect(field(messages.fields.name_en)).toHaveValue(dorm.name_en);
  await user.click(campus);
  expect(screen.queryByRole('option', { name: city.name_en })).not.toBeInTheDocument();
  await user.click(await screen.findByRole('option', { name: secondCity.name_en }));
  await user.click(save);
  expect(
    await screen.findByRole('table', { name: messages.kinds.dormitories }),
  ).toBeInTheDocument();
  expect(payload(writes[1])).toMatchObject({
    city_id: secondCity.id,
    name_ru: dorm.name_ru,
    name_en: dorm.name_en,
  });
});
