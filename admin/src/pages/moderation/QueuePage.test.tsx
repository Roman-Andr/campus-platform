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

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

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

const dispute = {
  id: 'dispute-1',
  kind: 'payment',
  status: 'open',
  listing_id: 'listing-1',
  interaction_id: 'interaction-1',
  opened_at: date,
  event_at: date,
  overdue: false,
  version: 1,
  statement: 'Payment statement',
  participants: ['participant', 'organizer'],
  marks: [],
  payment: { status: 'disputed', claimed_at: date },
  attachment_file_ids: ['attachment-1'],
  history: [
    { id: 'history-1', action: 'payment_claimed', created_at: date, status: 'accepted' },
    {
      id: 'history-2',
      action: 'dispute_opened',
      created_at: date,
      previous_status: 'pending',
      status: 'accepted',
      actor_id: 'participant',
      reason: 'Case opened',
      via_assistant: true,
      offline_qr: true,
    },
  ],
};

it('pages the interaction chat and opens only evidence attached to the dispute or its messages', async () => {
  const user = userEvent.setup();
  const disputePath = `${api}/disputes/dispute-1`;
  const chat = `${disputePath}/chat/messages`;
  const firstMessage = `${chat}/chat-1/newest`;
  let caseDetail = dispute;
  const fetch = fetchWith((url, init) => {
    if (url === disputePath) return Response.json(caseDetail);
    if (url === `${disputePath}/decision`) {
      if (typeof init.body !== 'string') throw new Error('Expected dispute decision JSON');
      expect(JSON.parse(init.body)).toEqual({
        version: 1,
        action: 'reject_payment',
        reason: 'Payment could not be verified',
      });
      const resolved = {
        ...dispute,
        status: 'resolved',
        action: 'reject_payment',
        resolution: 'Payment could not be verified',
        resolved_at: date,
        version: 2,
      };
      caseDetail = resolved;
      return Response.json(resolved);
    }
    if (url === `${disputePath}/attachments/attachment-1`) {
      return Response.json({
        id: 'attachment-1',
        url: 'https://evidence.example/photo',
        preview_url: 'https://evidence.example/preview',
        expires_at: date,
      });
    }
    if (url === chat)
      return Response.json({
        items: [
          {
            id: 'newest',
            chat_id: 'chat-1',
            sender_id: 'organizer',
            created_at: date,
            text: 'Newest case message',
          },
        ],
        next_page: 'older',
      });
    if (url === `${chat}?cursor=older`)
      return Response.json({
        items: [
          {
            id: 'older',
            chat_id: 'chat-1',
            sender_id: 'participant',
            created_at: date,
            text: 'Older case message',
          },
        ],
        next_page: null,
      });
    if (url === firstMessage) return Response.json({ photo_ids: ['photo-1'] });
    if (url === `${firstMessage}/photos/photo-1`) {
      expect(new Headers(init.headers).get('Accept')).toContain('image/jpeg');
      return new Response(new Uint8Array([255, 216, 255, 217]), {
        headers: { 'Content-Type': 'image/jpeg' },
      });
    }
    if (url === `${chat}/chat-1/older`) return Response.json({ photo_ids: [] });
    throw new Error(`Unexpected URL ${url}`);
  });
  const createObjectURL = vi.fn(() => 'blob:case-photo');
  const revokeObjectURL = vi.fn();
  vi.stubGlobal(
    'URL',
    class extends URL {
      static override createObjectURL = createObjectURL;
      static override revokeObjectURL = revokeObjectURL;
    },
  );
  open('/dispute/dispute-1');

  expect(await screen.findByText(queue.history)).toBeInTheDocument();
  expect(screen.getByText(queue.offlineQr)).toBeInTheDocument();
  expect(screen.getByText(queue.viaAssistant)).toBeInTheDocument();
  expect(fetch).toHaveBeenCalledTimes(1);
  await user.click(screen.getByRole('button', { name: queue.interactionChat }));
  expect(await screen.findByText('Newest case message')).toBeInTheDocument();
  await user.click(screen.getByRole('button', { name: en.app.moderation.more }));
  expect(await screen.findByText('Older case message')).toBeInTheDocument();
  const [latestPhotos, olderPhotos] = screen.getAllByRole('button', { name: queue.photos });
  if (!latestPhotos || !olderPhotos) throw new Error('Expected both messages');
  await user.click(olderPhotos);
  expect(await screen.findByText(queue.noPhotos)).toBeInTheDocument();
  await user.click(latestPhotos);
  const message = screen.getByText('Newest case message').parentElement;
  if (!message) throw new Error('Expected the message card');
  await user.click(await within(message).findByRole('button', { name: 'View photo 1' }));
  await waitFor(() => {
    expect(createObjectURL).toHaveBeenCalledWith(expect.objectContaining({ type: 'image/jpeg' }));
  });
  await user.click(screen.getByRole('button', { name: `Hide: ${queue.interactionChat}` }));
  expect(revokeObjectURL).toHaveBeenCalledWith('blob:case-photo');
  await user.click(screen.getByRole('button', { name: 'View photo 1' }));
  expect(await screen.findByRole('link', { name: queue.fullPhoto })).toHaveAttribute(
    'href',
    'https://evidence.example/photo',
  );
  await user.click(screen.getByRole('combobox', { name: queue.decision }));
  expect(screen.queryByRole('option', { name: queue.actions.keep })).not.toBeInTheDocument();
  await user.click(screen.getByRole('option', { name: queue.actions.reject_payment }));
  await user.type(
    screen.getByRole('textbox', { name: queue.justification }),
    'Payment could not be verified',
  );
  await user.click(screen.getByRole('button', { name: queue.submit }));
  expect(await screen.findByText(queue.saved)).toBeInTheDocument();
  expect(screen.queryByRole('button', { name: queue.interactionChat })).not.toBeInTheDocument();
});

it('submits only a case-valid replacement decision when upholding a dispute appeal', async () => {
  const user = userEvent.setup();
  const appealPath = `${api}/appeals/appeal-1`;
  const appeal = {
    id: 'appeal-1',
    appellant_id: 'participant',
    source_actor_id: 'other-reviewer',
    source_occurred_at: date,
    source_reason: 'Original reasoning',
    decision_id: 'decision-1',
    source_object_id: dispute.id,
    target: 'dispute_resolution',
    created_at: date,
    reason: 'The payment arrived.',
    outcome: null,
  };
  let detail: Omit<typeof appeal, 'outcome'> & { outcome: 'upheld' | null } = appeal;
  const fetch = fetchWith((url, init) => {
    if (url === appealPath) return Response.json(detail);
    if (url === `${api}/disputes/${dispute.id}`)
      return Response.json({
        ...dispute,
        status: 'resolved',
        action: 'reject_payment',
        resolved_at: date,
      });
    if (url === `${appealPath}/decision`) {
      expect(init.method).toBe('POST');
      expect(new Headers(init.headers).get('Idempotency-Key')).toBeTruthy();
      if (typeof init.body !== 'string') throw new Error('Expected appeal decision JSON');
      expect(JSON.parse(init.body)).toEqual({
        outcome: 'upheld',
        dispute_action: 'confirm_payment',
        reason: 'Payment verified',
      });
      detail = { ...appeal, outcome: 'upheld' };
      return Response.json(detail);
    }
    throw new Error(`Unexpected URL ${url}`);
  });
  open('/appeal/appeal-1');
  const decision = await screen.findByRole('combobox', { name: queue.decision });
  await waitFor(() => {
    expect(decision).not.toHaveAttribute('aria-disabled', 'true');
  });
  await user.click(decision);
  await user.click(screen.getByRole('option', { name: queue.actions.upheld }));
  await user.type(screen.getByRole('textbox', { name: queue.justification }), 'Payment verified');
  const save = screen.getByRole('button', { name: queue.submit });
  expect(save).toBeDisabled();
  await user.click(screen.getByRole('combobox', { name: queue.replacement }));
  expect(
    screen.queryByRole('option', { name: queue.actions.reject_payment }),
  ).not.toBeInTheDocument();
  await user.click(screen.getByRole('option', { name: queue.actions.confirm_payment }));
  await user.click(save);
  expect(await screen.findByText(queue.final)).toBeInTheDocument();
  expect(screen.queryByRole('button', { name: queue.submit })).not.toBeInTheDocument();
  expect(fetch.mock.calls.filter(([url]) => url === `${appealPath}/decision`)).toHaveLength(1);
});

it('reduces a points transfer in half-point increments', async () => {
  const user = userEvent.setup();
  const path = `${api}/disputes/dispute-1`;
  let reviewed = false;
  fetchWith((url, init) => {
    if (url === `${path}/decision`) {
      if (typeof init.body !== 'string') throw new Error('Expected dispute decision JSON');
      expect(JSON.parse(init.body)).toEqual({
        action: 'reduce_points',
        reason: 'The offered amount was incorrect',
        reduction_units: 3,
        version: 1,
      });
      expect(new Headers(init.headers).get('Idempotency-Key')).toBeTruthy();
      reviewed = true;
    } else {
      expect(url).toBe(path);
    }
    return Response.json({
      ...dispute,
      kind: 'points',
      payment: null,
      points_transfer_units: 4,
      status: reviewed ? 'resolved' : 'open',
      action: reviewed ? 'reduce_points' : null,
    });
  });
  open('/dispute/dispute-1', ['moderator']);
  expect(await screen.findByText(queue.pointsOriginal, { exact: false })).toBeInTheDocument();
  await user.click(screen.getByRole('combobox', { name: queue.decision }));
  expect(screen.getByRole('option', { name: queue.actions.keep })).toBeInTheDocument();
  expect(screen.getByRole('option', { name: queue.actions.cancel_points })).toBeInTheDocument();
  await user.click(screen.getByRole('option', { name: queue.actions.reduce_points }));
  await user.type(
    screen.getByRole('textbox', { name: queue.justification }),
    'The offered amount was incorrect',
  );
  const reduction = screen.getByRole('textbox', { name: queue.pointsReduction });
  const submit = screen.getByRole('button', { name: queue.submit });
  await user.type(reduction, '2.5');
  expect(submit).toBeDisabled();
  await user.clear(reduction);
  await user.type(reduction, '1.5');
  await user.click(submit);
  expect(await screen.findByText(queue.saved)).toBeInTheDocument();
});
