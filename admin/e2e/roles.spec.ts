import { expect } from '@playwright/test';
import {
  api,
  apiFor,
  enterPanel,
  logout,
  problem,
  read,
  seed,
  strings,
  test,
} from './fixtures/panel';
import type { components } from '../src/api/schema';

test('assigns one scoped role on retry and denies a moderator through UI and API', async ({
  page,
  locale,
}) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  const { users, moderation } = strings(lang);
  const {
    accounts: [administrator, student, moderator],
    dormitory,
  } = await seed('administrator', 'student', 'moderator');
  await page.goto('/');
  const adminAccess = await enterPanel(page, administrator, lang);
  const path = `/admin/users/${student.id}`;
  const mutations: { key?: string; body: unknown }[] = [];
  await page.route(`**${api}${path}/roles`, async (route) => {
    mutations.push({
      key: (await route.request().headerValue('idempotency-key')) ?? undefined,
      body: route.request().postDataJSON() as unknown,
    });
    if (mutations.length === 1) {
      // Commit the real HTTP operation, then lose its reply to the browser.
      expect((await route.fetch()).status()).toBe(201);
      await route.abort('failed');
    } else {
      await route.continue();
    }
  });

  await page.getByRole('menuitem', { name: users.title }).click();
  await page.getByRole('textbox', { name: users.search }).fill(student.email);
  await page.getByRole('button', { name: users.find }).click();
  const row = page.getByRole('row').filter({ hasText: student.email });
  await row.getByRole('link').click();
  const assign = page.getByRole('button', { name: users.assign, exact: true });
  const roleForm = page.locator('form').filter({ has: assign });
  const selections = roleForm.getByRole('combobox');
  await expect(selections).toHaveCount(1);
  await selections.first().click();
  await page.getByRole('option', { name: users.roles.headman }).click();
  await expect(selections).toHaveCount(2);
  await selections.last().click();
  const area = lang === 'en' ? 'Dubki Dormitory' : 'Общежитие «Дубки»';
  await page.getByRole('option', { name: `${users.dormitory} · ${area}` }).click();
  await assign.click();
  await expect(page.getByText(users.assigned)).toBeVisible();
  await expect(page.getByText(`${users.roles.headman} · ${users.dormitory} · ${area}`)).toHaveCount(
    1,
  );
  await expect(page.getByText(/\(UTC\)/).first()).toBeVisible();
  expect(mutations).toHaveLength(2);
  expect(mutations[0].key).toMatch(/^[\da-f-]{36}$/i);
  expect(mutations[1]).toEqual({
    key: mutations[0].key,
    body: { role: 'headman', dormitory_id: dormitory },
  });

  const card = await read<components['schemas']['AdminUserCard']>(
    await apiFor(page.request, adminAccess)(path),
    200,
  );
  expect(card.roles).toMatchObject([{ role: 'headman', dormitory_id: dormitory }]);
  await page.unroute(`**${api}${path}/roles`);

  await logout(page, lang);
  await page.goto('/');
  const modAccess = await enterPanel(page, moderator, lang);
  await expect(page.getByRole('menuitem', { name: users.title })).toHaveCount(0);
  await page.goto(`/#/users/${student.id}`);
  await expect(page.getByRole('alert')).toHaveText(moderation.forbidden);
  await expect(page.getByRole('button', { name: users.assign, exact: true })).toHaveCount(0);
  const moderatorApi = apiFor(page.request, modAccess, 'admin', lang);
  await problem(await moderatorApi(path), 403, 'forbidden');
  await problem(
    await moderatorApi(`${path}/roles`, 'POST', { role: 'moderator' }),
    403,
    'forbidden',
  );
});
