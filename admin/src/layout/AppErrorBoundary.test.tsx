import { render, screen } from '@testing-library/react';
import { AdminContext, Layout } from 'react-admin';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { ru } from '../i18n/ru';
import { reportReactError } from '../telemetry';
import { AppErrorBoundary, ErrorScreen } from './AppErrorBoundary';

function BrokenPage(): never {
  throw new Error('Private case text for staff@example.edu');
}

afterEach(async () => {
  await i18nProvider.changeLocale('en');
  vi.restoreAllMocks();
});

it.each([
  ['en', en],
  ['ru', ru],
] as const)(
  'replaces a failed page with a safe recovery action in %s',
  async (locale, messages) => {
    await i18nProvider.changeLocale(locale);
    render(
      <AppErrorBoundary>
        <BrokenPage />
      </AppErrorBoundary>,
      { onCaughtError: reportReactError },
    );
    expect(screen.getByRole('alert')).toHaveTextContent(messages.app.error.description);
    expect(screen.getByRole('heading', { name: messages.app.error.title })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: messages.app.error.reload })).toBeEnabled();
    expect(screen.queryByText(/private|staff@example.edu/i)).not.toBeInTheDocument();
  },
);

it('uses the same safe fallback inside the react-admin layout boundary', async () => {
  await i18nProvider.changeLocale('en');
  render(
    <AdminContext i18nProvider={i18nProvider}>
      <Layout error={ErrorScreen}>
        <BrokenPage />
      </Layout>
    </AdminContext>,
    { onCaughtError: reportReactError },
  );
  expect(await screen.findByRole('alert')).toHaveTextContent(en.app.error.description);
  expect(screen.queryByText(/private|staff@example.edu/i)).not.toBeInTheDocument();
});
