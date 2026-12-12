import { screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { i18nProvider } from '../../i18n';
import { en } from '../../i18n/en';
import { renderPanel } from '../../test/renderPanel';
import { ForumEvidence } from './ForumEvidence';
import { PostEvidence } from './PostEvidence';

vi.mock('../../providers', async () => {
  const { createHttpClient } = await import('../../providers/httpClient');
  return { httpClient: createHttpClient({ getLocale: () => i18nProvider.getLocale() }) };
});

beforeEach(async () => {
  await i18nProvider.changeLocale('en');
});
afterEach(() => vi.restoreAllMocks());

const posts = '/api/v1/admin/community-pages/posts/post-id';
const forumCase = '/api/v1/admin/forum/cases/case-id/evidence';
const replacedAt = '2026-12-01T13:15:00Z';

function photo(id: string) {
  return { id, preview_url: `https://evidence.example/${id}` };
}

function post(status: 'published' | 'deleted' = 'published') {
  return Response.json({
    post: {
      page_name: 'Community title',
      body: 'Current\npost',
      status,
      photos: [photo('current')],
    },
    versions: [
      { replaced_at: replacedAt, body: 'First revision', photos: [photo('first')] },
      { replaced_at: replacedAt, body: 'Second revision', photos: [photo('second')] },
    ],
  });
}

it('keeps community post text and photo revisions in order and refetches after deletion', async () => {
  const user = userEvent.setup();
  let deleted = false;
  const request = vi.spyOn(globalThis, 'fetch').mockImplementation((url, init) => {
    if (url === `${posts}/evidence`)
      return Promise.resolve(post(deleted ? 'deleted' : 'published'));
    expect(url).toBe(posts);
    expect(init?.method).toBe('DELETE');
    expect(init?.body).toBe('{"reason":"Case upheld"}');
    deleted = true;
    return Promise.resolve(new Response(null, { status: 204 }));
  });
  vi.spyOn(window, 'prompt').mockReturnValue('  Case upheld  ');

  renderPanel(<PostEvidence id="post-id" allowDelete />);
  expect(await screen.findByText('Community title')).toBeVisible();
  expect(screen.getByText('Current post')).toHaveStyle({
    whiteSpace: 'pre-wrap',
    overflowWrap: 'anywhere',
  });
  expect(
    screen
      .getAllByRole('img', { name: en.app.queue.photo })
      .map((image) => image.getAttribute('src')),
  ).toEqual([
    'https://evidence.example/current',
    'https://evidence.example/first',
    'https://evidence.example/second',
  ]);
  expect(
    screen
      .getByText('First revision')
      .compareDocumentPosition(screen.getByText('Second revision')) &
      Node.DOCUMENT_POSITION_FOLLOWING,
  ).toBeTruthy();

  await user.click(screen.getByRole('button', { name: 'Delete' }));
  await waitFor(() => {
    expect(screen.queryByRole('button', { name: 'Delete' })).not.toBeInTheDocument();
  });
  expect(request.mock.calls.map(([url]) => url)).toEqual([
    `${posts}/evidence`,
    posts,
    `${posts}/evidence`,
  ]);
});

it('uses forum fallback for not found without rendering moderation actions', async () => {
  const request = vi.spyOn(globalThis, 'fetch').mockResolvedValue(
    Response.json(
      {
        type: 'urn:problem:campus:not_found',
        status: 404,
        title: 'Not found',
        code: 'not_found',
      },
      { status: 404 },
    ),
  );
  renderPanel(<ForumEvidence caseId="case-id" allowDelete fallback={<p>Stored evidence</p>} />);
  expect(await screen.findByText('Stored evidence')).toBeVisible();
  expect(screen.queryByRole('button', { name: 'Delete' })).not.toBeInTheDocument();
  expect(request).toHaveBeenCalledTimes(1);
  expect(request.mock.calls[0]?.[0]).toBe(forumCase);
});

it('aborts an unfinished post evidence read when the protected view closes', async () => {
  let finish: (response: Response) => void = vi.fn();
  const request = vi.spyOn(globalThis, 'fetch').mockImplementation(
    () =>
      new Promise<Response>((resolve) => {
        finish = resolve;
      }),
  );
  const view = renderPanel(<PostEvidence id="post-id" allowDelete={false} />);
  await waitFor(() => {
    expect(request).toHaveBeenCalledOnce();
  });
  const signal = request.mock.calls[0]?.[1]?.signal;
  expect(signal?.aborted).toBe(false);
  view.unmount();
  expect(signal?.aborted).toBe(true);
  finish(post());
});
