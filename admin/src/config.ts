const duration = (value: string | undefined, defaultSeconds: number): number => {
  const seconds = Number(value);
  return (Number.isFinite(seconds) && seconds > 0 ? seconds : defaultSeconds) * 1_000;
};

/** Runtime settings taken from the Vite environment (see `.env.example`). */
export const config = {
  clientVersion: import.meta.env.VITE_CLIENT_VERSION ?? '0.0.0',
  /** Base URL of the REST API, without a trailing slash. */
  apiUrl: (import.meta.env.VITE_API_URL ?? '/api/v1').replace(/\/+$/, ''),
  sentry: {
    dsn: (import.meta.env.VITE_SENTRY_DSN ?? '').trim(),
    release:
      (import.meta.env.VITE_SENTRY_RELEASE ?? '').trim() ||
      `campus-admin@${import.meta.env.VITE_CLIENT_VERSION ?? '0.0.0'}`,
    environment: (import.meta.env.VITE_SENTRY_ENVIRONMENT ?? '').trim() || import.meta.env.MODE,
  },
  panelSession: {
    lifetimeMs: duration(import.meta.env.VITE_PANEL_SESSION_TTL_SECONDS, 12 * 60 * 60),
    idleMs: duration(import.meta.env.VITE_PANEL_SESSION_IDLE_SECONDS, 30 * 60),
  },
} as const;
