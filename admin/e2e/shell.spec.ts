import { expect, test } from '@playwright/test';
import { installAuthRoutes, signIn } from './fixtures/panel';

test('reload restores the panel with its refresh cookie and keeps the chosen language', async ({
  page,
}) => {
  await installAuthRoutes(page);
  await page.goto('/#/api-status');
  await expect(page.getByRole('heading', { name: 'Вход' })).toBeVisible();

  await page.getByRole('button', { name: 'Русский' }).click();
  await page.getByRole('menuitem', { name: 'English' }).click();
  await expect(page.getByRole('heading', { name: 'Sign in' })).toBeVisible();

  await page.route('**/api/v1/health', (route) => route.fulfill({ json: { status: 'ok' } }));
  await signIn(page, true);
  await expect(page.getByRole('menuitem', { name: 'API status' })).toBeVisible();

  await page.reload();
  await expect(page.getByRole('menuitem', { name: 'API status' })).toBeVisible();
  const cookie = (await page.context().cookies()).find(
    ({ name }) => name === '__Secure-campus-panel-refresh',
  );
  expect(cookie).toMatchObject({
    value: 'rotated',
    httpOnly: true,
    secure: true,
    sameSite: 'Strict',
  });

  await page.context().clearCookies();
  await page.reload();
  await expect(page.getByRole('heading', { name: 'Sign in' })).toBeVisible();
  await expect(page.getByRole('menuitem', { name: 'API status' })).toHaveCount(0);
});

test('outdated panel shows a reload notice in both languages', async ({ page }) => {
  await installAuthRoutes(page);
  await page.route('**/api/v1/health', async (route) => {
    const headers = route.request().headers();
    expect(headers['x-client-platform']).toBe('admin');
    expect(headers['x-client-version']).toMatch(/^\d+\.\d+\.\d+/);
    await route.fulfill({
      status: 426,
      contentType: 'application/problem+json',
      json: {
        type: 'urn:problem:campus:client_update_required',
        title: 'Update required',
        status: 426,
        code: 'client_update_required',
        min_version: '1.2.0',
      },
    });
  });
  await page.goto('/');
  await signIn(page);
  await page.getByRole('menuitem', { name: 'Состояние API' }).click();
  await expect(page.getByRole('button', { name: 'Перезагрузить панель' })).toBeVisible();
  await expect(page.getByText('Минимальная версия: 1.2.0.', { exact: false })).toBeVisible();
  await page.getByRole('button', { name: 'Русский' }).click();
  await page.getByRole('menuitem', { name: 'English' }).click();
  await expect(page.getByRole('button', { name: 'Reload panel' })).toBeVisible();
  await expect(page.getByText('Minimum version: 1.2.0.', { exact: false })).toBeVisible();
});
