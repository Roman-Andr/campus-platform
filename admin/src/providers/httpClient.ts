import { config } from '../config';
import { reportClientUpdate } from './clientUpdate';
import { fetchUtils, HttpError } from 'react-admin';
import { fieldErrors, isProblemDetails, problemMessage } from './problemDetails';

export interface HttpResponse {
  status: number;
  headers: Headers;
  body: string;
  /** Parsed body; validate or cast at the call site. */
  json: unknown;
  blob?: Blob;
}

export type HttpClient = (
  url: string,
  options?: fetchUtils.Options & { responseType?: 'blob' },
) => Promise<HttpResponse>;

export type AuthorizeRequest = (
  url: string,
  send: (accessToken?: string) => Promise<HttpResponse>,
  signal?: AbortSignal | null,
) => Promise<HttpResponse>;

export interface HttpClientOptions {
  authorize?: AuthorizeRequest;
  /** Current UI language, sent as `Accept-Language` so server messages match it. */
  getLocale: () => string;
  /** Generates `Idempotency-Key` values; defaults to `crypto.randomUUID`. */
  newIdempotencyKey?: () => string;
}

const parseJson = (body: string): unknown => {
  try {
    return JSON.parse(body) as unknown;
  } catch {
    return undefined;
  }
};

const MUTATING_METHODS = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);

/**
 * Fetch JSON with the headers every Campus API call needs and with
 * Problem Details errors turned into react-admin `HttpError`s:
 * `message` is the server's localized detail, `body.errors` holds field
 * errors for forms, `body.code` the machine-readable error code.
 */
export const createHttpClient =
  ({
    getLocale,
    newIdempotencyKey = () => crypto.randomUUID(),
    authorize,
  }: HttpClientOptions): HttpClient =>
  async (url, options = {}) => {
    const { responseType, ...fetchOptions } = options;
    const headers = new Headers(fetchOptions.headers);
    if (!headers.has('Accept')) {
      headers.set(
        'Accept',
        responseType === 'blob'
          ? 'image/jpeg, application/problem+json'
          : 'application/json, application/problem+json',
      );
    }
    headers.set('Accept-Language', getLocale());
    headers.set('X-Client-Platform', 'admin');
    headers.set('X-Client-Version', config.clientVersion);
    const method = (options.method ?? 'GET').toUpperCase();
    if (MUTATING_METHODS.has(method) && !headers.has('Idempotency-Key')) {
      headers.set('Idempotency-Key', newIdempotencyKey());
    }
    const send = async (accessToken?: string) => {
      const requestHeaders = new Headers(headers);
      if (accessToken) requestHeaders.set('Authorization', `Bearer ${accessToken}`);
      const request = {
        ...fetchOptions,
        headers: fetchUtils.createHeadersFromOptions({ ...fetchOptions, headers: requestHeaders }),
        credentials: fetchOptions.credentials ?? ('omit' as const),
      };
      const fetchResponse = async () => {
        const response = await fetch(url, request);
        if (response.ok && responseType === 'blob') {
          return {
            status: response.status,
            headers: response.headers,
            body: '',
            json: undefined,
            blob: await response.blob(),
          };
        }
        const body = await response.text();
        const json: unknown = parseJson(body);
        if (!response.ok) {
          const message =
            typeof json === 'object' &&
            json !== null &&
            'message' in json &&
            typeof json.message === 'string'
              ? json.message
              : response.statusText;
          const error = new HttpError(message, response.status, json);
          throw Object.assign(error, { retryAfter: response.headers.get('Retry-After') });
        }
        return { status: response.status, headers: response.headers, body, json };
      };
      try {
        return await fetchResponse();
      } catch (error) {
        // A network failure has no response. Reuse the body and operation UUID.
        if (!(error instanceof TypeError) || options.signal?.aborted) throw error;
        return fetchResponse();
      }
    };
    try {
      return await (authorize ? authorize(url, send, options.signal) : send());
    } catch (error) {
      if (error instanceof HttpError && isProblemDetails(error.body)) {
        const problem = error.body;
        if (error.status === 426 && problem.code === 'client_update_required') {
          reportClientUpdate(problem.min_version ?? null);
        }
        throw new HttpError(problemMessage(problem), error.status, {
          ...problem,
          errors: fieldErrors(problem),
          retryAfter: 'retryAfter' in error ? error.retryAfter : undefined,
        });
      }
      throw error;
    }
  };
