import { HttpError, type AuthProvider } from 'react-admin';
import type { components, paths } from '../api/schema';
import { createHttpClient, type AuthorizeRequest, type HttpClientOptions } from './httpClient';
import { isProblemDetails } from './problemDetails';

type Tokens = components['schemas']['PanelTokens'];
type User = components['schemas']['UserOutput'];
export type PanelRole = Extract<components['schemas']['Role'], 'moderator' | 'administrator'>;

type ApiPath = keyof paths & `/api/v1/${string}`;
type RequestBody<Operation> = Operation extends {
  requestBody: { content: { 'application/json': infer Body } };
}
  ? [body: Body]
  : [];
type JsonResponse<Response> = Response extends { content: { 'application/json': infer Data } }
  ? Data
  : undefined;
type Success<Operation> = Operation extends { responses: infer Responses }
  ? JsonResponse<Responses[Extract<keyof Responses, 200 | 201 | 202 | 204>]>
  : never;

interface Session {
  tokens: Tokens;
  deviceId: string;
  started: number;
  activity: number;
  ready: boolean;
  refreshing?: Promise<string>;
  refreshKey?: string;
  checking?: Promise<void>;
}

const secondFactor = '/api/v1/auth/second-factor';
const logoutSignal = 'campus-admin.sign-out';
const savedSession = 'campus-admin.session';

function readSession(): Pick<Session, 'deviceId' | 'started'> | undefined {
  try {
    const stored = sessionStorage.getItem(savedSession);
    const session = stored ? (JSON.parse(stored) as Partial<Session> | null) : null;
    if (
      session &&
      typeof session.deviceId === 'string' &&
      typeof session.started === 'number' &&
      Number.isFinite(session.started)
    ) {
      return { deviceId: session.deviceId, started: session.started };
    }
  } catch {
    // Storage can be unavailable. The current page can still sign in.
  }
}

function saveSession(session?: Session) {
  try {
    if (session) {
      const { deviceId, started } = session;
      sessionStorage.setItem(savedSession, JSON.stringify({ deviceId, started }));
    } else {
      sessionStorage.removeItem(savedSession);
    }
  } catch {
    // The browser can prevent storage access.
  }
}

const statusOf = (error: unknown) =>
  error instanceof HttpError && typeof error.status === 'number' ? error.status : undefined;
const sessionExpired = (error: unknown) =>
  error instanceof HttpError &&
  isProblemDetails(error.body) &&
  error.body.code === 'panel_session_expired';
const roles = (user: User) =>
  user.roles
    .map(({ role }) => role)
    .filter((role): role is PanelRole => role === 'administrator' || role === 'moderator');
const authRequired = () => new HttpError('app.login.sessionEnded', 401);
const panelForbidden = () => new HttpError('app.login.forbidden', 403);

interface PanelAuthOptions extends Pick<HttpClientOptions, 'getLocale'> {
  apiUrl: string;
  lifetimeMs: number;
  idleMs: number;
}

export function createPanelAuth({ apiUrl, getLocale, lifetimeMs, idleMs }: PanelAuthOptions) {
  const raw = createHttpClient({ getLocale });
  const apiBase = new URL(apiUrl, window.location.href);
  let current: Session | undefined;
  let generation = 0;
  let expiry: ReturnType<typeof setTimeout> | undefined;
  let restoring: Promise<void> | undefined;
  const listeners = new Set<() => void>();
  const permissionListeners = new Set<() => void>();

  const detach = (notify = true) => {
    generation++;
    const session = current;
    current = undefined;
    saveSession();
    clearTimeout(expiry);
    if (session && notify)
      listeners.forEach((listener) => {
        listener();
      });
    return session;
  };

  const announceLogout = () => {
    try {
      localStorage.setItem(logoutSignal, crypto.randomUUID());
    } catch {
      // Storage may be unavailable; each tab still checks its own server session.
    }
  };

  const revoke = async (session: Session) => {
    try {
      await session.refreshing?.catch(() => undefined);
      const signOut = (client: typeof raw) =>
        request(client, '/api/v1/auth/panel/sign-out', 'post', { device_id: session.deviceId });
      try {
        await signOut((url, options) =>
          cookieClient(url, {
            ...options,
            headers: { Authorization: `Bearer ${session.tokens.access_token}` },
          }),
        );
      } catch (error) {
        if (statusOf(error) !== 401 && statusOf(error) !== 403) throw error;
        await signOut(cookieClient);
      }
    } catch {
      // The local session has already ended. The server still enforces expiry.
    }
  };

  const end = (broadcast: boolean, notify = !broadcast) => {
    const session = detach(notify);
    if (broadcast) announceLogout();
    return session ? revoke(session) : Promise.resolve();
  };

  const remaining = (session: Session) =>
    Math.min(session.started + lifetimeMs, session.activity + idleMs) - Date.now();

  const scheduleExpiry = (session: Session) => {
    clearTimeout(expiry);
    expiry = setTimeout(
      () => {
        if (current === session) detach();
      },
      Math.max(0, remaining(session)),
    );
  };

  const requireSession = () => {
    if (current && remaining(current) > 0) return current;
    detach();
    throw authRequired();
  };

  const recordActivity = (session: Session, at: number) => {
    session.activity = Math.max(session.activity, at);
    if (current === session) scheduleExpiry(session);
  };

  async function request<Path extends ApiPath, Method extends 'get' | 'post'>(
    client: typeof raw,
    path: Path,
    method: Method,
    ...body: RequestBody<paths[Path][Method]>
  ): Promise<Success<paths[Path][Method]>> {
    const response = await client(apiUrl + path.slice('/api/v1'.length), {
      method: method.toUpperCase(),
      body: body.length ? JSON.stringify(body[0]) : undefined,
    });
    return response.json as Success<paths[Path][Method]>;
  }

  const cookieClient: typeof raw = (url, options) => {
    const send = () => raw(url, { ...options, credentials: 'include' });
    // A duplicated tab can share the same device and cookie. Serialize
    // cookie writes across tabs as well as refreshes within a tab.
    const { locks } = navigator as Partial<Navigator>;
    return locks ? locks.request(savedSession, send) : send();
  };

  function rotate(session: Pick<Session, 'deviceId' | 'refreshKey'>) {
    const key = (session.refreshKey ??= crypto.randomUUID());
    return request(
      (url, options) => cookieClient(url, { ...options, headers: { 'Idempotency-Key': key } }),
      '/api/v1/auth/panel/refresh',
      'post',
      { device_id: session.deviceId },
    );
  }

  const refresh = (session: Session, rejectedTokens: Tokens): Promise<string> => {
    if (session.tokens !== rejectedTokens) {
      return Promise.resolve(session.tokens.access_token);
    }
    if (!session.refreshing) {
      const started = Date.now();
      session.refreshing = rotate(session)
        .then((tokens) => {
          session.tokens = { ...tokens, user: session.tokens.user };
          session.refreshKey = undefined;
          recordActivity(session, started);
          return tokens.access_token;
        })
        .catch((error: unknown) => {
          if (current === session && statusOf(error) === 401) detach();
          throw error;
        })
        .finally(() => {
          session.refreshing = undefined;
        });
    }
    return session.refreshing;
  };

  const authorize: AuthorizeRequest = async (url, send, signal) => {
    const target = new URL(url, window.location.href);
    if (target.origin !== apiBase.origin || !target.pathname.startsWith(apiBase.pathname + '/')) {
      return send();
    }
    const path = target.pathname.slice(apiBase.pathname.length);
    const admin = path.startsWith('/admin/');
    const factor = path === '/auth/second-factor' || path.startsWith('/auth/second-factor/');
    if (!admin && !factor && !(current?.ready || (path === '/me' && current))) return send();

    const session = requireSession();
    if (!session.ready && !factor && path !== '/me') throw authRequired();
    const rejected = session.tokens;
    const started = Date.now();
    const attempt = async (token: string) => {
      if (signal?.aborted) throw signal.reason;
      if (requireSession() !== session) throw authRequired();
      const response = await send(token);
      if (current !== session) throw authRequired();
      if (admin || factor) recordActivity(session, started);
      return response;
    };

    try {
      try {
        return await attempt(rejected.access_token);
      } catch (error) {
        if (statusOf(error) !== 401 || sessionExpired(error) || current !== session) throw error;
        if (signal?.aborted) throw signal.reason;
        return await attempt(await refresh(session, rejected));
      }
    } catch (error) {
      if (current === session) {
        if (statusOf(error) === 401) detach();
        if (admin && statusOf(error) === 403) await check().catch(() => undefined);
      }
      throw error;
    }
  };

  const httpClient = createHttpClient({ getLocale, authorize });
  const factorStatus = () => request(httpClient, secondFactor, 'get');

  async function check() {
    const session = requireSession();
    session.checking ??= (async () => {
      try {
        const status = await factorStatus();
        if (!status.enrolled || !status.passed) throw panelForbidden();
        const user = await request(httpClient, '/api/v1/me', 'get');
        if (!roles(user).length) throw panelForbidden();
        if (requireSession() !== session) throw authRequired();
        const changed = roles(user).join() !== roles(session.tokens.user).join();
        session.tokens.user = user;
        if (changed)
          permissionListeners.forEach((listener) => {
            listener();
          });
      } catch (error) {
        if (current === session && statusOf(error) === 403) void end(false);
        throw error;
      } finally {
        session.checking = undefined;
      }
    })();
    return session.checking;
  }

  async function resume() {
    const saved = readSession();
    if (current || !saved) return;
    if (saved.started + lifetimeMs <= Date.now()) {
      saveSession();
      return;
    }
    const attempt = generation;
    const activity = Date.now();
    try {
      const tokens = await rotate(saved);
      if (generation !== attempt) return;
      const session = {
        deviceId: saved.deviceId,
        started: saved.started,
        tokens,
        activity,
        ready: false,
      };
      current = session;
      scheduleExpiry(session);
      await check();
      if (current === session) session.ready = true;
    } catch {
      if (generation === attempt) detach();
    }
  }

  const getPermissions = (): PanelRole[] =>
    current?.ready && remaining(current) > 0 ? roles(current.tokens.user) : [];

  const authProvider = {
    login: async () => {
      const session = requireSession();
      await check();
      session.ready = true;
      saveSession(session);
    },
    logout: () => end(Boolean(current)),
    checkAuth: async () => {
      if (!requireSession().ready) throw authRequired();
      await check();
    },
    checkError: (error: unknown) =>
      statusOf(error) === 401 && !current?.ready
        ? Promise.reject(authRequired())
        : Promise.resolve(),
    getIdentity: async () => {
      const session = requireSession();
      if (!session.ready) throw authRequired();
      const { user } = session.tokens;
      return Promise.resolve({ id: user.id, fullName: `${user.first_name} ${user.last_name}` });
    },
    getPermissions: () => Promise.resolve(getPermissions()),
  } satisfies AuthProvider;

  return {
    httpClient,
    authProvider,
    restore: () => (restoring ??= resume().finally(() => (restoring = undefined))),
    isSignedIn: () => Boolean(current?.ready && remaining(current) > 0),
    getPermissions,
    requestCode: (email: string) => request(raw, '/api/v1/auth/sign-in-codes', 'post', { email }),
    signIn: async (email: string, code: string) => {
      const attempt = generation;
      const deviceId = crypto.randomUUID();
      const started = Date.now();
      const tokens = await request(cookieClient, '/api/v1/auth/panel/sign-in', 'post', {
        email,
        code,
        device_id: deviceId,
      });
      const session = { tokens, deviceId, started, activity: started, ready: false };
      if (generation !== attempt) {
        void revoke(session);
        throw authRequired();
      }
      current = session;
      scheduleExpiry(session);
      try {
        return await factorStatus();
      } catch (error) {
        if (current === session) void end(false, false);
        throw error;
      }
    },
    startEnrollment: () => request(httpClient, '/api/v1/auth/second-factor/enrollment', 'post'),
    confirmEnrollment: (code: string) =>
      request(httpClient, '/api/v1/auth/second-factor/enrollment/confirm', 'post', { code }),
    verifyCode: (code: string) =>
      request(httpClient, '/api/v1/auth/second-factor/verify', 'post', { code }),
    cancelSignIn: () => end(false, false),
    subscribe: (onEnd: () => void, onPermissions?: () => void) => {
      listeners.add(onEnd);
      if (onPermissions) permissionListeners.add(onPermissions);
      return () => {
        listeners.delete(onEnd);
        if (onPermissions) permissionListeners.delete(onPermissions);
      };
    },
    syncLogout: () => {
      const onStorage = (event: StorageEvent) => {
        if (event.key === logoutSignal && event.newValue) void end(false);
      };
      window.addEventListener('storage', onStorage);
      return () => {
        window.removeEventListener('storage', onStorage);
      };
    },
  };
}
