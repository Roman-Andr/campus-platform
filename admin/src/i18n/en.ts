/** Application-specific UI strings (react-admin's own strings come from ra-language-*). */
export const en = {
  app: {
    title: 'Campus admin',
    login: {
      title: 'Sign in',
      email: 'Email address',
      emailCode: 'Email code',
      totpCode: 'Authenticator code',
      recoveryCode: 'Recovery code',
      emailHelp: 'Enter the sign-in code sent to %{email}.',
      sentAgain: 'A new code was sent.',
      useRecovery: 'Use a recovery code',
      useTotp: 'Use an authenticator code',
      setupHelp: 'Connect an authenticator app to protect your access to the panel.',
      scanHelp: 'Scan this QR code in your authenticator app, then enter the code it generates.',
      qr: 'Authenticator setup QR code',
      manualKey: 'Manual setup key:',
      recoveryHelp:
        'Save these one-time recovery codes in a secure place before opening the panel.',
      resend: 'Send a new email code',
      startOver: 'Start over',
      forbidden: 'Only moderators and administrators can sign in to this panel.',
      sessionEnded: 'Your panel session has ended. Sign in again.',
      failed: 'Sign-in failed. Try again.',
      retryAt: 'Try again at %{date} UTC.',
      action: {
        email: 'Send sign-in code',
        emailCode: 'Confirm email code',
        setup: 'Set up authenticator',
        confirm: 'Confirm authenticator',
        verify: 'Sign in',
        recovery: 'I saved the codes',
      },
    },
    dashboard: {
      title: 'Welcome',
      description: 'Campus administration panel. Sections will appear here as they are built.',
    },
    clientUpdate: {
      message: 'This panel version is no longer supported. Reload the panel to update.',
      reload: 'Reload panel',
      minimum: 'Minimum version: %{version}.',
    },
    apiStatus: {
      menu: 'API status',
      title: 'API status',
      checking: 'Checking…',
      ok: 'API is available',
      unavailable: 'API is unavailable: %{error}',
      retry: 'Check again',
    },
  },
};

type Strings<T> = { [K in keyof T]: T[K] extends string ? string : Strings<T[K]> };

/** Shape every locale must implement, so a missing key is a type error. */
export type AppMessages = Strings<typeof en>;
