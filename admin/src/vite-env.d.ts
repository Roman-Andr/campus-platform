/// <reference types="vite/client" />

interface ImportMetaEnv {
  readonly VITE_CLIENT_VERSION?: string;
  readonly VITE_API_URL?: string;
  readonly VITE_SENTRY_DSN?: string;
  readonly VITE_SENTRY_RELEASE?: string;
  readonly VITE_SENTRY_ENVIRONMENT?: string;
  readonly VITE_PANEL_SESSION_TTL_SECONDS?: string;
  readonly VITE_PANEL_SESSION_IDLE_SECONDS?: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
