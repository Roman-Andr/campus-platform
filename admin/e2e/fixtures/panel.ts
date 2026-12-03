import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import {
  expect,
  test as base,
  type APIRequestContext,
  type APIResponse,
  type Page,
} from '@playwright/test';
import { en } from '../../src/i18n/en';
import { ru } from '../../src/i18n/ru';
import type { components } from '../../src/api/schema';

const exec = promisify(execFile);
type LoginRole = 'student' | 'moderator' | 'administrator';

export interface Account {
  id: string;
  email: string;
  recovery?: string;
}

interface Scenario {
  accounts: Account[];
  dormitory: string;
  reason: string;
}

export type Language = 'en' | 'ru';

export const api = '/api/v1';
export const auth = `${api}/auth`;
export const panel = `${auth}/panel`;
export const cookieName = '__Secure-campus-panel-refresh';
export const strings = (lang: Language) => (lang === 'en' ? en.app : ru.app);

async function fixture<T>(command: string, ...args: string[]): Promise<T> {
  try {
    const { stdout } = await exec(
      'docker',
      [
        'compose',
        '-f',
        'e2e/compose.yaml',
        'exec',
        '-T',
        'api',
        'python',
        '/fixtures/scenario.py',
        command,
        ...args,
      ],
      { timeout: 15_000 },
    );
    return JSON.parse(stdout) as T;
  } catch {
    throw new Error(`CI fixture command failed: ${command}`);
  }
}

export const seed = (...roles: LoginRole[]) => fixture<Scenario>('seed', ...roles);
const mailCode = (account: Account) => fixture<string>('mail', account.email);
export const factor = (account: Account) =>
  fixture<{ totp: string; wrong: string }>('factor', account.id);
export const expireSession = (account: Account) => fixture<null>('expire', account.id);

export function recoveryCode(account: Account) {
  if (!account.recovery) throw new Error('Fixture account needs a recovery code');
  return account.recovery;
}

export const test = base.extend<{ captureFailure: undefined }>({
  captureFailure: [
    async ({ context }, use, info) => {
      await use(undefined);
      if (info.status === info.expectedStatus) return;
      await Promise.all(
        context.pages().map((p, index) =>
          p
            .screenshot({
              path: info.outputPath(`failure-${String(index)}.png`),
              mask: [p.locator('input, textarea, [contenteditable], code')],
              timeout: 3_000,
            })
            .catch(() => undefined),
        ),
      );
    },
    { auto: true },
  ],
});

export function responseFor(page: Page, path: string, method = 'POST') {
  return page.waitForResponse(
    (response) =>
      new URL(response.url()).pathname === path && response.request().method() === method,
  );
}

export async function emailChallenge(page: Page, account: Account, lang: Language) {
  const { login } = strings(lang);
  await page.getByRole('textbox', { name: login.email }).fill(account.email);
  const requested = responseFor(page, `${auth}/sign-in-codes`);
  await page.getByRole('button', { name: login.action.email }).click();
  expect((await requested).status()).toBe(202);
  await page.getByRole('textbox', { name: login.emailCode }).fill(await mailCode(account));
  const signedIn = responseFor(page, `${panel}/sign-in`);
  await page.getByRole('button', { name: login.action.emailCode }).click();
  const response = await signedIn;
  expect(response.status()).toBe(200);
  await expect(page.getByRole('textbox', { name: login.totpCode })).toBeVisible();
  return response;
}

export async function submitFactor(page: Page, lang: Language, label: string, code: string) {
  const { login } = strings(lang);
  await page.getByRole('textbox', { name: label }).fill(code);
  const verified = responseFor(page, `${auth}/second-factor/verify`);
  await page.getByRole('button', { name: login.action.verify, exact: true }).click();
  return verified;
}

export async function enterPanel(page: Page, account: Account, lang: Language) {
  await emailChallenge(page, account, lang);
  const response = await submitFactor(
    page,
    lang,
    strings(lang).login.totpCode,
    (await factor(account)).totp,
  );
  expect(response.status()).toBe(204);
  await expect(page.getByRole('menuitem', { name: strings(lang).queue.title })).toBeVisible();
  return panelAccess(response);
}

export async function panelAccess(response: Awaited<ReturnType<typeof submitFactor>>) {
  const access = await response.request().headerValue('authorization');
  if (!access) throw new Error('Missing panel authorization');
  return access;
}

export async function logout(page: Page, lang: Language) {
  // The panel hides the app bar while scrolling down long cards.
  await page.evaluate('window.scrollTo(0, 0)');
  await page.getByRole('button', { name: lang === 'en' ? 'Profile' : 'Профиль' }).click();
  const signedOut = responseFor(page, `${panel}/sign-out`);
  await page.getByRole('menuitem', { name: lang === 'en' ? 'Logout' : 'Выйти' }).click();
  expect((await signedOut).status()).toBe(204);
  // Keep the chosen panel locale across the transition to login.
  await expect(page.getByRole('heading', { name: strings(lang).login.title })).toBeVisible();
}

export function apiFor(
  request: APIRequestContext,
  access?: string,
  platform: 'admin' | 'android' = 'admin',
  lang: Language = 'en',
) {
  return (path: string, method = 'GET', data?: object, key: string = crypto.randomUUID()) =>
    request.fetch(`${api}${path}`, {
      method,
      data,
      headers: {
        'X-Client-Platform': platform,
        'X-Client-Version': '0.0.0',
        'Accept-Language': lang,
        ...(access && { Authorization: access }),
        ...(method !== 'GET' && { 'Idempotency-Key': key }),
      },
    });
}

export async function read<T>(response: APIResponse, status: number): Promise<T> {
  expect(response.status(), new URL(response.url()).pathname).toBe(status);
  return (await response.json()) as T;
}

export async function problem(response: APIResponse, status: number, code: string) {
  const body = await read<components['schemas']['Problem']>(response, status);
  expect(response.headers()['content-type']).toContain('application/problem+json');
  expect(body.code).toBe(code);
}

export async function studentApi(request: APIRequestContext, account: Account) {
  const anonymous = apiFor(request, undefined, 'android');
  expect((await anonymous('/auth/sign-in-codes', 'POST', { email: account.email })).status()).toBe(
    202,
  );
  const { access_token: token } = await read<{ access_token: string }>(
    await anonymous('/auth/sign-in', 'POST', {
      email: account.email,
      code: await mailCode(account),
      device_id: crypto.randomUUID(),
    }),
    200,
  );
  return apiFor(request, `Bearer ${token}`, 'android');
}
