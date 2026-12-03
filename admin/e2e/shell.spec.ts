import { expect } from '@playwright/test';
import {
  apiFor,
  cookieName,
  emailChallenge,
  enterPanel,
  expireSession,
  factor,
  logout,
  panel,
  problem,
  recoveryCode,
  responseFor,
  seed,
  strings,
  submitFactor,
  test,
} from './fixtures/panel';

const invalidCode = {
  en: 'The code is wrong or has already been used.',
  ru: 'Код неверен или уже использован.',
};

test('requires TOTP, restores from the cookie and revokes on logout', async ({
  page,
  context,
  locale,
}) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  const { login, queue } = strings(lang);
  const {
    accounts: [actor],
  } = await seed('moderator');
  await page.goto('/#/moderation-queue');
  await expect(page.getByRole('heading', { name: login.title })).toBeVisible();

  const signedIn = await emailChallenge(page, actor, lang);
  const { access_token: token, ...body } = (await signedIn.json()) as { access_token: string };
  expect(Object.keys(body)).not.toContain('refresh_token');
  await problem(
    await apiFor(page.request, `Bearer ${token}`)('/admin/complaint-cases'),
    403,
    'second_factor_required',
  );

  const cookie = (await context.cookies()).find(({ name }) => name === cookieName);
  expect(
    cookie && {
      secure: cookie.secure,
      httpOnly: cookie.httpOnly,
      sameSite: cookie.sameSite,
      path: cookie.path,
    },
  ).toEqual({ secure: true, httpOnly: true, sameSite: 'Strict', path: panel });

  const codes = await factor(actor);
  const invalid = await submitFactor(page, lang, login.totpCode, codes.wrong);
  expect(invalid.status()).toBe(400);
  await expect(page.getByRole('alert')).toHaveText(invalidCode[lang]);
  await expect(page.getByRole('menuitem', { name: queue.title })).toHaveCount(0);

  const passed = await submitFactor(page, lang, login.totpCode, (await factor(actor)).totp);
  expect(passed.status()).toBe(204);
  await expect(page.getByRole('menuitem', { name: queue.title })).toBeVisible();
  const savedFields = await page.evaluate(() => {
    const value = sessionStorage.getItem('campus-admin.session');
    return value ? Object.keys(JSON.parse(value) as object).sort() : [];
  });
  expect(savedFields).toEqual(['deviceId', 'started']);

  const refreshed = responseFor(page, `${panel}/refresh`);
  await page.reload();
  const refreshedResponse = await refreshed;
  expect(refreshedResponse.status()).toBe(200);
  const freshCookie = (await context.cookies()).find(({ name }) => name === cookieName);
  expect(Boolean(freshCookie && freshCookie.value !== cookie?.value)).toBe(true);
  await expect(page.getByRole('menuitem', { name: queue.title })).toBeVisible();

  const freshToken = (await refreshedResponse.json()) as { access_token: string };
  await logout(page, lang);
  expect((await context.cookies()).some(({ name }) => name === cookieName)).toBe(false);
  await problem(
    await apiFor(page.request, `Bearer ${freshToken.access_token}`)('/admin/complaint-cases'),
    401,
    'unauthorized',
  );
  await page.reload();
  await expect(page.getByRole('heading', { name: login.title })).toBeVisible();
});

test('rejects incorrect and previously used recovery codes', async ({ page, locale }) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  const { login, queue } = strings(lang);
  const {
    accounts: [actor],
  } = await seed('moderator');
  const recovery = recoveryCode(actor);
  const wrong = `${recovery.startsWith('a') ? 'b' : 'a'}${recovery.slice(1)}`;
  await page.goto('/');
  await emailChallenge(page, actor, lang);
  await page.getByRole('button', { name: login.useRecovery }).click();
  expect((await submitFactor(page, lang, login.recoveryCode, wrong)).status()).toBe(400);
  await expect(page.getByRole('alert')).toHaveText(invalidCode[lang]);
  expect((await submitFactor(page, lang, login.recoveryCode, recovery)).status()).toBe(204);
  await expect(page.getByRole('menuitem', { name: queue.title })).toBeVisible();

  await logout(page, lang);
  await emailChallenge(page, actor, lang);
  await page.getByRole('button', { name: login.useRecovery }).click();
  expect((await submitFactor(page, lang, login.recoveryCode, recovery)).status()).toBe(400);
  await expect(page.getByRole('alert')).toHaveText(invalidCode[lang]);
  await expect(page.getByRole('menuitem', { name: queue.title })).toHaveCount(0);
});

test('ends an idle session when the browser clock advances', async ({ page, locale }) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  await page.clock.install();
  const {
    accounts: [actor],
  } = await seed('moderator');
  await page.goto('/');
  await enterPanel(page, actor, lang);
  await page.clock.fastForward(31 * 60 * 1000);
  await expect(page.getByRole('heading', { name: strings(lang).login.title })).toBeVisible();
  await expect(page.getByRole('menuitem', { name: strings(lang).queue.title })).toHaveCount(0);
});

test('denies cookie refresh at the server session deadline', async ({ page, locale }) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  const {
    accounts: [actor],
  } = await seed('moderator');
  await page.goto('/');
  await enterPanel(page, actor, lang);
  await expireSession(actor);

  const refreshed = responseFor(page, `${panel}/refresh`);
  await page.reload();
  const response = await refreshed;
  expect(response.status()).toBe(401);
  const body = (await response.json()) as { code: string };
  expect(body.code).toBe('refresh_token_invalid');
  await expect(page.getByRole('heading', { name: strings(lang).login.title })).toBeVisible();
});

test('outdated panel shows the localized reload notice', async ({ page, locale }) => {
  const lang = locale === 'en-US' ? 'en' : 'ru';
  const { apiStatus, clientUpdate } = strings(lang);
  const {
    accounts: [actor],
  } = await seed('moderator');
  await page.route('**/api/v1/health', async (route) => {
    expect(route.request().headers()['x-client-platform']).toBe('admin');
    expect(route.request().headers()['x-client-version']).toMatch(/^\d+\.\d+\.\d+/);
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
  await enterPanel(page, actor, lang);
  await page.getByRole('menuitem', { name: apiStatus.menu }).click();
  await expect(page.getByRole('button', { name: clientUpdate.reload })).toBeVisible();
  await expect(page.getByText(clientUpdate.minimum.replace('%{version}', '1.2.0'))).toBeVisible();

  const switched = lang === 'en' ? 'ru' : 'en';
  const shownLocale = lang === 'en' ? 'English' : 'Русский';
  const otherLocale = lang === 'en' ? 'Русский' : 'English';
  await page.getByRole('button', { name: shownLocale }).click();
  await page.getByRole('menuitem', { name: otherLocale }).click();
  await expect(
    page.getByRole('button', { name: strings(switched).clientUpdate.reload }),
  ).toBeVisible();
});
