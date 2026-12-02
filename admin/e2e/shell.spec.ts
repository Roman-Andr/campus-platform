import { expect, test, type Page } from '@playwright/test';

const installAuthRoutes = async (page: Page) => {
  let passed = false;
  const user = { id: '1', first_name: 'A', last_name: 'Staff', roles: [{ role: 'moderator' }] };
  await page.route('**/api/v1/auth/**', async (route) => {
    const request = route.request();
    const path = new URL(request.url()).pathname;
    expect(request.headers()['x-client-platform']).toBe('admin');
    if (request.method() === 'POST') {
      expect(request.headers()['idempotency-key']).toMatch(/^[\da-f-]{36}$/);
    }
    switch (path) {
      case '/api/v1/auth/sign-in-codes':
        await route.fulfill({ status: 202 });
        break;
      case '/api/v1/auth/sign-in':
        await route.fulfill({ json: { access_token: 'access', refresh_token: 'refresh', user } });
        break;
      case '/api/v1/auth/second-factor':
        expect(request.headers().authorization).toBe('Bearer access');
        await route.fulfill({ json: { enrolled: true, passed, recovery_codes_left: 2 } });
        break;
      case '/api/v1/auth/second-factor/verify':
        expect(request.postDataJSON()).toEqual({ code: '234567' });
        passed = true;
        await route.fulfill({ status: 204 });
        break;
      case '/api/v1/auth/sign-out':
        await route.fulfill({ status: 204 });
        break;
      default:
        throw new Error(`Unexpected auth request ${path}`);
    }
  });
  await page.route('**/api/v1/me', (route) => route.fulfill({ json: user }));
};

const signIn = async (page: Page, english = false) => {
  await page
    .getByRole('textbox', { name: english ? 'Email address' : 'Адрес электронной почты' })
    .fill('staff@example.edu');
  await page
    .getByRole('button', { name: english ? 'Send sign-in code' : 'Отправить код для входа' })
    .click();
  await page
    .getByRole('textbox', { name: english ? 'Email code' : 'Код из письма' })
    .fill('123456');
  await page
    .getByRole('button', { name: english ? 'Confirm email code' : 'Подтвердить код из письма' })
    .click();
  await page
    .getByRole('textbox', { name: english ? 'Authenticator code' : 'Код из приложения' })
    .fill('234567');
  await page.getByRole('button', { name: english ? 'Sign in' : 'Войти', exact: true }).click();
};

test('second factor opens the panel, and reload requires sign-in in the chosen language', async ({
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
