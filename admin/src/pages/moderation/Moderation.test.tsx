import { QueryClient } from '@tanstack/react-query';
import { act, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import type { ComplaintReason, PublishedDocument } from '../../api/moderation';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { ComplaintReasonsPage } from './ComplaintReasonsPage';
import { DocumentsPage } from './DocumentsPage';

vi.mock('../../providers', async () => {
  const { createHttpClient } = await import('../../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});

const { documents, moderation, reasons } = en.app;
const document: PublishedDocument = {
  id: 'original',
  kind: 'community_rules',
  version: 1,
  text_ru: 'Первые правила',
  text_en: 'Original rules',
  published_at: '2026-12-01T12:00:00Z',
  required: true,
};
const reason: ComplaintReason = {
  id: 'reason',
  code: 'spam',
  name_ru: 'Спам',
  name_en: 'Spam',
  rules_document_id: document.id,
  rules_version: document.version,
  rules_clause: '1.2',
  active: true,
  version: 1,
  created_at: document.published_at,
  updated_at: document.published_at,
};
const docsPath = '/api/v1/admin/documents';
const reasonsPath = '/api/v1/admin/complaint-reasons';
const page = (items: object[], next_page: string | null = null) =>
  Response.json({ items, next_page });
const problem = (status: number, code: string, detail: string) =>
  Response.json(
    { status, code, title: detail, detail, type: `urn:problem:campus:${code}` },
    { status },
  );
function requestBody(init?: RequestInit) {
  if (typeof init?.body !== 'string') throw new Error('Expected JSON request body');
  return JSON.parse(init.body) as Record<string, unknown>;
}

const key = (init?: RequestInit) => new Headers(init?.headers).get('Idempotency-Key');

function stubFetch(handle: (url: string, init: RequestInit) => Response | Promise<Response>) {
  return vi.spyOn(globalThis, 'fetch').mockImplementation((url, init) => {
    if (typeof url !== 'string') throw new Error('Expected request URL');
    return Promise.resolve(handle(url, init ?? {}));
  });
}

function renderPage(path: string) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <MemoryRouter initialEntries={[path]}>
      <AdminContext i18nProvider={i18nProvider} queryClient={queryClient}>
        <Routes>
          <Route path="/documents/:documentId?" element={<DocumentsPage />} />
          <Route path="/complaint-reasons/:reasonId?" element={<ComplaintReasonsPage />} />
        </Routes>
      </AdminContext>
    </MemoryRouter>,
  );
}

afterEach(() => vi.restoreAllMocks());

it('reads a historical version and publishes a bilingual copy exactly once across a retry', async () => {
  const user = userEvent.setup();
  const requests: RequestInit[] = [];
  let rejectPublication: (response: Response) => void = () => undefined;
  stubFetch((url, init) => {
    if (init.method === 'POST' && url === docsPath) {
      requests.push(init);
      if (requests.length === 1)
        return new Promise((resolve) => {
          rejectPublication = resolve;
        });
      return Response.json({
        ...document,
        ...requestBody(init),
        id: 'new',
        version: 2,
      });
    }
    if (url === `${docsPath}/original`) return Response.json(document);
    if (url.startsWith(`${docsPath}?`)) return page([document]);
    throw new Error(`Unexpected request ${url}`);
  });
  renderPage('/documents');
  expect(await screen.findByText(/\(UTC\)/)).toBeInTheDocument();
  await user.click(screen.getByRole('link', { name: 'Version 1' }));
  expect(await screen.findByText(document.text_en)).toBeInTheDocument();
  expect(screen.queryByRole('textbox')).not.toBeInTheDocument();
  await user.click(screen.getByRole('button', { name: documents.fromVersion }));
  const english = screen.getByRole('textbox', { name: moderation.en });
  await user.clear(english);
  expect(screen.getByRole('button', { name: documents.review })).toBeDisabled();
  await user.type(english, 'Revised community rules');
  await user.click(screen.getByRole('button', { name: documents.review }));
  const dialog = screen.getByRole('dialog', { name: documents.reviewTitle });
  expect(within(dialog).getByText(documents.requiredImpact)).toBeInTheDocument();
  expect(within(dialog).getByText(document.text_ru)).toBeInTheDocument();
  expect(within(dialog).getByText('Revised community rules')).toBeInTheDocument();

  const publish = within(dialog).getByRole('button', { name: documents.publish });
  act(() => {
    fireEvent.click(publish);
    fireEvent.click(publish);
  });
  await waitFor(() => {
    expect(requests).toHaveLength(1);
  });
  expect(publish).toBeDisabled();
  rejectPublication(problem(503, 'unavailable', 'Publication is temporarily unavailable.'));
  expect(
    await within(dialog).findByText('Publication is temporarily unavailable.'),
  ).toBeInTheDocument();
  await user.click(publish);
  expect(await screen.findByText('Version 2 was published.')).toBeInTheDocument();
  expect(screen.getByText(document.text_en)).toBeInTheDocument();
  expect(requests).toHaveLength(2);
  expect(key(requests[0])).toBeTruthy();
  expect(key(requests[1])).toBe(key(requests[0]));
  expect(requests[1]?.body).toBe(requests[0]?.body);
  expect(requestBody(requests[1])).toEqual({
    kind: document.kind,
    text_ru: document.text_ru,
    text_en: 'Revised community rules',
  });
});

it('shows the optional consent consequences before publishing', async () => {
  const user = userEvent.setup();
  const fetch = stubFetch(() => page([]));
  renderPage('/documents');
  await user.click(screen.getByRole('combobox', { name: documents.kind }));
  await user.click(screen.getByRole('option', { name: documents.kinds.cross_border_transfer }));
  await user.click(screen.getByRole('button', { name: documents.new }));
  await user.type(screen.getByRole('textbox', { name: moderation.ru }), 'Согласие');
  await user.type(screen.getByRole('textbox', { name: moderation.en }), 'Consent');
  await user.click(screen.getByRole('button', { name: documents.review }));
  expect(screen.getByText(documents.optionalImpact)).toBeInTheDocument();
  expect(fetch.mock.calls.every(([, init]) => !init?.method)).toBe(true);
});

it('creates a reason bound to a rule clause from a later history page', async () => {
  const user = userEvent.setup();
  const requests: RequestInit[] = [];
  stubFetch((url, init) => {
    if (url === reasonsPath && init.method === 'POST') {
      requests.push(init);
      if (requests.length === 1) {
        return Response.json(
          {
            type: 'urn:problem:campus:validation_failed',
            status: 422,
            code: 'validation_failed',
            title: 'Invalid input',
            errors: [{ pointer: '#/code', detail: 'Use a lowercase code.' }],
          },
          { status: 422 },
        );
      }
      return Response.json(reason, { status: 201 });
    }
    if (url.startsWith(reasonsPath)) return page([reason]);
    if (url.includes('cursor=older')) return page([document]);
    if (url.startsWith(docsPath)) return page([{ ...document, id: 'other', version: 2 }], 'older');
    throw new Error(`Unexpected request ${url}`);
  });
  renderPage('/complaint-reasons/new');
  await user.click(await screen.findByRole('button', { name: moderation.more }));
  await screen.findByRole('option', { name: 'Version 1' });
  const code = screen.getByRole('textbox', { name: reasons.code });
  await user.type(code, 'SPAM');
  await user.type(screen.getByRole('textbox', { name: moderation.ru }), reason.name_ru);
  await user.type(screen.getByRole('textbox', { name: moderation.en }), reason.name_en);
  await user.type(screen.getByRole('textbox', { name: reasons.clause }), reason.rules_clause);
  await user.selectOptions(screen.getByRole('combobox', { name: reasons.rules }), document.id);
  await user.click(screen.getByRole('button', { name: 'Save' }));
  expect(await screen.findByText('Use a lowercase code.')).toBeInTheDocument();
  expect(screen.queryByRole('link', { name: 'Rules v1 · Clause 1.2' })).not.toBeInTheDocument();
  await user.clear(code);
  await user.type(code, reason.code);
  await user.click(screen.getByRole('button', { name: 'Save' }));

  const basis = await screen.findByRole('link', { name: 'Rules v1 · Clause 1.2' });
  expect(basis).toHaveAttribute('href', '/documents/original');
  expect(key(requests[1])).toBeTruthy();
  expect(key(requests[1])).not.toBe(key(requests[0]));
  expect(requestBody(requests[1])).toEqual({
    code: 'spam',
    name_ru: 'Спам',
    name_en: 'Spam',
    rules_document_id: 'original',
    rules_clause: '1.2',
  });
});

it('surfaces a stale reason and a denied deactivation, then retries with the same key', async () => {
  const user = userEvent.setup();
  const requests: RequestInit[] = [];
  let detailVersion = 1;
  stubFetch((url, init) => {
    if (url.startsWith(docsPath)) return page([document]);
    if (url === `${reasonsPath}/reason`) {
      if (init.method !== 'PATCH') return Response.json({ ...reason, version: detailVersion });
      requests.push(init);
      if (requests.length === 1) {
        detailVersion = 2;
        return problem(409, 'complaint_reason_version_conflict', 'The current version is 2.');
      }
      if (requests.length === 2)
        return problem(403, 'forbidden', 'The reason could not be deactivated.');
      return Response.json({ ...reason, version: 3, active: false });
    }
    if (url.startsWith(reasonsPath)) return page([{ ...reason, active: false }]);
    throw new Error(`Unexpected request ${url}`);
  });
  renderPage('/complaint-reasons/reason');
  await user.click(await screen.findByRole('button', { name: 'Save' }));
  expect(await screen.findByText('The current version is 2.')).toBeInTheDocument();
  expect(screen.getByRole('button', { name: 'Save' })).toBeDisabled();
  await user.click(screen.getByRole('button', { name: reasons.reload }));
  await waitFor(() =>
    expect(screen.queryByText('The current version is 2.')).not.toBeInTheDocument(),
  );
  await user.click(screen.getByRole('button', { name: reasons.deactivate }));
  const dialog = screen.getByRole('dialog', { name: reasons.deactivateTitle });
  const deactivate = within(dialog).getByRole('button', { name: reasons.deactivate });
  await user.click(deactivate);
  expect(
    await within(dialog).findByText('The reason could not be deactivated.'),
  ).toBeInTheDocument();
  await user.click(deactivate);
  expect(await screen.findByText(/Inactive/)).toBeInTheDocument();
  expect(requests).toHaveLength(3);
  expect(requestBody(requests[0])).toMatchObject({ version: 1 });
  expect(requestBody(requests[2])).toEqual({ version: 2, active: false });
  expect(key(requests[2])).toBe(key(requests[1]));
  expect(key(requests[2])).not.toBe(key(requests[0]));
});

it('keeps document history cursors scoped to the selected kind and retains an open draft', async () => {
  const user = userEvent.setup();
  const historyRequests: string[] = [];
  stubFetch((url) => {
    expect(url.startsWith(docsPath)).toBe(true);
    const query = new URL(url, 'https://example.invalid').searchParams;
    expect(query.get('order_by')).toBe('-version');
    const kind = query.get('kind') ?? 'missing-kind';
    const cursor = query.get('cursor');
    historyRequests.push(`${kind}:${cursor ?? 'first'}`);
    if (kind === 'privacy_policy') return page([]);
    return cursor === 'older'
      ? page([document])
      : page([{ ...document, id: 'recent', version: 2 }], 'older');
  });

  renderPage('/documents');
  const kind = screen.getByRole('combobox', { name: documents.kind });
  await user.click(await screen.findByRole('button', { name: moderation.more }));
  expect(await screen.findByRole('link', { name: 'Version 1' })).toBeVisible();
  expect(screen.getByRole('link', { name: 'Version 2' })).toBeVisible();
  expect(screen.queryByRole('button', { name: moderation.more })).not.toBeInTheDocument();

  await user.click(screen.getByRole('button', { name: documents.new }));
  expect(kind).toHaveAttribute('aria-disabled', 'true');
  await user.type(screen.getByRole('textbox', { name: moderation.en }), 'Unsaved draft');
  await user.click(screen.getByRole('button', { name: 'Cancel' }));
  await user.click(screen.getByRole('button', { name: documents.new }));
  expect(screen.getByRole('textbox', { name: moderation.en })).toHaveValue('Unsaved draft');
  await user.click(screen.getByRole('button', { name: 'Cancel' }));
  await user.click(kind);
  await user.click(screen.getByRole('option', { name: documents.kinds.privacy_policy }));
  expect(await screen.findByText(documents.empty)).toBeInTheDocument();
  expect(screen.queryByRole('link', { name: 'Version 2' })).not.toBeInTheDocument();
  expect(historyRequests).toEqual([
    'community_rules:first',
    'community_rules:older',
    'privacy_policy:first',
  ]);
});

it('appends complaint reason pages while preserving each edit and rule-chapter link', async () => {
  const user = userEvent.setup();
  const other = { ...reason, id: 'older', name_en: 'Scam', rules_clause: '3.4' };
  let respond: (response: Response) => void = () => undefined;
  stubFetch((url) => {
    const requested = new URL(url, 'https://example.invalid');
    expect(requested.pathname).toBe(reasonsPath);
    if (requested.searchParams.get('cursor') !== 'next') return page([reason], 'next');
    return new Promise<Response>((resolve) => {
      respond = resolve;
    });
  });

  renderPage('/complaint-reasons');
  const more = await screen.findByRole('button', { name: moderation.more });
  await user.click(more);
  expect(more).toBeDisabled();
  expect(screen.getByText(reason.name_en)).toBeVisible();
  respond(page([other]));
  expect(await screen.findByText(other.name_en)).toBeVisible();
  const [current, previous] = screen.getAllByRole('listitem');
  if (!current || !previous) throw new Error('Expected the first and next reason rows');
  expect(within(current).getByText(reason.name_en)).toBeVisible();
  expect(within(current).getByRole('link', { name: 'Edit' })).toHaveAttribute(
    'href',
    '/complaint-reasons/reason',
  );
  expect(within(previous).getByRole('link', { name: 'Edit' })).toHaveAttribute(
    'href',
    '/complaint-reasons/older',
  );
  expect(within(previous).getByRole('link', { name: 'Rules v1 · Clause 3.4' })).toHaveAttribute(
    'href',
    '/documents/original',
  );
  expect(screen.queryByRole('button', { name: moderation.more })).not.toBeInTheDocument();
});
