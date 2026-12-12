import { QueryClient } from '@tanstack/react-query';
import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import type { RoleAssignment, UserCard } from '../../api/users';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { UsersPage } from './UsersPage';

vi.mock('../../providers', async () => {
  const { createHttpClient } = await import('../../providers/httpClient');
  return {
    httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }),
    authProvider: { checkAuth: () => Promise.resolve() },
  };
});

const { users, moderation } = en.app;
const actor = '01900000-0000-7000-8000-000000000001';
const subject = '01900000-0000-7000-8000-000000000002';
const dorm = '01900000-0000-7000-8000-000000000003';
const faculty = '01900000-0000-7000-8000-000000000004';
const base = '/api/v1/admin/users';
const details = `${base}/${subject}`;
const date = '2026-12-03T12:00:00Z';
const page = <T,>(items: T[], next_page: string | null = null) => ({ items, next_page });
const card: UserCard = {
  profile: {
    id: subject,
    first_name: 'Ada',
    last_name: 'Student',
    email: 'ada@campus.edu',
    account_type: 'student',
    city_id: null,
    dormitory_id: dorm,
    faculty_id: faculty,
    dormitory_affiliation: 'confirmed',
    faculty_affiliation: 'claimed',
    course: 2,
    profile_complete: true,
  },
  skills: { can: [], wants: [] },
  photo: null,
  roles: [],
  interactions: page([]),
  complaints: page([]),
  blocks: page([]),
};
const headman: RoleAssignment = {
  id: 'headman-role',
  user_id: subject,
  role: 'headman',
  dormitory_id: dorm,
  faculty_id: null,
  created_at: date,
};
const administrator: RoleAssignment = {
  ...headman,
  id: 'admin-role',
  dormitory_id: null,
  role: 'administrator',
};
function problem(status: number, code: string, detail: string) {
  return Response.json(
    { status, code, detail, title: detail, type: `urn:problem:campus:${code}` },
    { status },
  );
}
function stubFetch(handle: (url: URL, init: RequestInit) => Response) {
  return vi.spyOn(globalThis, 'fetch').mockImplementation((url, init) => {
    if (typeof url !== 'string') throw new Error('Expected request URL');
    return Promise.resolve(handle(new URL(url, window.location.href), init ?? {}));
  });
}
const idempotencyKey = (request?: RequestInit) =>
  new Headers(request?.headers).get('Idempotency-Key');

function renderPage(path = `/users/${subject}`) {
  const authProvider = {
    login: () => Promise.resolve(),
    logout: () => Promise.resolve(),
    checkAuth: () => Promise.resolve(),
    checkError: () => Promise.resolve(),
    getPermissions: () => Promise.resolve(['administrator']),
    getIdentity: () => Promise.resolve({ id: actor }),
  };
  render(
    <MemoryRouter initialEntries={[path]}>
      <AdminContext
        i18nProvider={i18nProvider}
        authProvider={authProvider}
        queryClient={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
      >
        <Routes>
          <Route path="/users/:userId?" element={<UsersPage />} />
        </Routes>
      </AdminContext>
    </MemoryRouter>,
  );
}

async function fillRecovery(user: ReturnType<typeof userEvent.setup>, email = 'new@campus.edu') {
  await user.type(await screen.findByRole('textbox', { name: users.newEmail }), email);
  await user.click(screen.getByRole('combobox', { name: users.document }));
  await user.click(screen.getByRole('option', { name: users.documents.student_id }));
}

afterEach(() => vi.restoreAllMocks());

it('keeps the search and cursor when returning from a card with independently paged histories', async () => {
  const user = userEvent.setup();
  const student = { ...card.profile, last_name: 'Researcher' };
  const block = {
    decision_id: 'second-block',
    created_at: date,
    ends_at: null,
    lifted_at: null,
    active: true,
  };
  const complaint = {
    id: 'current-case',
    target_type: 'profile',
    status: 'open',
    opened_at: date,
    is_reporter: true,
    is_subject: false,
  } as const;
  stubFetch((url) => {
    if (url.pathname === base) {
      const q = url.searchParams.get('q');
      const cursor = url.searchParams.get('cursor');
      if (!q) return Response.json(page([]));
      expect(q).toBe('Ada +');
      return cursor === 'next-user'
        ? Response.json(page([student]))
        : Response.json(page([{ ...student, id: actor, last_name: 'Staff' }], 'next-user'));
    }
    if (url.pathname === details) {
      expect([...url.searchParams.keys()].every((key) => key === 'blocks_cursor')).toBe(true);
      return Response.json({
        ...card,
        complaints: page([complaint]),
        blocks:
          url.searchParams.get('blocks_cursor') === 'next-block'
            ? page([block])
            : page([{ ...block, decision_id: 'first-block' }], 'next-block'),
      });
    }
    throw new Error(`Unexpected URL ${url}`);
  });
  renderPage('/users');
  await user.type(await screen.findByRole('textbox', { name: users.search }), 'Ada +');
  await user.click(screen.getByRole('button', { name: users.find }));
  expect(await screen.findByRole('link', { name: 'Ada Staff' })).toBeInTheDocument();
  await user.click(screen.getByRole('button', { name: moderation.more }));
  await user.click(await screen.findByRole('link', { name: 'Ada Researcher' }));
  expect(await screen.findByText(/first-block/)).toHaveTextContent('(UTC)');
  await user.click(screen.getByRole('button', { name: 'Go to next page' }));
  expect(await screen.findByText(/second-block/)).toBeInTheDocument();
  expect(screen.getByText(/current-case/)).toBeInTheDocument();
  await user.click(screen.getByRole('button', { name: 'Go to previous page' }));
  expect(await screen.findByText(/first-block/)).toBeInTheDocument();
  await user.click(screen.getByRole('link', { name: users.back }));
  expect(await screen.findByRole('link', { name: 'Ada Researcher' })).toBeInTheDocument();
  expect(screen.getByRole('textbox', { name: users.search })).toHaveValue('Ada +');
});

it('limits headman scope, reuses the assignment key on retry, and reloads a stale revocation', async () => {
  const user = userEvent.setup();
  let roleList: RoleAssignment[] = [];
  const posts: RequestInit[] = [];
  const deletes: RequestInit[] = [];
  stubFetch((url, init) => {
    if (url.pathname === details) return Response.json({ ...card, roles: roleList });
    if (url.pathname === `${details}/roles` && init.method === 'POST') {
      posts.push(init);
      if (posts.length === 1) return problem(503, 'unavailable', 'Temporarily unavailable.');
      roleList = [headman];
      return Response.json(headman, { status: 201 });
    }
    if (url.pathname === `${details}/roles/${headman.id}` && init.method === 'DELETE') {
      deletes.push(init);
      roleList = [];
      return problem(404, 'role_assignment_not_found', 'This assignment has already been removed.');
    }
    throw new Error(`Unexpected URL ${url}`);
  });
  renderPage();
  await user.click(await screen.findByRole('combobox', { name: /Role/ }));
  await user.click(screen.getByRole('option', { name: users.roles.headman }));
  const assign = screen.getByRole('button', { name: users.assign });
  expect(assign).toBeDisabled();
  await user.click(screen.getByRole('combobox', { name: /Area/ }));
  expect(screen.queryByRole('option', { name: /Faculty/ })).not.toBeInTheDocument();
  await user.click(screen.getByRole('option', { name: /Dormitory/ }));
  await user.click(assign);
  expect(await screen.findByText('Temporarily unavailable.')).toBeInTheDocument();
  await user.click(assign);
  expect(await screen.findByText(users.assigned)).toBeInTheDocument();
  expect(posts).toHaveLength(2);
  expect(posts[0]?.body).toBe(JSON.stringify({ role: 'headman', dormitory_id: dorm }));
  expect(posts[1]?.body).toBe(posts[0]?.body);
  expect(idempotencyKey(posts[0])).toBeTruthy();
  expect(idempotencyKey(posts[1])).toBe(idempotencyKey(posts[0]));

  await user.click(await screen.findByRole('button', { name: users.revoke }));
  const dialog = await screen.findByRole('dialog', { name: users.confirmRevoke });
  await user.click(within(dialog).getByRole('button', { name: users.revoke }));
  expect(await screen.findByText('This assignment has already been removed.')).toBeInTheDocument();
  expect(await screen.findByText(users.noRoles)).toBeInTheDocument();
  expect(screen.queryByText(users.revoked)).not.toBeInTheDocument();
  expect(idempotencyKey(deletes[0])).toBeTruthy();
});

it.each(['alumni', 'former_employee'] as const)(
  'explains why roles cannot be assigned to %s',
  async (account_type) => {
    const fetch = stubFetch(() =>
      Response.json({ ...card, profile: { ...card.profile, account_type } }),
    );
    renderPage();
    expect(await screen.findByText(users.accountIneligible)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: users.assign })).not.toBeInTheDocument();
    expect(fetch.mock.calls.every(([, init]) => !init?.method)).toBe(true);
  },
);

it('shows a last-administrator rejection and keeps the current role', async () => {
  const user = userEvent.setup();
  const fetch = stubFetch((url, init) => {
    if (init.method === 'DELETE')
      return problem(409, 'last_administrator', 'The last administrator must remain.');
    expect(url.pathname).toBe(details);
    return Response.json({ ...card, roles: [administrator] });
  });
  renderPage();
  await user.click(await screen.findByRole('button', { name: users.revoke }));
  await user.click(
    within(await screen.findByRole('dialog')).getByRole('button', { name: users.revoke }),
  );
  expect(await screen.findByText('The last administrator must remain.')).toBeInTheDocument();
  expect(screen.getByText('Administrator · University-wide')).toBeInTheDocument();
  expect(screen.queryByText(users.revoked)).not.toBeInTheDocument();
  expect(fetch.mock.calls.filter(([, init]) => !init?.method)).toHaveLength(2);
});

it('does not offer recovery when viewing the signed-in administrator', async () => {
  const fetch = stubFetch(() =>
    Response.json({ ...card, profile: { ...card.profile, id: actor } }),
  );
  renderPage(`/users/${actor}`);
  expect(await screen.findByText(users.selfRecovery)).toBeInTheDocument();
  expect(screen.queryByRole('button', { name: users.recover })).not.toBeInTheDocument();
  expect(fetch.mock.calls.every(([, init]) => !init?.method)).toBe(true);
});

it('requires in-person confirmation and shows an updated profile only after successful recovery', async () => {
  const user = userEvent.setup();
  let email = card.profile.email;
  const requests: RequestInit[] = [];
  stubFetch((url, init) => {
    if (url.pathname === details)
      return Response.json({ ...card, profile: { ...card.profile, email } });
    if (url.pathname === `${details}/login-recovery`) {
      expect(init.method).toBe('POST');
      requests.push(init);
      if (requests.length === 1)
        return problem(422, 'email_domain_invalid', 'Use a permitted university domain.');
      email = 'new@campus.edu';
      return new Response(null, { status: 204 });
    }
    throw new Error(`Unexpected URL ${url}`);
  });
  renderPage();
  await fillRecovery(user, 'new@example.com');
  const recover = screen.getByRole('button', { name: users.recover });
  expect(recover).toBeDisabled();
  expect(screen.queryByRole('textbox', { name: /document/i })).not.toBeInTheDocument();
  await user.click(screen.getByRole('checkbox', { name: users.inPerson }));
  await user.click(recover);
  expect(await screen.findByText('Use a permitted university domain.')).toBeInTheDocument();
  expect(screen.getByText('Primary email: ada@campus.edu')).toBeInTheDocument();
  expect(screen.queryByText(/Sign-in recovered with/)).not.toBeInTheDocument();
  const next = screen.getByRole('textbox', { name: users.newEmail });
  await user.clear(next);
  await user.type(next, 'new@campus.edu');
  await user.click(recover);
  expect(await screen.findByText(/Sign-in recovered with new@campus.edu/)).toHaveTextContent(
    'device keys have been revoked',
  );
  expect(await screen.findByText('Primary email: new@campus.edu')).toBeInTheDocument();
  expect(requests[1]?.body).toBe(
    JSON.stringify({
      replaced_email: card.profile.email,
      new_email: 'new@campus.edu',
      document_type: 'student_id',
    }),
  );
  expect(idempotencyKey(requests[1])).toBeTruthy();
  expect(idempotencyKey(requests[1])).not.toBe(idempotencyKey(requests[0]));
  await waitFor(() => expect(recover).toBeDisabled());
});

it.each(['moderator', 'administrator'] as const)(
  'assigns %s to an employee without an area',
  async (role) => {
    const user = userEvent.setup();
    const requests: RequestInit[] = [];
    const assignment = { ...administrator, role };
    stubFetch((url, init) => {
      if (url.pathname === details) {
        return Response.json({
          ...card,
          profile: { ...card.profile, account_type: 'employee' },
          roles: requests.length ? [assignment] : [],
        });
      }
      expect(url.pathname).toBe(`${details}/roles`);
      expect(init.method).toBe('POST');
      requests.push(init);
      return Response.json(assignment, { status: 201 });
    });
    renderPage();
    await user.click(await screen.findByRole('combobox', { name: /Role/ }));
    expect(screen.queryByRole('option', { name: users.roles.headman })).not.toBeInTheDocument();
    await user.click(screen.getByRole('option', { name: users.roles[role] }));
    expect(screen.queryByRole('combobox', { name: /Area/ })).not.toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: users.assign }));
    expect(await screen.findByText(`${users.roles[role]} · University-wide`)).toBeInTheDocument();
    expect(requests[0]?.body).toBe(JSON.stringify({ role }));
  },
);

it('keeps interaction, complaint, and block histories independent with distinct summaries', async () => {
  const user = userEvent.setup();
  const interaction: UserCard['interactions']['items'][number] = {
    id: 'interaction-initial',
    listing_id: 'listing-first',
    listing_type: 'purchase',
    is_listing_author: true,
    status: 'accepted',
    stage: 'paid',
    created_at: date,
  };
  const complaint: UserCard['complaints']['items'][number] = {
    id: 'complaint-initial',
    target_type: 'listing',
    status: 'open',
    opened_at: date,
    is_reporter: true,
    is_subject: false,
  };
  const hydrated: UserCard = {
    ...card,
    interactions: page([interaction], 'i+2'),
    complaints: page([complaint], 'c/2'),
    blocks: page([
      {
        decision_id: 'block-lifted',
        created_at: date,
        ends_at: '2026-12-04T12:00:00Z',
        lifted_at: '2026-12-03T18:00:00Z',
        active: false,
      },
    ]),
  };
  const requests: Record<string, string>[] = [];
  stubFetch((url) => {
    expect(url.pathname).toBe(details);
    const parameters = Object.fromEntries(url.searchParams);
    requests.push(parameters);
    if (parameters.cursor === 'i+2') {
      return Response.json({
        ...card,
        interactions: page([
          {
            ...interaction,
            id: 'interaction-second',
            listing_type: 'future-type',
            is_listing_author: false,
            stage: null,
          },
        ]),
      });
    }
    if (parameters.complaints_cursor === 'c/2') {
      return Response.json({
        ...card,
        complaints: page([
          { ...complaint, id: 'complaint-second', is_subject: true, is_reporter: false },
        ]),
      });
    }
    return Response.json(hydrated);
  });

  const history = async (name: string) => {
    const heading = await screen.findByRole('heading', { name });
    if (!heading.parentElement) throw new Error('Missing history group');
    return within(heading.parentElement);
  };
  renderPage();
  const interactions = await history(users.interactions);
  const complaints = await history(users.complaints);
  const blocks = await history(users.blocks);
  expect(interactions.getByText('Group purchase · Accepted')).toBeVisible();
  expect(interactions.getByText(/interaction-initial/)).toHaveTextContent('Listing author · Paid');
  expect(complaints.getByText(/complaint-initial/)).toHaveTextContent('Reporter');
  expect(blocks.getByText(users.blockInactive)).toBeVisible();
  expect(blocks.getByText(/block-lifted/)).toHaveTextContent(/Ends .*Lifted .*block-lifted/);

  await user.click(interactions.getByRole('button', { name: 'Go to next page' }));
  expect(await interactions.findByText('future-type · Accepted')).toBeVisible();
  const row = interactions.getByText(/interaction-second/);
  expect(row).toHaveTextContent('Participant · Listing ID: listing-first');
  expect(row).not.toHaveTextContent('Paid');
  expect(complaints.getByText(/complaint-initial/)).toBeVisible();
  await user.click(complaints.getByRole('button', { name: 'Go to next page' }));
  expect(await complaints.findByText(/complaint-second/)).toHaveTextContent('Subject of complaint');
  expect(interactions.getByText(/interaction-second/)).toBeVisible();
  expect(blocks.getByText(/block-lifted/)).toBeVisible();
  expect(requests).toEqual([{}, { cursor: 'i+2' }, { complaints_cursor: 'c/2' }]);
});
