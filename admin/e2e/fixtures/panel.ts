import { expect, type Page } from '@playwright/test';

export const installAuthRoutes = async (
  page: Page,
  role: 'moderator' | 'administrator' = 'moderator',
) => {
  let passed = false;
  let deviceId: string | undefined;
  const cookie = '__Secure-campus-panel-refresh';
  const attributes = 'Path=/api/v1/auth/panel; Secure; HttpOnly; SameSite=Strict';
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
      case '/api/v1/auth/panel/sign-in': {
        const body = request.postDataJSON() as { device_id: string };
        deviceId = body.device_id;
        await route.fulfill({
          headers: { 'Set-Cookie': `${cookie}=first; ${attributes}` },
          json: { access_token: 'access', user },
        });
        break;
      }
      case '/api/v1/auth/panel/refresh': {
        expect(request.postDataJSON()).toEqual({ device_id: deviceId });
        const sentCookie = await request.headerValue('cookie');
        if (!sentCookie?.includes(`${cookie}=first`)) {
          await route.fulfill({ status: 401 });
          break;
        }
        await route.fulfill({
          headers: { 'Set-Cookie': `${cookie}=rotated; ${attributes}` },
          json: { access_token: 'access', user },
        });
        break;
      }
      case '/api/v1/auth/second-factor':
        expect(request.headers().authorization).toBe('Bearer access');
        await route.fulfill({ json: { enrolled: true, passed, recovery_codes_left: 2 } });
        break;
      case '/api/v1/auth/second-factor/verify':
        expect(request.postDataJSON()).toEqual({ code: '234567' });
        passed = true;
        await route.fulfill({ status: 204 });
        break;
      case '/api/v1/auth/panel/sign-out':
        await route.fulfill({
          status: 204,
          headers: { 'Set-Cookie': `${cookie}=; Max-Age=0; ${attributes}` },
        });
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
