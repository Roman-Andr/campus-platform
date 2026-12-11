import * as Sentry from '@sentry/react';
import { config } from './config';
import { initializeTelemetry, redactEvent, reportReactError } from './telemetry';

vi.mock('@sentry/react', async (importOriginal) => ({
  ...(await importOriginal<typeof Sentry>()),
  init: vi.fn<typeof Sentry.init>(),
  captureReactException: vi.fn<typeof Sentry.captureReactException>(),
}));

beforeEach(() => vi.resetAllMocks());

const settings = {
  dsn: 'https://public@errors.example.org/1',
  release: 'campus-admin@1.2.3',
  environment: 'test',
};
const asset = `${window.location.origin}/assets/index-12345678.js`;

afterEach(() => vi.restoreAllMocks());

it('keeps only technical metadata and compiled stack positions', () => {
  const event: Sentry.ErrorEvent = {
    type: undefined,
    event_id: '0'.repeat(32),
    timestamp: 123,
    level: 'error',
    release: 'untrusted',
    environment: 'untrusted',
    message: 'Private case statement',
    logentry: { message: 'Private conversation', params: ['secret-token'] },
    user: { id: 'staff', email: 'staff@example.edu', ip_address: '127.0.0.1' },
    request: {
      url: 'https://panel.example.org/#/users/staff@example.edu?token=secret',
      cookies: { refresh: 'secret-cookie' },
      headers: { Authorization: 'Bearer secret-token' },
      data: { reason: 'Private justification' },
    },
    breadcrumbs: [{ message: 'Private console text', data: { email: 'staff@example.edu' } }],
    extra: { nested: { text: 'Private chat', refresh_token: 'secret-token' } },
    contexts: { react: { componentStack: 'Private component props' } },
    tags: { email: 'staff@example.edu' },
    transaction: 'Private route',
    fingerprint: ['Private grouping'],
    exception: {
      values: [
        {
          type: 'TypeError',
          value: 'Private conversation for staff@example.edu',
          mechanism: {
            type: 'private-mechanism',
            handled: false,
            data: { token: 'secret-token' },
          },
          stacktrace: {
            frames: [
              {
                filename: `${asset}?access_token=secret#private`,
                abs_path: 'private-file',
                function: 'privateFunction',
                lineno: 12,
                colno: 7,
                vars: { text: 'Private chat' },
                context_line: 'Private code',
                pre_context: ['Private code'],
                post_context: ['Private code'],
                module_metadata: { email: 'staff@example.edu' },
              },
            ],
          },
        },
      ],
    },
  };
  const original = structuredClone(event);

  expect(redactEvent(event, settings)).toEqual({
    type: undefined,
    event_id: event.event_id,
    timestamp: 123,
    platform: 'javascript',
    level: 'error',
    release: settings.release,
    environment: settings.environment,
    tags: { component: 'admin' },
    exception: {
      values: [
        {
          type: 'TypeError',
          value: '[Filtered]',
          mechanism: { type: 'generic', handled: false },
          stacktrace: { frames: [{ filename: asset, lineno: 12, colno: 7, in_app: true }] },
        },
      ],
    },
  });
  expect(event).toEqual(original);
  expect(JSON.stringify(redactEvent(event, settings))).not.toMatch(/Private|secret|staff|127\.0/);
});

it.each([
  'https://other.example.org/assets/index-12345678.js',
  'https://staff:password@other.example.org/assets/index-12345678.js',
  `${window.location.origin}/users/staff@example.edu`,
  'data:text/javascript,private',
  'blob:private',
  'http://[',
])('removes non-asset filenames: %s', (filename) => {
  const event: Sentry.ErrorEvent = {
    type: undefined,
    exception: {
      values: [{ type: 'Private exception name', stacktrace: { frames: [{ filename }] } }],
    },
  };
  const clean = redactEvent(event);
  expect(clean.exception?.values?.[0]).toMatchObject({ type: 'Error', value: '[Filtered]' });
  expect(clean.exception?.values?.[0]?.stacktrace?.frames?.[0]?.filename).toBeUndefined();
});

it('handles events without exceptions or stack frames', () => {
  expect(redactEvent({ type: undefined, message: 'private' }).exception).toEqual({
    values: undefined,
  });
  const clean = redactEvent({ type: undefined, exception: { values: [{}, { stacktrace: {} }] } });
  expect(clean.exception?.values?.[0]?.stacktrace).toBeUndefined();
  expect(clean.exception?.values?.[1]?.stacktrace).toEqual({ frames: undefined });
});

it('disables the SDK entirely when the DSN is empty', () => {
  const init = vi.spyOn(Sentry, 'init');
  expect(initializeTelemetry({ ...settings, dsn: '' })).toBe(false);
  expect(init).not.toHaveBeenCalled();
  expect(config.sentry.release).toBe(`campus-admin@${config.clientVersion}`);
});

it('initializes only error integrations and applies the privacy policy before sending', () => {
  const init = vi.spyOn(Sentry, 'init').mockReturnValue(undefined);
  initializeTelemetry(settings);
  const options = init.mock.calls[0]?.[0];
  expect(options).toMatchObject({
    ...settings,
    defaultIntegrations: false,
    sendClientReports: false,
    maxBreadcrumbs: 0,
    dataCollection: {
      userInfo: false,
      cookies: false,
      httpHeaders: false,
      httpBodies: [],
      urlQueryParams: false,
      stackFrameVariables: false,
      frameContextLines: 0,
    },
    transportOptions: { fetchOptions: { credentials: 'omit', referrerPolicy: 'no-referrer' } },
  });
  expect(options?.integrations).toEqual([
    expect.objectContaining({ name: 'GlobalHandlers' }),
    expect.objectContaining({ name: 'LinkedErrors' }),
    expect.objectContaining({ name: 'Dedupe' }),
  ]);
  const hint: Sentry.EventHint = {
    attachments: [{ filename: 'private.txt', data: 'Private evidence' }],
  };
  expect(options?.beforeSend?.({ type: undefined, message: 'private' }, hint)).toEqual(
    redactEvent({ type: undefined, message: 'private' }, settings),
  );
  expect(hint.attachments).toBeUndefined();
  expect(options?.beforeBreadcrumb?.({ message: 'private' })).toBeNull();
  expect(options?.beforeSendLog?.({ level: 'error', message: 'private' })).toBeNull();
  expect(options?.beforeSendMetric?.({ name: 'private', value: 1, type: 'counter' })).toBeNull();
  expect(options?.tracesSampleRate).toBeUndefined();
});

it('does not propagate SDK initialization or capture failures to the panel', () => {
  vi.spyOn(Sentry, 'init').mockImplementation(() => {
    throw new Error('SDK unavailable');
  });
  vi.spyOn(Sentry, 'captureReactException').mockImplementation(() => {
    throw new Error('SDK unavailable');
  });
  expect(initializeTelemetry(settings)).toBe(false);
  expect(() => {
    reportReactError(new Error('private'), { componentStack: 'private' });
  }).not.toThrow();
});

it('reports errors caught by react-admin through the React root callback', () => {
  const capture = vi.spyOn(Sentry, 'captureReactException').mockReturnValue('event');
  const error = new Error('private');
  const info = { componentStack: 'at Component' };
  reportReactError(error, info);
  expect(capture).toHaveBeenCalledWith(error, info, {
    mechanism: { type: 'auto.function.react.error_handler', handled: true },
  });
});
