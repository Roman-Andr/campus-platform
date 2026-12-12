import { QueryClient } from '@tanstack/react-query';
import { render } from '@testing-library/react';
import type { ReactNode } from 'react';
import { AdminContext, type AuthProvider } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import { i18nProvider } from '../i18n';

interface PanelOptions {
  authProvider?: AuthProvider;
  initialEntry?: string;
  retry?: false;
}

export function renderPanel(
  page: ReactNode,
  { authProvider, initialEntry, retry }: PanelOptions = {},
) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: retry === false ? { retry } : {} },
  });
  return render(
    <MemoryRouter initialEntries={initialEntry === undefined ? undefined : [initialEntry]}>
      <AdminContext
        authProvider={authProvider}
        i18nProvider={i18nProvider}
        queryClient={queryClient}
      >
        {page}
      </AdminContext>
    </MemoryRouter>,
  );
}
