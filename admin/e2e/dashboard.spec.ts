import { expect } from '@playwright/test';
import { api, apiFor, enterPanel, logout, problem, seed, strings, test } from './fixtures/panel';

test('administrator opens and filters the dashboard while moderator lands in the queue', async ({
  page,
  locale,
}) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  const { dashboard, queue } = strings(lang);
  const {
    accounts: [administrator, moderator],
    dormitory,
  } = await seed('administrator', 'moderator');
  await page.goto('/');
  await enterPanel(page, administrator, lang);
  await expect(page.getByRole('heading', { name: dashboard.title, level: 1 })).toBeVisible();
  await expect(page.getByRole('heading', { name: dashboard.ai })).toBeVisible();
  await expect(page.getByRole('table', { name: dashboard.sla })).toBeVisible();
  await expect(page.getByRole('figure').first()).toBeVisible();

  await page.getByRole('combobox', { name: dashboard.area }).click();
  await page.getByRole('option', { name: lang === 'en' ? /Dubki/ : /Дубки/ }).click();
  const scoped = page.waitForResponse((response) => {
    const url = new URL(response.url());
    return (
      url.pathname === `${api}/admin/dashboard` &&
      url.searchParams.get('dormitory_id') === dormitory
    );
  });
  await page.getByRole('button', { name: dashboard.apply }).click();
  expect((await scoped).ok()).toBe(true);
  await expect(page.getByRole('heading', { name: dashboard.activity })).toBeVisible();

  await logout(page, lang);
  await page.goto('/');
  const access = await enterPanel(page, moderator, lang);
  await expect(page.getByRole('heading', { name: queue.title, level: 1 })).toBeVisible();
  await expect(page.getByRole('menuitem', { name: dashboard.title })).toHaveCount(0);
  await expect(page.getByRole('heading', { name: dashboard.ai })).toHaveCount(0);
  await problem(await apiFor(page.request, access)('/admin/dashboard'), 403, 'forbidden');
});
