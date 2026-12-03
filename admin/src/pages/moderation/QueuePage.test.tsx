import { QueryClient } from '@tanstack/react-query';
import { act, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { ModerationQueueRoute } from './QueuePage';

vi.mock('../../providers', async () => {
  const { createHttpClient } = await import('../../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});

const { queue } = en.app;
const api = '/api/v1/admin';
const cases = `${api}/complaint-cases`;
const date = '2026-12-01T12:00:00Z';
const detail = {
  id: 'case-1',
  status: 'open',
  target_type: 'message',
  target_id: 'message-1',
  author_id: 'moderator',
  opened_at: date,
  deadline_at: '2026-12-04T12:00:00Z',
  overdue: true,
  priority: false,
  version: 1,
  complaints: [
    {
      id: 'report-1',
      reporter_id: 'participant',
      reason_name_en: 'Harassment',
      rules_clause: '1.2',
      created_at: date,
    },
  ],
};
const problem = (status: number, code: string, message: string) =>
  Response.json({ type: 'about:blank', status, code, title: message, detail: message }, { status });

function fetchWith(handler: (url: string, request: RequestInit) => Response | Promise<Response>) {
  return vi.spyOn(globalThis, 'fetch').mockImplementation(async (url, init) => {
    if (typeof url !== 'string') throw new Error('Expected a URL');
    return handler(url, init ?? {});
  });
}

function open(path: string, permissions = ['moderator']) {
  const authProvider = {
    getPermissions: () => Promise.resolve(permissions),
    getIdentity: () => Promise.resolve({ id: 'moderator' }),
    login: () => Promise.resolve(),
    logout: () => Promise.resolve(),
    checkAuth: () => Promise.resolve(),
    checkError: () => Promise.resolve(),
  };
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <MemoryRouter initialEntries={[`/moderation-queue${path}`]}>
      <AdminContext
        i18nProvider={i18nProvider}
        authProvider={authProvider}
        queryClient={queryClient}
      >
        <Routes>
          <Route path="/moderation-queue/:kind?/:caseId?" element={<ModerationQueueRoute />} />
        </Routes>
      </AdminContext>
    </MemoryRouter>,
  );
}

async function fillDecision(user: ReturnType<typeof userEvent.setup>) {
  await user.click(await screen.findByRole('combobox', { name: queue.decision }));
  await user.click(screen.getByRole('option', { name: queue.actions.uphold }));
  const save = screen.getByRole('button', { name: queue.submit });
  expect(save).toBeDisabled();
  await user.type(screen.getByRole('textbox', { name: queue.justification }), 'Evidence confirmed');
  return save;
}

afterEach(() => vi.restoreAllMocks());

it('merges cursor pages with auto-hidden cases first and uses server deadlines in UTC', async () => {
  const user = userEvent.setup();
  const queued = Array.from({ length: 20 }, (_, index) => ({
    ...detail,
    id: `complaint-${String(index).padStart(2, '0')}`,
  }));
  const autoHidden = {
    ...detail,
    id: 'hidden-1',
    priority: true,
    auto_hidden_at: date,
    deadline_at: '2026-12-02T12:00:00Z',
  };
  const fetch = fetchWith((url) => {
    if (url.startsWith(`${cases}?`)) {
      return url.includes('cursor=complaints-next')
        ? Response.json({ items: [queued[19]], next_page: null })
        : Response.json({
            items: [autoHidden, ...queued.slice(0, 19)],
            next_page: 'complaints-next',
          });
    }
    if (url.startsWith(`${api}/disputes?`)) {
      expect(url).toContain('status=open');
      return Response.json({
        items: [
          {
            ...detail,
            target_type: undefined,
            kind: 'payment',
            id: 'dispute-1',
            opened_at: '2026-11-30T12:00:00Z',
            deadline_at: date,
          },
        ],
        next_page: null,
      });
    }
    if (url.startsWith(`${api}/appeals?`)) return Response.json({ items: [], next_page: null });
    throw new Error(`Unexpected URL ${url}`);
  });
  open('', ['administrator']);

  const table = await screen.findByRole('table', { name: queue.title });
  const [, first, second] = within(table).getAllByRole('row');
  expect(first).toHaveTextContent(queue.values.autoHidden);
  expect(first).toHaveTextContent('Target: 24 h');
  expect(first).toHaveTextContent(queue.overdue);
  expect(first).toHaveTextContent('(UTC)');
  expect(second).toHaveTextContent(queue.values.dispute);
  expect(within(table).getAllByRole('link')).toHaveLength(20);
  await user.click(screen.getByRole('button', { name: en.app.moderation.more }));
  await waitFor(() => {
    expect(within(table).getAllByRole('link')).toHaveLength(22);
  });
  expect(
    fetch.mock.calls.filter(
      ([url]) => typeof url === 'string' && url.includes('cursor=complaints-next'),
    ),
  ).toHaveLength(1);
});

it.each([{ permissions: [] }, { permissions: ['headman'] }])(
  'blocks unauthorized deep links before requesting a case ($permissions)',
  async ({ permissions }) => {
    const fetch = fetchWith(() => {
      throw new Error('Unauthorized fetch');
    });
    open('/complaint/case-1', permissions);
    expect(await screen.findByRole('alert')).toHaveTextContent(en.app.moderation.forbidden);
    expect(fetch).not.toHaveBeenCalled();
  },
);

it('loads only complaint snapshots, handles a lost response and saves with one operation key', async () => {
  const user = userEvent.setup();
  let getDetail = detail;
  const attempts: RequestInit[] = [];
  let loseResponse: ((error: Error) => void) | undefined;
  const pendingResponse = new Promise<Response>((_, reject) => {
    loseResponse = reject;
  });
  const evidencePath = `${cases}/case-1/complaints/report-1/messages`;
  const fetch = fetchWith((url, init) => {
    if (url === `${cases}/case-1`) return Response.json(getDetail);
    if (url === evidencePath)
      return Response.json({
        items: [
          {
            message_id: 'message-1',
            chat_id: 'chat-1',
            text: 'Retained snapshot',
            sender_id: 'author',
            message_created_at: date,
          },
        ],
      });
    if (url === `${cases}/case-1/decision`) {
      attempts.push(init);
      if (attempts.length === 1) {
        getDetail = { ...detail, status: 'upheld', version: 2 };
        return pendingResponse;
      }
      if (attempts.length === 2) throw new TypeError('Still offline');
      return Response.json(getDetail);
    }
    throw new Error(`Unexpected URL ${url}`);
  });
  open('/complaint/case-1');

  expect(await screen.findByText(queue.ownCase)).toBeInTheDocument();
  expect(fetch).toHaveBeenCalledTimes(1);
  await user.click(screen.getByRole('button', { name: queue.attachedMessages }));
  expect(await screen.findByText('Retained snapshot')).toBeInTheDocument();
  const save = await fillDecision(user);
  act(() => {
    fireEvent.click(save);
    fireEvent.click(save);
  });
  await waitFor(() => {
    expect(attempts).toHaveLength(1);
  });
  loseResponse?.(new TypeError('Connection lost'));
  expect(await screen.findByText(en.app.moderation.failed)).toBeInTheDocument();
  await user.click(save);
  expect(await screen.findByText(queue.saved)).toBeInTheDocument();
  expect(screen.queryByText(queue.overdue)).not.toBeInTheDocument();
  expect(screen.queryByText('Retained snapshot')).not.toBeInTheDocument();
  expect(screen.queryByRole('button', { name: queue.submit })).not.toBeInTheDocument();
  expect(attempts).toHaveLength(3);
  expect(
    new Set(attempts.map((init) => new Headers(init.headers).get('Idempotency-Key'))).size,
  ).toBe(1);
  const body = attempts[0]?.body;
  if (typeof body !== 'string') throw new Error('Expected a JSON request body');
  expect(JSON.parse(body)).toEqual({
    version: 1,
    decision: 'uphold',
    reason: 'Evidence confirmed',
  });
});

it('shows server rejection and reloads a stale decision without submitting on the new version', async () => {
  const user = userEvent.setup();
  let getDetail = detail;
  let attempts = 0;
  fetchWith((url) => {
    if (url === `${cases}/case-1`) return Response.json(getDetail);
    if (url === `${cases}/case-1/decision`) {
      attempts++;
      if (attempts === 1) return problem(403, 'forbidden', 'The server denied this decision.');
      getDetail = { ...detail, version: 2, status: 'dismissed' };
      return problem(409, 'complaint_case_version_conflict', 'Version changed.');
    }
    throw new Error(`Unexpected URL ${url}`);
  });
  open('/complaint/case-1');
  const save = await fillDecision(user);
  await user.click(save);
  expect(await screen.findByText('The server denied this decision.')).toBeInTheDocument();
  await user.click(save);
  expect(await screen.findByText(queue.conflict)).toBeInTheDocument();
  expect(screen.getByText(queue.values.dismissed)).toBeInTheDocument();
  expect(screen.queryByRole('button', { name: queue.submit })).not.toBeInTheDocument();
  expect(attempts).toBe(2);
});

it.each([false, true])(
  'prevents the original reviewer from deciding an appeal (closed: %s)',
  async (closed) => {
    fetchWith((url) => {
      expect(url).toBe(`${api}/appeals/appeal-1`);
      return Response.json({
        id: 'appeal-1',
        appellant_id: 'participant',
        source_actor_id: 'moderator',
        created_at: date,
        source_occurred_at: date,
        target: 'content_hide',
        reason: 'Appeal statement',
        outcome: closed ? 'upheld' : null,
      });
    });
    open('/appeal/appeal-1', ['administrator']);
    expect(await screen.findByText(closed ? queue.final : queue.recused)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: queue.submit })).not.toBeInTheDocument();
  },
);
