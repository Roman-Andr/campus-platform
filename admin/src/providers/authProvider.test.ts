import { createPanelAuth } from './authProvider';

const lifetimeMs = 12 * 60 * 60 * 1_000;
const idleMs = 30 * 60 * 1_000;
const setup = () =>
  createPanelAuth({ apiUrl: '/api/v1', getLocale: () => 'en', lifetimeMs, idleMs });
const fetchMock = vi.fn<typeof fetch>();
const staff = (role = 'administrator') => ({
  id: 'staff',
  first_name: 'A',
  last_name: 'Staff',
  roles: [{ role }],
});
const credentials = (access = 'a1') => ({
  access_token: access,
  expires_in: 900,
  user: staff(),
});
const json = (body: unknown, status = 200) => Response.json(body, { status });
const passed = () => json({ enrolled: true, passed: true });
const problem = (status: number, code: string) =>
  json({ type: 'urn:problem:campus:' + code, title: code, status, code }, status);
const callHeaders = (index: number) => new Headers(fetchMock.mock.calls[index]?.[1]?.headers);

function signedInDevice(): string {
  const body = fetchMock.mock.calls[0]?.[1]?.body;
  if (typeof body !== 'string') throw new Error('Expected a JSON sign-in request');
  return (JSON.parse(body) as { device_id: string }).device_id;
}

const live = async () => {
  const auth = setup();
  fetchMock
    .mockResolvedValueOnce(json(credentials()))
    .mockResolvedValueOnce(json({ enrolled: true, passed: false }))
    .mockResolvedValueOnce(new Response(null, { status: 204 }))
    .mockResolvedValueOnce(passed())
    .mockResolvedValueOnce(json(staff()));
  await auth.signIn('staff@example.edu', '123456');
  await auth.verifyCode('234567');
  await auth.authProvider.login();
  return auth;
};

beforeEach(() => {
  fetchMock.mockReset();
  vi.useFakeTimers();
  vi.stubGlobal('fetch', fetchMock);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it('rejects the legacy marker and every protected call before server verification', async () => {
  const auth = setup();
  localStorage.setItem('campus-admin.stub-session', '1');
  await expect(auth.authProvider.checkAuth()).rejects.toMatchObject({ status: 401 });
  await expect(auth.httpClient('/api/v1/admin/users')).rejects.toMatchObject({ status: 401 });
  expect(fetchMock).not.toHaveBeenCalled();

  fetchMock
    .mockResolvedValueOnce(json(credentials()))
    .mockResolvedValueOnce(json({ enrolled: true, passed: false }))
    .mockResolvedValueOnce(json({ enrolled: true, passed: false }))
    .mockResolvedValueOnce(new Response(null, { status: 204 }));
  await auth.signIn('staff@example.edu', '123456');
  await expect(auth.authProvider.getPermissions()).resolves.toEqual([]);
  await expect(auth.httpClient('/api/v1/admin/users')).rejects.toMatchObject({ status: 401 });
  await expect(auth.authProvider.login()).rejects.toMatchObject({ status: 403 });
});

it.each(['student', 'employee', 'alumni', 'headman'])(
  'rejects a %s account without a staff role',
  async (account) => {
    const auth = setup();
    const user = {
      ...staff('headman'),
      account_type: account,
      roles: account === 'headman' ? [{ role: account }] : [],
    };
    fetchMock
      .mockResolvedValueOnce(json({ ...credentials(), user }))
      .mockResolvedValueOnce(problem(403, 'forbidden'))
      .mockResolvedValueOnce(new Response(null, { status: 204 }));
    await expect(auth.signIn('user@example.edu', '123456')).rejects.toMatchObject({ status: 403 });
    await expect(auth.authProvider.getPermissions()).resolves.toEqual([]);
    expect(callHeaders(1).get('Authorization')).toBe('Bearer a1');
  },
);

it('rotates once for concurrent 401s and replays each write with its own original key', async () => {
  const auth = await live();
  const seen: [string | null, string | null, string | null][] = [];
  fetchMock.mockImplementation((url, init) => {
    const headers = new Headers(init?.headers);
    const authorization = headers.get('Authorization');
    if (url === '/api/v1/auth/panel/refresh') {
      expect(authorization).toBeNull();
      expect(init?.credentials).toBe('include');
      expect(init?.body).toBe(JSON.stringify({ device_id: signedInDevice() }));
      return Promise.resolve(json(credentials('a2')));
    }
    seen.push([
      typeof url === 'string' ? url : null,
      authorization,
      headers.get('Idempotency-Key'),
    ]);
    return Promise.resolve(
      authorization === 'Bearer a1' ? problem(401, 'unauthorized') : json({ ok: true }),
    );
  });
  await Promise.all([
    auth.httpClient('/api/v1/admin/a', { method: 'POST', body: '{}' }),
    auth.httpClient('/api/v1/admin/b', { method: 'PATCH', body: '{}' }),
  ]);
  expect(fetchMock.mock.calls.filter(([url]) => url === '/api/v1/auth/panel/refresh')).toHaveLength(
    1,
  );
  const first = seen.filter(([, bearer]) => bearer === 'Bearer a1');
  expect(first).toHaveLength(2);
  expect(first[0]?.[2]).not.toBe(first[1]?.[2]);
  for (const [path, , key] of first) {
    expect(key).toMatch(/^[\da-f-]{36}$/);
    expect(seen).toContainEqual([path, 'Bearer a2', key]);
  }
  expect(localStorage.length).toBe(0);
  expect(sessionStorage.getItem('campus-admin.session')).toBe(
    JSON.stringify({ deviceId: signedInDevice(), started: Date.now() }),
  );
});

it('stops after a second 401 and invalidates the session', async () => {
  const auth = await live();
  const ended = vi.fn();
  auth.subscribe(ended, vi.fn());
  fetchMock
    .mockResolvedValueOnce(problem(401, 'unauthorized'))
    .mockResolvedValueOnce(json(credentials('a2')))
    .mockResolvedValueOnce(problem(401, 'unauthorized'));
  await expect(auth.httpClient('/api/v1/admin/items')).rejects.toMatchObject({ status: 401 });
  expect(ended).toHaveBeenCalledOnce();
  expect(fetchMock).toHaveBeenCalledTimes(8);
});

it('restores after reload by refreshing the cookie and rechecking the second factor and role', async () => {
  await live();
  const deviceId = signedInDevice();
  const auth = setup();
  fetchMock
    .mockResolvedValueOnce(json(credentials('a2')))
    .mockResolvedValueOnce(passed())
    .mockResolvedValueOnce(json(staff('moderator')));

  expect(auth.isSignedIn()).toBe(false);
  await Promise.all([auth.restore(), auth.restore()]);
  expect(auth.isSignedIn()).toBe(true);
  expect(fetchMock).toHaveBeenCalledTimes(8);
  expect(fetchMock.mock.calls[5]).toEqual([
    '/api/v1/auth/panel/refresh',
    expect.objectContaining({
      credentials: 'include',
      body: JSON.stringify({ device_id: deviceId }),
    }),
  ]);
  expect(callHeaders(5).get('Authorization')).toBeNull();
  expect(callHeaders(6).get('Authorization')).toBe('Bearer a2');
  await expect(auth.authProvider.getPermissions()).resolves.toEqual(['moderator']);

  fetchMock
    .mockResolvedValueOnce(problem(401, 'unauthorized'))
    .mockResolvedValueOnce(json(credentials('a3')))
    .mockResolvedValueOnce(json({ ok: true }));
  await expect(auth.httpClient('/api/v1/admin/items')).resolves.toMatchObject({ status: 200 });
  expect(callHeaders(9).get('Idempotency-Key')).not.toBe(callHeaders(5).get('Idempotency-Key'));
});

it('clears the saved device after refresh is rejected on reload', async () => {
  await live();
  const auth = setup();
  fetchMock.mockResolvedValueOnce(problem(401, 'refresh_token_invalid'));
  await auth.restore();
  expect(auth.isSignedIn()).toBe(false);
  expect(sessionStorage.length).toBe(0);
  expect(fetchMock).toHaveBeenCalledTimes(6);
});

it('keeps the action 403, reloads downgraded permissions, and ends the session on lost staff access', async () => {
  const auth = await live();
  const changed = vi.fn();
  const ended = vi.fn();
  auth.subscribe(ended, changed);
  fetchMock
    .mockResolvedValueOnce(problem(403, 'forbidden'))
    .mockResolvedValueOnce(passed())
    .mockResolvedValueOnce(json(staff('moderator')));
  await expect(auth.httpClient('/api/v1/admin/items', { method: 'POST' })).rejects.toMatchObject({
    status: 403,
    body: { code: 'forbidden' },
  });
  expect(changed).toHaveBeenCalledOnce();
  expect(ended).not.toHaveBeenCalled();
  await expect(auth.authProvider.getPermissions()).resolves.toEqual(['moderator']);

  fetchMock
    .mockResolvedValueOnce(problem(403, 'forbidden'))
    .mockResolvedValueOnce(new Response(null, { status: 204 }));
  await expect(auth.authProvider.checkAuth()).rejects.toMatchObject({ status: 403 });
  expect(ended).toHaveBeenCalledOnce();
  await expect(auth.authProvider.getPermissions()).resolves.toEqual([]);
});

it.each(['panel_session_expired', 'unauthorized'])(
  'ends the session after server rejection (%s)',
  async (reason) => {
    const auth = await live();
    const ended = vi.fn();
    auth.subscribe(ended, vi.fn());
    fetchMock
      .mockResolvedValueOnce(problem(401, reason))
      .mockResolvedValueOnce(problem(401, 'refresh_token_invalid'));
    await expect(auth.authProvider.checkAuth()).rejects.toMatchObject({ status: 401 });
    expect(ended).toHaveBeenCalledOnce();
    expect(fetchMock).toHaveBeenCalledTimes(reason === 'panel_session_expired' ? 6 : 7);
  },
);

it('expires at the idle boundary without a background refresh', async () => {
  const auth = await live();
  const ended = vi.fn();
  auth.subscribe(ended, vi.fn());
  await vi.advanceTimersByTimeAsync(idleMs - 1);
  expect(ended).not.toHaveBeenCalled();
  expect(fetchMock).toHaveBeenCalledTimes(5);
  await vi.advanceTimersByTimeAsync(1);
  expect(ended).toHaveBeenCalledOnce();
  await expect(auth.authProvider.checkAuth()).rejects.toMatchObject({ status: 401 });
});

it('expires at the absolute boundary even with recent panel requests', async () => {
  const auth = await live();
  const ended = vi.fn();
  auth.subscribe(ended, vi.fn());
  fetchMock.mockImplementation(() => Promise.resolve(json({})));
  for (let elapsed = 0; elapsed < lifetimeMs - idleMs / 2; elapsed += idleMs / 2) {
    await vi.advanceTimersByTimeAsync(idleMs / 2);
    await auth.httpClient('/api/v1/admin/items');
  }
  await vi.advanceTimersByTimeAsync(idleMs / 2 - 1);
  expect(ended).not.toHaveBeenCalled();
  await vi.advanceTimersByTimeAsync(1);
  expect(ended).toHaveBeenCalledOnce();
});

it('broadcasts an opaque logout signal and revokes the other tab on receipt', async () => {
  const first = await live();
  const other = await live();
  const ended = vi.fn();
  other.subscribe(ended, vi.fn());
  const unsubscribe = other.syncLogout();
  fetchMock.mockImplementation(() => Promise.resolve(new Response(null, { status: 204 })));
  await first.authProvider.logout();
  const key = localStorage.key(0);
  const newValue = key && localStorage.getItem(key);
  expect(newValue).toMatch(/^[\da-f-]{36}$/);
  window.dispatchEvent(new StorageEvent('storage', { key, newValue }));
  expect(ended).toHaveBeenCalledOnce();
  await expect(other.authProvider.checkAuth()).rejects.toMatchObject({ status: 401 });
  await vi.advanceTimersByTimeAsync(0);
  expect(
    fetchMock.mock.calls.filter(([url]) => url === '/api/v1/auth/panel/sign-out'),
  ).toHaveLength(2);
  unsubscribe();
});

it('reuses the rotation key when both responses were lost and the next request also needs refresh', async () => {
  const auth = await live();
  fetchMock
    .mockResolvedValueOnce(problem(401, 'unauthorized'))
    .mockRejectedValueOnce(new TypeError('Failed to fetch'))
    .mockRejectedValueOnce(new TypeError('Failed to fetch'))
    .mockResolvedValueOnce(problem(401, 'unauthorized'))
    .mockResolvedValueOnce(json(credentials('a2')))
    .mockResolvedValueOnce(json({ ok: true }));
  await expect(auth.httpClient('/api/v1/admin/items')).rejects.toThrow('Failed to fetch');
  await expect(auth.httpClient('/api/v1/admin/items')).resolves.toMatchObject({ status: 200 });
  const rotations = fetchMock.mock.calls.filter(([url]) => url === '/api/v1/auth/panel/refresh');
  expect(rotations).toHaveLength(3);
  const keys = rotations.map(([, init]) => new Headers(init?.headers).get('Idempotency-Key'));
  expect(keys[0]).toMatch(/^[\da-f-]{36}$/);
  expect(new Set(keys).size).toBe(1);
});
