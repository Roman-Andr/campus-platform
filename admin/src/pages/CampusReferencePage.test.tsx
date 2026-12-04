import { QueryClient } from '@tanstack/react-query';
import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { MemoryRouter } from 'react-router-dom';
import { i18nProvider } from '../i18n';
import { CampusReferencePage } from './CampusReferencePage';

vi.mock('../providers', async () => {
  const { createHttpClient } = await import('../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => 'en' }) };
});

afterEach(() => vi.restoreAllMocks());

it('uploads a replacement through the signed form and confirms deletion', async () => {
  const root = '/api/v1/admin/reference-documents';
  const signed = 'https://storage.example';
  let version = 1;
  let deleted = false;
  const fetch = vi.spyOn(globalThis, 'fetch').mockImplementation((url, request) => {
    const write = request?.method && request.method !== 'GET';
    if (write && url !== signed) {
      expect(new Headers(request.headers).get('Idempotency-Key')).toBeTruthy();
    }
    if (url === root && request?.method === 'POST') {
      expect(request.body).toBe(
        JSON.stringify({ title: 'House rules', size: 7, document_id: 'rules' }),
      );
      return Promise.resolve(
        Response.json({
          url: signed,
          upload_id: 'upload',
          fields: { key: 'private/upload' },
          expires_at: '2100-01-01T00:00:00Z',
        }),
      );
    }
    if (url === signed) {
      expect(request?.credentials).toBe('omit');
      expect(request?.body).toBeInstanceOf(FormData);
      const form = request?.body as FormData;
      expect([...form.keys()]).toEqual(['key', 'file']);
      expect(form.get('key')).toBe('private/upload');
      return Promise.resolve(new Response(null, { status: 204 }));
    }
    if (url === root + '/uploads/upload/complete') {
      version = 2;
      return Promise.resolve(new Response(null, { status: 204 }));
    }
    if (url === root + '/rules' && request?.method === 'DELETE') {
      deleted = true;
      return Promise.resolve(new Response(null, { status: 204 }));
    }
    expect(url).toBe(root);
    return Promise.resolve(
      Response.json({
        embeddings_enabled: true,
        items: deleted
          ? []
          : [
              {
                id: 'rules',
                title: 'House rules',
                version,
                fragments: 3,
                embedded: 2,
                media_type: 'text/plain',
              },
            ],
      }),
    );
  });
  const user = userEvent.setup();
  await i18nProvider.changeLocale('en');
  render(
    <MemoryRouter>
      <AdminContext i18nProvider={i18nProvider} queryClient={new QueryClient()}>
        <CampusReferencePage />
      </AdminContext>
    </MemoryRouter>,
  );

  expect(await screen.findByText(/Version 1.*Embeddings: 2\/3/)).toBeInTheDocument();
  await user.click(screen.getByRole('button', { name: 'Replace document' }));
  await user.upload(
    screen.getByLabelText('PDF, DOCX, Markdown or TXT'),
    new File(['content'], 'rules.txt', { type: 'text/plain' }),
  );
  await user.click(screen.getByRole('button', { name: 'Upload' }));
  expect(await screen.findByText(/Version 2.*Embeddings: 2\/3/)).toBeInTheDocument();
  expect(fetch.mock.calls.some(([url]) => url === signed)).toBe(true);

  await user.click(screen.getByRole('button', { name: 'Delete' }));
  const dialog = await screen.findByRole('dialog');
  await user.click(within(dialog).getByRole('button', { name: 'Delete' }));
  expect(await screen.findByText('No reference documents yet.')).toBeInTheDocument();
});
