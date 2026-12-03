import { expect, type Page } from '@playwright/test';
import type { components } from '../src/api/schema';
import {
  api,
  apiFor,
  enterPanel,
  logout,
  problem,
  read,
  responseFor,
  seed,
  strings,
  studentApi,
  test,
  type Language,
} from './fixtures/panel';

type Complaint = components['schemas']['ComplaintOut'];
type Appeal = components['schemas']['AppealOutput'];

async function openCase(page: Page, lang: Language, kind: 'complaint' | 'appeal', id: string) {
  // UUIDv7 IDs from parallel scenarios may share a timestamp prefix.
  await page.getByRole('menuitem', { name: strings(lang).queue.title }).click();
  await page.locator(`a[href="#/moderation-queue/${kind}/${id}"]`).click();
  await expect(page.getByRole('heading', { name: new RegExp(id) })).toBeVisible();
  await expect(page.locator('time[datetime]').first()).toHaveText(/\(UTC\)$/);
}

async function decide(page: Page, lang: Language, path: string, action: string, reason: string) {
  const { queue } = strings(lang);
  const submit = page.getByRole('button', { name: queue.submit });
  await page.getByRole('combobox', { name: new RegExp(`^${queue.decision}`) }).click();
  await page.getByRole('option', { name: action }).click();
  await expect(submit).toBeDisabled();
  await page.getByRole('textbox', { name: new RegExp(`^${queue.justification}`) }).fill(reason);
  const decided = responseFor(page, `${api}${path}/decision`);
  await submit.click();
  expect((await decided).status()).toBe(200);
  await expect(page.getByText(queue.saved)).toBeVisible();
  await expect(page.getByText(`${queue.justification} · ${reason}`, { exact: true })).toBeVisible();
}

test('limits message evidence to the complaint and sends an appeal to another reviewer', async ({
  page,
  locale,
}) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  const { queue } = strings(lang);
  const {
    accounts: [reporter, author, moderator, reviewer],
    reason,
  } = await seed('student', 'student', 'moderator', 'moderator');
  const report = await studentApi(page.request, reporter);
  const owner = await studentApi(page.request, author);
  const chat = await read<{ id: string }>(
    await owner('/chats', 'POST', { recipient_id: reporter.id }),
    201,
  );
  const send = async (text: string) =>
    read<{ id: string }>(
      await owner(`/chats/${chat.id}/messages`, 'POST', { text, client_id: crypto.randomUUID() }),
      201,
    );
  const unreported = 'This message stays private.';
  const evidence = 'Reported message shown as evidence.';
  const other = await send(unreported);
  const target = await send(evidence);
  const fileComplaint = async (targetType: 'message' | 'listing', id: string) =>
    read<Complaint>(
      await report('/complaints', 'POST', {
        target_type: targetType,
        target_id: id,
        reason_id: reason,
      }),
      201,
    );

  const messageComplaint = await fileComplaint('message', target.id);
  const categories = await read<{ items: { id: string }[] }>(
    await owner('/listings/categories'),
    200,
  );
  const listing = await read<{ id: string }>(
    await owner('/listings/giveaways', 'POST', {
      category_id: categories.items[0].id,
      title: 'Campus desk',
      description: 'Collect on campus.',
    }),
    201,
  );
  const listingComplaint = await fileComplaint('listing', listing.id);

  await page.goto('/');
  const mod = apiFor(page.request, await enterPanel(page, moderator, lang), 'admin', lang);
  await openCase(page, lang, 'complaint', messageComplaint.case_id);
  await expect(
    page.getByText(lang === 'en' ? 'Rules violation' : 'Нарушение правил'),
  ).toBeVisible();
  await expect(page.getByText(evidence)).toHaveCount(0);
  await page.getByRole('button', { name: queue.attachedMessages }).click();
  await expect(page.getByText(evidence)).toBeVisible();
  await expect(page.getByText(unreported)).toHaveCount(0);

  const messageCase = `/admin/complaint-cases/${messageComplaint.case_id}`;
  const attachments = `${messageCase}/complaints/${messageComplaint.id}/messages`;
  await problem(await mod(`${attachments}/${chat.id}/${other.id}`), 404, 'not_found');
  await problem(await report(attachments), 403, 'forbidden');
  await decide(
    page,
    lang,
    messageCase,
    queue.actions.uphold,
    'Reviewed the reported conversation.',
  );
  await problem(await mod(attachments), 404, 'not_found');

  await openCase(page, lang, 'complaint', listingComplaint.case_id);
  const originalReason = 'The hidden listing violates the community rules.';
  await decide(
    page,
    lang,
    `/admin/complaint-cases/${listingComplaint.case_id}`,
    queue.actions.uphold,
    originalReason,
  );
  const sources = await read<{ items: components['schemas']['AppealSourceOutput'][] }>(
    await owner('/appeals/decisions'),
    200,
  );
  const source = sources.items.find(
    (item) => item.complaint_case_id === listingComplaint.case_id && item.reason === originalReason,
  );
  if (!source)
    throw new Error('The upheld listing complaint did not produce an appealable decision');
  const appeal = await read<Appeal>(
    await owner('/appeals', 'POST', {
      decision_id: source.decision_id,
      reason: 'Please review the listing again.',
    }),
    201,
  );

  await openCase(page, lang, 'appeal', appeal.id);
  await expect(page.getByText(queue.recused)).toBeVisible();
  await expect(page.getByRole('button', { name: queue.submit })).toHaveCount(0);
  const appealPath = `/admin/appeals/${appeal.id}`;
  await problem(
    await mod(`${appealPath}/decision`, 'POST', {
      outcome: 'dismissed',
      reason: 'The original reviewer cannot decide.',
    }),
    403,
    'forbidden',
  );

  await logout(page, lang);
  await page.goto('/');
  const reviewApi = apiFor(page.request, await enterPanel(page, reviewer, lang));
  await openCase(page, lang, 'appeal', appeal.id);
  await decide(
    page,
    lang,
    appealPath,
    queue.actions.dismissed,
    'An independent reviewer upheld the original finding.',
  );
  await expect(page.getByText(queue.final)).toBeVisible();
  await expect(page.getByRole('button', { name: queue.submit })).toHaveCount(0);
  const final = await read<Appeal>(await owner(`/appeals/${appeal.id}`), 200);
  expect(final.outcome).toBe('dismissed');
  const panelResult = await read<components['schemas']['PanelAppealOutput']>(
    await reviewApi(appealPath),
    200,
  );
  expect(panelResult.reviewer_id).toBe(reviewer.id);
});
