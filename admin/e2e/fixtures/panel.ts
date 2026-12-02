import { expect, type Page } from '@playwright/test';

export const installAuthRoutes = async (
  page: Page,
  role: 'moderator' | 'administrator' = 'moderator',
) => {
  let passed = false;
  const user = { id: '1', first_name: 'A', last_name: 'Staff', roles: [{ role }] };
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

export const signIn = async (page: Page, english = false) => {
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
