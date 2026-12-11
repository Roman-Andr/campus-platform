import {
  captureReactException,
  dedupeIntegration,
  globalHandlersIntegration,
  init,
  linkedErrorsIntegration,
  type ErrorEvent,
  type ExhaustiveDataCollection,
  type StackFrame,
} from '@sentry/react';
import type { ErrorInfo } from 'react';
import { config } from './config';

const errorTypes = new Set([
  'Error',
  'TypeError',
  'RangeError',
  'ReferenceError',
  'SyntaxError',
  'URIError',
  'EvalError',
  'AggregateError',
]);

function redactFrame(frame: StackFrame): StackFrame {
  let filename: string | undefined;
  if (frame.filename) {
    try {
      const url = new URL(frame.filename, window.location.origin);
      if (
        url.origin === window.location.origin &&
        /^\/assets\/[\w-]+-[\w-]{8,}\.js$/.test(url.pathname)
      ) {
        filename = url.origin + url.pathname;
      }
    } catch {
      filename = undefined;
    }
  }
  return { filename, lineno: frame.lineno, colno: frame.colno, in_app: true };
}

// Free text can contain case evidence even without a sensitive field name.
export function redactEvent(event: ErrorEvent, settings = config.sentry): ErrorEvent {
  return {
    type: undefined,
    event_id: event.event_id,
    timestamp: event.timestamp,
    platform: 'javascript',
    level: event.level,
    release: settings.release,
    environment: settings.environment,
    tags: { component: 'admin' },
    exception: {
      values: event.exception?.values?.map((exception) => ({
        type: errorTypes.has(exception.type ?? '') ? exception.type : 'Error',
        value: '[Filtered]',
        mechanism: { type: 'generic', handled: exception.mechanism?.handled ?? true },
        stacktrace: exception.stacktrace
          ? { frames: exception.stacktrace.frames?.map(redactFrame) }
          : undefined,
      })),
    },
  };
}

export function initializeTelemetry(settings = config.sentry): boolean {
  if (!settings.dsn) return false;
  try {
    const client = init({
      ...settings,
      defaultIntegrations: false,
      integrations: [globalHandlersIntegration(), linkedErrorsIntegration(), dedupeIntegration()],
      dataCollection: {
        userInfo: false,
        cookies: false,
        httpHeaders: false,
        httpBodies: [],
        urlQueryParams: false,
        graphQL: { document: false, variables: false },
        genAI: { inputs: false, outputs: false },
        mcp: { inputs: false, outputs: false },
        databaseQueryData: false,
        queues: false,
        stackFrameVariables: false,
        frameContextLines: 0,
      } satisfies ExhaustiveDataCollection,
      sendClientReports: false,
      maxBreadcrumbs: 0,
      beforeBreadcrumb: () => null,
      beforeSend: (event, hint) => {
        delete hint.attachments;
        return redactEvent(event, settings);
      },
      beforeSendLog: () => null,
      beforeSendMetric: () => null,
      transportOptions: { fetchOptions: { credentials: 'omit', referrerPolicy: 'no-referrer' } },
    });
    return Boolean(client?.getDsn());
  } catch {
    // Observability must never prevent authentication or moderation.
    return false;
  }
}

export function reportReactError(error: unknown, info: ErrorInfo): void {
  try {
    captureReactException(error, info, {
      mechanism: { type: 'auto.function.react.error_handler', handled: true },
    });
  } catch {
    return;
  }
}
