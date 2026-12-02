import { QueryClient } from '@tanstack/react-query';
import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import type { ReactNode } from 'react';
import { AdminContext } from 'react-admin';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import type { AdminAffiliationDetails, OfficialListReport } from '../api/affiliations';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { panelAuth } from '../providers';
import { AffiliationCardPage } from './AffiliationCardPage';
import { OfficialListsPage } from './OfficialListsPage';

const lists = en.app.officialLists;
const affiliations = en.app.affiliations;
const city = '018d0b6e-7f00-7000-8000-000000000001';
const area = '018d0b6e-7f00-7000-8000-000000000002';
const upload = '018d0b6e-7f00-7000-8000-000000000003';
const userId = '018d0b6e-7f00-7000-8000-000000000004';
const claimId = '018d0b6e-7f00-7000-8000-000000000005';
const uploadPath = '/api/v1/admin/official-affiliation-lists';
const cardPath = `/api/v1/admin/users/${userId}/affiliations`;
const storageUrl = 'https://storage.example/upload';
const completePath = `${uploadPath}/${upload}/complete`;
const reportPath = `${uploadPath}/${upload}`;

function renderPage(url: string, path: string, element: ReactNode) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <MemoryRouter initialEntries={[url]}>
      <AdminContext i18nProvider={i18nProvider} queryClient={queryClient}>
        <Routes>
          <Route path={path} element={element} />
        </Routes>
      </AdminContext>
    </MemoryRouter>,
  );
}

function renderLists(path = '/official-affiliation-lists') {
  return renderPage(path, '/official-affiliation-lists/:uploadId?', <OfficialListsPage />);
}

function renderCard(path = '/affiliation-cards') {
  return renderPage(path, '/affiliation-cards/:userId?', <AffiliationCardPage />);
}

function stubFetch(resolve: (url: string, init: RequestInit) => Response | Promise<Response>) {
  let passed = false;
  const user = {
    id: 'staff',
    first_name: 'Admin',
    last_name: 'Account',
    roles: [{ role: 'administrator' }],
  };
  return vi.spyOn(globalThis, 'fetch').mockImplementation((url, init = {}) => {
    if (typeof url !== 'string') throw new Error('Expected a URL string');
    switch (url) {
      case '/api/v1/auth/sign-in':
        return Promise.resolve(
          Response.json({ access_token: 'access', refresh_token: 'refresh', user }),
        );
      case '/api/v1/auth/second-factor':
        return Promise.resolve(Response.json({ enrolled: true, passed, recovery_codes_left: 2 }));
      case '/api/v1/auth/second-factor/verify':
        passed = true;
        return Promise.resolve(new Response(null, { status: 204 }));
      case '/api/v1/me':
        return Promise.resolve(Response.json(user));
      case '/api/v1/auth/sign-out':
        return Promise.resolve(new Response(null, { status: 204 }));
      default:
        if (url.startsWith('/api/v1/admin/')) {
          expect(new Headers(init.headers).get('Authorization')).toBe('Bearer access');
        }
        return Promise.resolve(resolve(url, init));
    }
  });
}

async function authenticate() {
  await panelAuth.signIn('staff@example.edu', '123456');
  await panelAuth.verifyCode('234567');
  await panelAuth.authProvider.login();
}

function catalogs(url: string) {
  if (url === '/api/v1/university/cities')
    return Response.json({ items: [{ id: city, name: 'Moscow' }] });
  if (
    url.includes('/api/v1/university/dormitories?') ||
    url.includes('/api/v1/university/faculties?')
  ) {
    return Response.json({ items: [{ id: area, name: 'Campus hall' }] });
  }
  throw new Error(`Unexpected request: ${url}`);
}

function problem(detail: string, status: number) {
  return Response.json(
    {
      type: 'urn:problem:campus:validation_failed',
      title: 'Request error',
      status,
      code: 'validation_failed',
      detail,
    },
    { status },
  );
}

type Browser = ReturnType<typeof userEvent.setup>;

async function choose(browser: Browser, label: string, option: string) {
  await browser.click(screen.getByRole('combobox', { name: label }));
  await browser.click(await screen.findByRole('option', { name: option }));
}

async function chooseArea(browser: Browser, faculty = false) {
  await choose(browser, lists.city, 'Moscow');
  if (faculty) await choose(browser, lists.kind, affiliations.kind.faculty);
  await waitFor(() =>
    expect(screen.getByRole('combobox', { name: lists.area })).not.toHaveAttribute(
      'aria-disabled',
      'true',
    ),
  );
  await choose(browser, lists.area, 'Campus hall');
}

async function pick(browser: Browser, name: string) {
  await browser.upload(
    screen.getByLabelText(lists.file),
    new File(['email,area_id\n'], name, { type: 'text/csv' }),
  );
}

async function submit(browser: Browser) {
  await browser.click(
    within(screen.getByRole('dialog')).getByRole('button', { name: lists.submit }),
  );
}

async function openUpload(browser: Browser) {
  await browser.click(screen.getByRole('button', { name: lists.upload }));
  await screen.findByRole('dialog');
}

const report: OfficialListReport = {
  id: upload,
  kind: 'dormitory',
  area_id: area,
  status: 'processing',
  failure: null,
  matched: 0,
  confirmed: 0,
  not_found: 0,
  error_count: 0,
  errors: [],
};

afterEach(async () => {
  await panelAuth.cancelSignIn();
  vi.restoreAllMocks();
});

describe('official list uploads', () => {
  it('keeps the same import after lost start and complete replies', async () => {
    const browser = userEvent.setup();
    const startKeys: (string | null)[] = [];
    const completeKeys: (string | null)[] = [];
    let stored = 0;
    stubFetch((url, init) => {
      const key = new Headers(init.headers).get('Idempotency-Key');
      switch (url) {
        case uploadPath:
          startKeys.push(key);
          if (startKeys.length < 3) return Promise.reject(new TypeError('Lost start reply'));
          return Response.json({ id: upload, url: storageUrl, fields: { key: 'private-object' } });
        case storageUrl:
          expect(init.body).toBeInstanceOf(FormData);
          expect(init.credentials).toBe('omit');
          expect((init.body as FormData).get('key')).toBe('private-object');
          expect((init.body as FormData).get('file')).toBeInstanceOf(File);
          stored += 1;
          return new Response(null, { status: stored === 1 ? 503 : 204 });
        case completePath:
          completeKeys.push(key);
          if (completeKeys.length < 3) return Promise.reject(new TypeError('Lost complete reply'));
          return Response.json(report);
        case reportPath:
          return Response.json({
            ...report,
            status: 'rejected',
            failure: 'invalid_csv',
            error_count: 2,
            errors: [{ row: 2, code: 'invalid_address' }],
          });
        default:
          return catalogs(url);
      }
    });

    await authenticate();
    renderLists();
    await chooseArea(browser, true);
    await pick(browser, 'official.csv');
    await openUpload(browser);
    await submit(browser);
    expect(await screen.findByText(lists.loadError)).toBeInTheDocument();
    await browser.keyboard('{Escape}');
    await waitFor(() => {
      expect(screen.queryByRole('dialog')).toBeNull();
    });
    await openUpload(browser);
    await submit(browser);
    expect(await screen.findByText(lists.storageError)).toBeInTheDocument();
    await submit(browser);
    expect(await screen.findByText(lists.loadError)).toBeInTheDocument();
    await submit(browser);

    expect(await screen.findByText(lists.status.rejected)).toBeInTheDocument();
    expect(screen.getByText(lists.failure.invalid_csv)).toBeInTheDocument();
    expect(screen.getByText('Row 2: Invalid email address')).toBeInTheDocument();
    expect(screen.getByText('Additional row errors: 1')).toBeInTheDocument();
    expect(await screen.findByRole('button', { name: lists.upload })).toBeDisabled();
    expect(startKeys).toHaveLength(3);
    expect(completeKeys).toHaveLength(3);
    expect(startKeys[0]).toEqual(expect.any(String));
    expect(new Set(startKeys).size).toBe(1);
    expect(completeKeys[0]).toEqual(expect.any(String));
    expect(new Set(completeKeys).size).toBe(1);
    expect(startKeys[0]).not.toBe(completeKeys[0]);
    expect(stored).toBe(2);
  }, 15_000);

  it('starts a fresh intent when the file changes after a rejected start', async () => {
    const browser = userEvent.setup();
    const keys: (string | null)[] = [];
    stubFetch((url, init) => {
      if (url === uploadPath) {
        keys.push(new Headers(init.headers).get('Idempotency-Key'));
        return problem('The upload was rejected.', 413);
      }
      return catalogs(url);
    });
    await authenticate();
    renderLists();
    await chooseArea(browser);
    await pick(browser, 'old.csv');
    await openUpload(browser);
    await submit(browser);
    expect(await screen.findByText('The upload was rejected.')).toBeInTheDocument();
    await browser.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Cancel' }));
    await waitFor(() => {
      expect(screen.queryByRole('dialog')).toBeNull();
    });
    await pick(browser, 'new.csv');
    await openUpload(browser);
    await submit(browser);
    expect(await screen.findByText('The upload was rejected.')).toBeInTheDocument();
    expect(keys).toHaveLength(2);
    expect(keys[0]).not.toBe(keys[1]);
  });

  it('shows the server problem when a report cannot be read', async () => {
    stubFetch((url) => (url === reportPath ? problem('Report unavailable.', 403) : catalogs(url)));
    await authenticate();
    renderLists(`/official-affiliation-lists/${upload}`);
    expect(await screen.findByText('Report unavailable.')).toBeInTheDocument();
  });
});

describe('affiliation card', () => {
  it('uses document type and revocation reason and refreshes after actions', async () => {
    const browser = userEvent.setup();
    let state: AdminAffiliationDetails['state'] = 'claimed';
    let confirms = 0;
    const confirmBodies: unknown[] = [];
    const revokeBodies: unknown[] = [];
    stubFetch((url, init) => {
      switch (url) {
        case `${cardPath}/card`:
          return Response.json({
            first_name: 'Jane',
            last_name: 'Doe',
            affiliations: [
              {
                claim_id: claimId,
                kind: 'dormitory',
                area_id: area,
                state,
                area_name: 'Campus hall',
                channel: state === 'claimed' ? null : 'administrator',
                expires_at: state === 'confirmed' ? '2027-10-31T20:59:59Z' : null,
                can_confirm: state === 'claimed',
                can_revoke: state === 'confirmed',
              },
            ],
          });
        case `${cardPath}/${claimId}/confirm`:
          confirmBodies.push(JSON.parse(typeof init.body === 'string' ? init.body : 'null'));
          confirms += 1;
          if (confirms === 1) return problem('Affiliation has changed.', 409);
          state = 'confirmed';
          return Response.json({ state });
        case `${cardPath}/${claimId}/revoke`:
          revokeBodies.push(JSON.parse(typeof init.body === 'string' ? init.body : 'null'));
          state = 'revoked';
          return Response.json({ state });
        default:
          throw new Error(`Unexpected request: ${url}`);
      }
    });
    await authenticate();
    renderCard();
    const open = screen.getByRole('button', { name: affiliations.open });
    expect(open).toBeDisabled();
    await browser.type(screen.getByLabelText(affiliations.userId), userId);
    await browser.click(open);
    expect(await screen.findByText('Jane Doe')).toBeInTheDocument();
    expect(screen.getByText(affiliations.state.unspecified)).toBeInTheDocument();
    await browser.click(screen.getByRole('button', { name: affiliations.confirm }));
    const dialog = within(screen.getByRole('dialog'));
    const confirm = dialog.getByRole('button', { name: affiliations.confirm });
    expect(confirm).toBeDisabled();
    await choose(browser, affiliations.document, affiliations.documents.pass);
    await browser.click(confirm);
    expect(await screen.findByText('Affiliation has changed.')).toBeInTheDocument();
    await browser.click(confirm);
    expect(await screen.findByText(affiliations.state.confirmed)).toBeInTheDocument();
    expect(screen.getByText(/Expires .* \(UTC\)/)).toBeInTheDocument();
    await browser.click(screen.getByRole('button', { name: affiliations.revoke }));
    const revoke = within(screen.getByRole('dialog'));
    await browser.type(revoke.getByRole('textbox', { name: affiliations.reason }), 'Moved out');
    await browser.click(revoke.getByRole('button', { name: affiliations.revoke }));
    expect(await screen.findByText(affiliations.state.revoked)).toBeInTheDocument();
    expect(confirmBodies).toEqual([{ document_type: 'pass' }, { document_type: 'pass' }]);
    expect(revokeBodies).toEqual([{ reason: 'Moved out' }]);
  }, 15_000);

  it('displays a denial when the user card is restricted', async () => {
    stubFetch(() => problem('User card denied.', 403));
    await authenticate();
    renderCard(`/affiliation-cards/${userId}`);
    expect(await screen.findByText('User card denied.')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: affiliations.confirm })).toBeNull();
  });
});
